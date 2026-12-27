// The motion the Apple Watch records during workouts (Record motion on the watch, ml/README.md),
// as it lies on this iPhone (ios/App/App/WatchRecordingsPlugin.swift). A paired phone sends it on to
// a server that collects it (RECORDINGS=1); otherwise it stays here until it is shared.
import { MOBILE, onAppActive } from './mobile.js'
import { remoteAuth } from './api.js'
import { logRequest } from './net-log.js'

// Inside an object: a Capacitor plugin proxy is a thenable, a promise of the bare one never settles.
let pluginP = null
const plugin = () => pluginP || (pluginP = (async () => {
  if (!MOBILE) return null
  const { registerPlugin, Capacitor } = await import('@capacitor/core')
  return Capacitor.getPlatform() === 'ios' ? { WatchRecordings: registerPlugin('WatchRecordings') } : null
})().catch(() => null))

const subs = new Set()
/** Runs `fn` when a recording arrived, or left for the server. Returns the unsubscribe. */
export function onRecordings(fn) { subs.add(fn); return () => subs.delete(fn) }
const changed = () => { for (const fn of subs) fn() }

/** The files on this phone, [{ name, uri, bytes }]; null where there is no Apple Watch app. */
export async function listRecordings() {
  const p = await plugin()
  if (!p) return null
  try { return (await p.WatchRecordings.list()).files } catch { return null }
}

/** { count, bytes } of a file list: a recording is two files. */
export function recordingsTotal(files) {
  const names = new Set((files || []).map(f => f.name.replace(/\.\w+$/, '')))
  return { count: names.size, bytes: (files || []).reduce((n, f) => n + (f.bytes || 0), 0) }
}

export async function clearRecordings() {
  const p = await plugin()
  await p?.WatchRecordings.clear()
  changed()
}

export async function shareRecordings(files) {
  const { Share } = await import('@capacitor/share')
  await Share.share({ files: files.map(f => f.uri) })
}

/**
 * Sends what is here to the paired server, if `config` (/api/config) says it takes recordings.
 * Returns { uploaded, remaining, error }, or null when there was nowhere to send it.
 */
export async function uploadRecordings(config) {
  const server = remoteAuth(), chunkBytes = config?.recordings?.chunkBytes
  const p = server && chunkBytes ? await plugin() : null
  if (!p || !(await listRecordings())?.length) return null
  logRequest(server.base + '/api/recordings', { method: 'POST', via: 'native' })
  const r = await p.WatchRecordings.upload({ ...server, chunkBytes })
  if (r.uploaded) changed()
  return r
}

/** Uploads at launch, whenever the app comes back to the front, and when the watch sent something. */
export async function startRecordingUploads(loadConfig) {
  const p = await plugin()
  if (!p) return
  const run = async () => uploadRecordings(await loadConfig()).catch(() => {})   // it goes up next time
  onAppActive(run)
  p.WatchRecordings.addListener('received', () => { changed(); run() })
  run()
}
