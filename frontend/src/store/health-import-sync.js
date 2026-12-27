// Brings the workouts other apps saved to Apple Health into openGym's history (lib/health-import.js),
// in the iOS app only: main.jsx loads this behind MOBILE, and off iOS the plugin answers nothing.
//
// Whether it is on, from when it imports, and which Health workouts it has imported live in
// opengym-health-import.json in the app's data directory, never in the synced state: like Health
// Connect on Android (lib/health-sync.js), it belongs to this phone. The workouts themselves are
// ordinary history and sync like any other.
import { useStore } from './useStore.js'
import { MOBILE, isIOS, readJsonFile, writeJsonFile } from '../lib/mobile.js'
import { deletedImports, planHealthImport } from '../lib/health-import.js'

export const HEALTH_IMPORT_FILE = 'opengym-health-import.json'
const DAY = 86400000
// Each run looks back this far past the last one: a workout saved to Health late (a watch that
// synced in the evening) still comes in. Ids keep it from coming in twice.
const OVERLAP = 7 * DAY

let state = null   // { on, since, lastRun, imported: [health ids] }
const load = async () => state || (state = (await readJsonFile(HEALTH_IMPORT_FILE)) || { on: false, since: 0, lastRun: 0, imported: [] })
const save = async () => writeJsonFile(HEALTH_IMPORT_FILE, state)

let pluginP = null
const health = () => pluginP || (pluginP = (async () => {
  if (!(await isIOS())) return null
  const { registerPlugin } = await import('@capacitor/core')
  return { AppleHealth: registerPlugin('AppleHealth') }
})().catch(() => null))

export async function healthImportState() {
  if (!MOBILE || !(await health())) return null
  return { ...(await load()) }
}

// Switched on: asks Health for permission and imports from `since` (epoch ms). Resolves the count.
export async function enableHealthImport(since) {
  const p = await health()
  if (!p) return 0
  await p.AppleHealth.authorize()
  await load()
  state = { ...state, on: true, since: Math.max(0, Number(since) || 0), lastRun: 0 }
  await save()
  return runHealthImport()
}

// Off: nothing more comes in. What already did stays, as the user's own history.
export async function disableHealthImport() {
  await load()
  state = { ...state, on: false }
  await save()
}

let running = null
export function runHealthImport() {
  if (running) return running
  running = (async () => {
    const p = await health()
    await load()
    if (!p || !state.on) return 0
    const from = Math.max(state.since || 0, (state.lastRun || 0) - OVERLAP)
    const { workouts = [] } = (await p.AppleHealth.workouts({ since: from })) || {}
    const S = useStore.getState().S
    // Deleted in openGym after an earlier import: not brought back.
    const dismissed = deletedImports(S, state.imported)
    const plan = planHealthImport(S, workouts, { dismissed })
    if (plan.workouts.length) {
      useStore.getState().update(s => {
        s.customEx = [...(s.customEx || []), ...plan.customEx]
        s.workouts = [...s.workouts, ...plan.workouts].sort((a, b) => (a.d < b.d ? -1 : a.d > b.d ? 1 : (a.start || 0) - (b.start || 0)))
      })
    }
    const ids = new Set(state.imported)
    for (const w of plan.workouts) ids.add(w.source.id)
    state = { ...state, lastRun: Date.now(), imported: [...ids].slice(-5000) }
    await save()
    return plan.workouts.length
  })().catch(() => 0).finally(() => { running = null })
  return running
}

if (MOBILE) {
  // Once the app has booted and restored its state, and each time it comes back to the front.
  setTimeout(() => { runHealthImport() }, 4000)
  document.addEventListener('visibilitychange', () => { if (!document.hidden) runHealthImport() })
}
