import { beforeEach, describe, expect, it, vi } from 'vitest'

const m = vi.hoisted(() => ({ auth: null, files: [], calls: [], active: null, received: null }))
vi.mock('./mobile.js', () => ({ MOBILE: true, onAppActive: fn => { m.active = fn } }))
vi.mock('./api.js', () => ({ remoteAuth: () => m.auth }))
vi.mock('./net-log.js', () => ({ logRequest: () => true }))
vi.mock('@capacitor/core', () => ({
  Capacitor: { getPlatform: () => 'ios' },
  registerPlugin: () => ({
    list: async () => ({ files: m.files }),
    upload: async opts => { m.calls.push(opts); m.files = []; return { uploaded: 1, remaining: 0, error: null } },
    clear: async () => { m.files = [] },
    addListener: (_, fn) => { m.received = fn },
  }),
}))

import { clearRecordings, listRecordings, onRecordings, recordingsTotal, startRecordingUploads, uploadRecordings } from './watch-recordings.js'

const PAIR = [
  { name: 'opengym-20261227-180000.json', uri: 'file:///a.json', bytes: 1000 },
  { name: 'opengym-20261227-180000.motion', uri: 'file:///a.motion', bytes: 5000 },
]
const SERVER = { base: 'https://gym.example', headers: { Authorization: 'Bearer t' } }
const TAKES = { recordings: { chunkBytes: 4 } }
beforeEach(() => { m.auth = SERVER; m.files = PAIR; m.calls = [] })

describe('watch recordings', () => {
  it('counts a recording once for its two files', () => {
    expect(recordingsTotal(PAIR)).toEqual({ count: 1, bytes: 6000 })
    expect(recordingsTotal(null)).toEqual({ count: 0, bytes: 0 })
  })

  it('uploads to the paired server, with the chunk size it asks for', async () => {
    expect(await uploadRecordings(TAKES)).toEqual({ uploaded: 1, remaining: 0, error: null })
    expect(m.calls).toEqual([{ ...SERVER, chunkBytes: 4 }])
  })

  it('keeps them when the server does not take recordings, or there is none', async () => {
    expect(await uploadRecordings({})).toBeNull()
    expect(await uploadRecordings(null)).toBeNull()
    m.auth = null
    expect(await uploadRecordings(TAKES)).toBeNull()
    expect(m.calls).toEqual([])
    expect(await listRecordings()).toEqual(PAIR)
  })

  it('asks the server nothing with none here', async () => {
    m.files = []
    expect(await uploadRecordings(TAKES)).toBeNull()
    expect(m.calls).toEqual([])
  })

  it('uploads at launch, on coming back, and when the watch sent one', async () => {
    const seen = vi.fn(), off = onRecordings(seen)
    await startRecordingUploads(async () => TAKES)
    await vi.waitFor(() => expect(m.calls.length).toBe(1))
    m.files = PAIR; m.active()
    await vi.waitFor(() => expect(m.calls.length).toBe(2))
    m.files = PAIR; m.received()
    await vi.waitFor(() => expect(m.calls.length).toBe(3))
    expect(seen).toHaveBeenCalled()
    off()
  })

  it('tells the page when they were deleted', async () => {
    const seen = vi.fn(), off = onRecordings(seen)
    await clearRecordings()
    expect(await listRecordings()).toEqual([])
    expect(seen).toHaveBeenCalledTimes(1)
    off()
  })
})
