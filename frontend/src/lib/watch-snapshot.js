// What the Apple Watch app shows, as one plain object the phone sends it whenever it changes
// (lib/watch.js → ios/App/App/WatchPlugin.swift → WatchConnectivity applicationContext).
//
// Idle, it is the list to start from: today's planned session first, then every routine. During a
// live session it is the next set to do — the same one the hardware keys and the watch's Done
// would tick (workout-keys.js nextOpenSet) — with its target, and the rest that set will earn, so
// the watch can start counting it down the moment Done is pressed, before the phone (asleep in a
// pocket, its page frozen) has said a word. The phone's own rest, once it runs, replaces that guess.
// `upcoming` goes further: the next sets in the order the phone will tick them (a superset
// alternating between its members), so the watch can walk through several Dones on its own and
// still name the right set each time.
import { nextOpenSet } from './workout-keys.js'
import { effectiveRoutineIds, modeOf, setsDoneActive, setUnitsTotal, supersetUnits, unitOf } from './history.js'
import { restSecFor, warmupRestSecFor, supersetFlowStep, nextUnfinishedUnit } from './supersetFlow.js'
import { pyramidRestFor } from './pyramid.js'
import { isWarmupRow, toggleSide } from './workout-model.js'
import { CARDIO_TYPES } from './health-connect.js'
import { deriveSessionName } from './session-merge.js'
import { liveSession } from './rest-alert.js'

export const WATCH_SNAPSHOT_VERSION = 2
export const UPCOMING_MAX = 12

// The kind of workout the watch runs for these exercises (its HealthKit activity type). Anything
// with strength work in it is strength training; all cardio takes the machine's type when the
// catalogue says which one (health-connect.js CARDIO_TYPES, the same call Health Connect makes),
// and general cardio otherwise. Planned exercises decide, not done ones: the watch starts first.
const WATCH_TYPES = { walking: 'walking', running: 'running', biking_stationary: 'cycling', elliptical: 'elliptical', stair_climbing_machine: 'stairs' }
export function watchActivity(exercises) {
  const list = (exercises || []).filter(e => e && e.id)
  if (!list.length) return 'strength'
  if (list.some(e => modeOf(e) !== 'cardio')) return 'strength'
  const types = new Set(list.map(e => WATCH_TYPES[CARDIO_TYPES[e.id]] || 'cardio'))
  return types.size === 1 ? [...types][0] : 'cardio'
}

// The rest the set at (idx, i) will earn once ticked: what Workout.jsx toggle starts after it,
// for the common shapes. 0 when no rest follows (mid-round in a superset, the last set of the
// session, a rest timer switched off). A guess by design — see the top of this file.
export function restAfterSet(entries, idx, i, defaultRestSec) {
  const entry = entries?.[idx]
  if (!entry || !Array.isArray(entry.sets) || !entry.sets[i]) return 0
  // As if ticked: the unit's state right after this set.
  const after = entries.map((e, k) => (k !== idx ? e : { ...e, sets: e.sets.map((s, j) => (j === i ? { ...s, done: true } : s)) }))
  const units = supersetUnits(after)
  const unit = unitOf(units, idx)
  const unitDone = unit.every(k => after[k].sets.every(s => s.done))
  const nextUnit = unitDone ? nextUnfinishedUnit(after, units, idx) : null
  if (unitDone && !nextUnit) return 0
  if (nextUnit?.some(k => after[k].sets.some(s => isWarmupRow(s) && !s.done))) return 0
  if (unit.length > 1 && !unitDone) {
    const step = supersetFlowStep(after, unit, idx)
    if (!step?.roundDone) return 0
  }
  const sec = restSecFor(after, unit, defaultRestSec, { idx, sec: pyramidRestFor(entry.target, entry.sets, i) })
  return Math.max(0, Math.round(warmupRestSecFor(after[idx], i, sec) || 0))
}

// The set itself, in the fields the watch draws: reps × weight, a hold, or cardio minutes.
function setTarget(entry, i, side) {
  const set = entry.sets[i] || {}
  const mode = modeOf(entry)
  const row = side && set.sides ? { ...set, ...set.sides[side] } : set
  const num = v => (Number.isFinite(Number(v)) ? Number(v) : 0)
  return {
    mode,
    reps: num(row.r),
    w: num(row.w),
    sec: num(row.sec),
    min: num(row.min),
    warmup: isWarmupRow(set),
    side: side || null,
  }
}

// The sets still to do, in the order the phone ticks them: each as nextOpenSet would pick it after
// the ones before it were ticked, the current exercise moving the way Workout.jsx toggle moves it
// (round by round through a superset, then on to the next exercise with work left).
export function upcomingSets(entries, cur, defaultRestSec, max = UPCOMING_MAX) {
  if (!Array.isArray(entries) || !entries.length) return []
  let state = entries.map(e => ({ ...e, sets: Array.isArray(e.sets) ? e.sets.map(s => ({ ...s })) : [] }))
  let at = cur
  const out = []
  while (out.length < max) {
    const next = nextOpenSet(state, at)
    if (!next) break
    out.push({ ...next, restAfter: restAfterSet(state, next.idx, next.i, defaultRestSec) })
    state = state.map((e, k) => (k !== next.idx ? e : {
      ...e,
      sets: e.sets.map((s, j) => (j !== next.i ? s : next.side ? toggleSide(s, next.side) : { ...s, done: true })),
    }))
    const unit = unitOf(supersetUnits(state), next.idx)
    const step = unit.length > 1 ? supersetFlowStep(state, unit, next.idx) : null
    at = step && !step.unitDone && step.nextIdx != null ? step.nextIdx : next.idx
  }
  return out
}

export function watchSnapshot(S, timer, { nameOf = e => e?.id || '', today } = {}) {
  const routines = Array.isArray(S?.routines) ? S.routines : []
  const todayIds = today ? effectiveRoutineIds(S, today) : []
  const todayNames = todayIds.map(id => routines.find(r => r.id === id)?.name).filter(Boolean)
  const snap = {
    v: WATCH_SNAPSHOT_VERSION,
    unit: S?.unit === 'lb' ? 'lb' : 'kg',
    today: todayIds.length ? {
      ids: todayIds,
      name: deriveSessionName(todayNames),
      activity: watchActivity(todayIds.flatMap(id => routines.find(r => r.id === id)?.ex || [])),
    } : null,
    routines: routines.filter(r => r && r.id).map(r => ({ id: r.id, name: r.name || '', activity: watchActivity(r.ex) })),
    active: null,
    rest: null,
  }

  const live = liveSession(S?.active)
  if (live) {
    const A = S.active
    const entries = Array.isArray(A.entries) ? A.entries : []
    const upcoming = upcomingSets(entries, A.cur, S.restSec).map(n => ({
      idx: n.idx,
      i: n.i,
      exId: entries[n.idx].id || '',
      exercise: nameOf(entries[n.idx]),
      set: n.i + 1,
      sets: entries[n.idx].sets.length,
      ...setTarget(entries[n.idx], n.i, n.side),
      restAfter: n.restAfter,
    }))
    snap.active = {
      id: A.id || '',
      name: live.workoutTitle,
      start: live.workoutStart,
      activity: watchActivity(entries),
      done: setsDoneActive(A),
      total: setUnitsTotal(entries),
      next: upcoming[0] || null,
      upcoming,
    }
  }

  if (timer && !timer.ready && timer.endsAt > 0) {
    snap.rest = {
      endsAt: timer.endsAt,
      total: Math.max(0, Math.round(timer.total || 0)),
      paused: !!timer.paused,
      // Only while held: a running rest is its end, and the seconds ticking down here would
      // otherwise send the watch a new snapshot every second.
      left: timer.paused ? Math.max(0, Math.round(timer.left || 0)) : 0,
      kind: timer.kind === 'switch' ? 'switch' : 'rest',
    }
  }
  return snap
}
