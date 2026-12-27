// Workouts from Apple Health in openGym's history (iOS app; ios/App/App/AppleHealthPlugin.swift).
//
// A run, a ride, a swim, yoga — whatever Apple's Workout app (or any other app writing to Health)
// recorded — becomes an ordinary openGym workout with one cardio exercise named after the activity
// ("Outdoor Cycle", "Pool Swim", "Yoga"), so it counts in the history, the stats, the streak and the
// calendar. The exercise is a custom one, made the first time that activity comes in and reused
// after. Its one set is the duration, and the average speed when Health measured a distance; the
// route, heart rate, splits and laps stay in Health.
//
// Every id is derived from the Health workout's own (import-csv.js importId), so two phones that
// import the same workout end up with one, and an import that runs twice adds nothing. Workouts
// openGym's own watch app saved never get here (the plugin leaves them out): they are sessions here
// already.
import { importId } from './import-csv.js'
import { isoOf } from './format.js'

// Apple's own words for the activities, as its Workout app shows them.
const NAMES = {
  running: ['Outdoor Run', 'Indoor Run'],
  walking: ['Outdoor Walk', 'Indoor Walk'],
  cycling: ['Outdoor Cycle', 'Indoor Cycle'],
  'hand-cycling': ['Hand Cycling', 'Hand Cycling'],
  'wheelchair-walk': ['Outdoor Wheelchair Walk', 'Indoor Wheelchair Walk'],
  'wheelchair-run': ['Outdoor Wheelchair Run', 'Indoor Wheelchair Run'],
  hiking: 'Hiking', elliptical: 'Elliptical', rowing: 'Rower', 'stair-stepper': 'Stair Stepper',
  'step-training': 'Step Training', hiit: 'HIIT', yoga: 'Yoga', pilates: 'Pilates', 'tai-chi': 'Tai Chi',
  'mind-and-body': 'Mind and Body', barre: 'Barre', flexibility: 'Flexibility', cooldown: 'Cooldown',
  recovery: 'Preparation and Recovery', 'core-training': 'Core Training',
  'functional-strength': 'Functional Strength Training', 'strength-training': 'Traditional Strength Training',
  'cross-training': 'Cross Training', 'mixed-cardio': 'Mixed Cardio', 'jump-rope': 'Jump Rope',
  kickboxing: 'Kickboxing', boxing: 'Boxing', 'martial-arts': 'Martial Arts', wrestling: 'Wrestling',
  dance: 'Dance', 'social-dance': 'Social Dance', climbing: 'Climbing',
  'cross-country-skiing': 'Cross Country Skiing', 'downhill-skiing': 'Downhill Skiing',
  snowboarding: 'Snowboarding', 'snow-sports': 'Snow Sports', skating: 'Skating', paddling: 'Paddling',
  surfing: 'Surfing', sailing: 'Sailing', 'water-fitness': 'Water Fitness', 'water-sports': 'Water Sports',
  'water-polo': 'Water Polo', soccer: 'Soccer', basketball: 'Basketball', tennis: 'Tennis',
  'table-tennis': 'Table Tennis', badminton: 'Badminton', squash: 'Squash', racquetball: 'Racquetball',
  pickleball: 'Pickleball', volleyball: 'Volleyball', handball: 'Handball', hockey: 'Hockey',
  'american-football': 'American Football', 'australian-football': 'Australian Football', rugby: 'Rugby',
  baseball: 'Baseball', softball: 'Softball', cricket: 'Cricket', lacrosse: 'Lacrosse', golf: 'Golf',
  'disc-sports': 'Disc Sports', bowling: 'Bowling', archery: 'Archery', fencing: 'Fencing',
  gymnastics: 'Gymnastics', 'track-and-field': 'Track and Field', equestrian: 'Equestrian Sports',
  fishing: 'Fishing', hunting: 'Hunting', play: 'Play', 'fitness-gaming': 'Fitness Gaming',
  multisport: 'Multisport', diving: 'Underwater Diving', curling: 'Curling',
}

// Shorter than this is a workout started by mistake, not one to log.
export const MIN_SECONDS = 60

// "Outdoor Cycle", "Pool Swim", "Yoga".
export function healthWorkoutName(hw) {
  const a = hw?.activity
  if (a === 'swimming') return hw.swim === 'pool' ? 'Pool Swim' : hw.swim === 'open-water' ? 'Open Water Swim' : 'Swim'
  const name = NAMES[a]
  if (Array.isArray(name)) return name[hw.indoor ? 1 : 0]
  return name || 'Other Workout'
}

export const healthWorkoutId = hw => importId('ah', String(hw.id).toLowerCase())
const exerciseIdFor = name => importId('ahx', name.toLowerCase())

// The custom exercise for an activity: one the user already has by that name (made by an earlier
// import, or by hand), else a new cardio one.
function exerciseFor(name, customEx) {
  const key = name.toLowerCase()
  const have = customEx.find(e => e && typeof e.n === 'string' && e.n.trim().toLowerCase() === key)
  if (have) return { ex: have, isNew: false }
  return {
    isNew: true,
    ex: { id: exerciseIdFor(name), n: name, bp: 'cardio', custom: true, eq: 'custom', tg: 'cardiovascular system', desc: '', primaries: ['cardiovascular system'], secondaries: [] },
  }
}

// Duration and, with a distance, the average speed — km/h, as openGym stores every speed.
export function healthSet(hw) {
  const sec = Math.max(0, Number(hw.duration) || (Number(hw.end) - Number(hw.start)) / 1000)
  const min = Math.round((sec / 60) * 10) / 10
  const km = Math.max(0, Number(hw.distance) || 0) / 1000
  const set = { min, done: true, at: Number(hw.end) || undefined }
  if (km > 0 && sec > 0) set.speed = Math.round((km / (sec / 3600)) * 10) / 10
  return set
}

/**
 * What to add for these Health workouts: new workout records and the custom exercises they need.
 * Leaves out what is already in the history (same id), what the user deleted after an earlier
 * import (`dismissed`), and anything shorter than MIN_SECONDS.
 */
export function planHealthImport(S, healthWorkouts, { dismissed = [] } = {}) {
  const have = new Set((S?.workouts || []).map(w => w?.id))
  const gone = new Set(dismissed)
  const customEx = [...(S?.customEx || [])]
  const added = { workouts: [], customEx: [] }
  for (const hw of healthWorkouts || []) {
    if (!hw?.id || !(Number(hw.start) > 0) || !(Number(hw.end) > Number(hw.start))) continue
    const id = healthWorkoutId(hw)
    if (have.has(id) || gone.has(hw.id)) continue
    const set = healthSet(hw)
    if (set.min * 60 < MIN_SECONDS) continue
    const name = healthWorkoutName(hw)
    const { ex, isNew } = exerciseFor(name, customEx)
    if (isNew) { customEx.push(ex); added.customEx.push(ex) }
    have.add(id)
    added.workouts.push({
      id,
      d: isoOf(new Date(Number(hw.start))),
      start: Number(hw.start),
      end: Number(hw.end),
      routineId: null,
      routineIds: [],
      name,
      bw: null,
      entries: [{ id: ex.id, sets: [set], topW: null }],
      prs: [],
      vol: 0,
      // Where it came from: the Health workout (its own id, the app that recorded it) and what
      // openGym has no field for.
      source: {
        kind: 'apple-health',
        id: hw.id,
        app: typeof hw.source === 'string' ? hw.source : '',
        ...(hw.energy > 0 ? { kcal: Math.round(hw.energy) } : {}),
        ...(hw.distance > 0 ? { meters: Math.round(hw.distance) } : {}),
      },
    })
  }
  return added
}

// The Health ids of imported workouts no longer in the history: the user deleted them, and a later
// import must not bring them back.
export function deletedImports(S, importedIds) {
  const present = new Set((S?.workouts || []).filter(w => w?.source?.kind === 'apple-health').map(w => w.source.id))
  return (importedIds || []).filter(id => !present.has(id))
}
