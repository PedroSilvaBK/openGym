// @vitest-environment happy-dom
// Settings → Apple Watch: one Apple Health story. The phone's Apple Health switch (Settings → Integrations)
// is the one switch; this page says what the watch makes of it and leads there.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { createRoot } from 'react-dom/client'
import { act } from 'react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'

const mocks = vi.hoisted(() => ({ health: { on: false }, link: { paired: true, installed: true }, files: null }))
vi.mock('../lib/health-sync.js', () => ({ loadHealth: async () => mocks.health, onHealthChange: () => () => {}, initHealthSync: () => {} }))
vi.mock('../lib/watch-sync.ts', () => ({ watchStatus: async () => mocks.link }))

vi.mock('../lib/watch-recordings.js', async original => ({ ...await original(), listRecordings: async () => mocks.files }))

import WatchSettingsPage from './WatchSettings.jsx'
import { useStore } from '../store/useStore.js'
import { setRemoteAuth } from '../lib/api.js'
import { readWatchPrefs, writeWatchStatus, watchLinkState, noteRoutinesSent } from '../lib/watch-settings.js'

globalThis.IS_REACT_ACT_ENVIRONMENT = true
let where = null
function Where() { where = useLocation(); return null }
const roots = []

async function mount() {
  const el = document.createElement('div')
  document.body.replaceChildren(el)
  const root = createRoot(el)
  roots.push(root)
  await act(async () => {
    root.render(<MemoryRouter initialEntries={['/settings/watch']}><Routes>
      <Route path="/settings/watch" element={<WatchSettingsPage />} />
      <Route path="*" element={<Where />} />
    </Routes></MemoryRouter>)
  })
  return el
}
const pill = el => el.querySelector('[data-watch-pill]')?.dataset.watchPill
const row = (el, title) => [...el.querySelectorAll('.lrow')].find(r => r.querySelector('.lrow-t')?.textContent === title)

beforeEach(() => { localStorage.clear(); mocks.health = { on: false }; mocks.link = { paired: true, installed: true }; mocks.files = null; where = null })
// A page left open would render again when a later test changes the store.
afterEach(() => act(async () => { for (const root of roots.splice(0)) root.unmount() }))

describe('Settings → Apple Watch', () => {
  it('shows Apple Health as the phone has it, and leads to its switch', async () => {
    const el = await mount()
    expect(row(el, 'Apple Health').querySelector('.lrow-v').textContent).toBe('Off')
    expect(el.textContent).toContain('Turn on Apple Health and the watch measures your heart rate for every set.')
    expect(row(el, 'Apple Health').querySelector('[role="switch"]')).toBeNull()
    await act(async () => { row(el, 'Apple Health').click() })
    expect(where.pathname).toBe('/settings/apple-health')
    expect(where.state).toEqual({ find: 'Write to Apple Health' })
  })

  // CodeRabbit on #1109: with the Health module off, Apple Health's page is not there (Settings sends
  // the tap back to its first screen), so the row leads to the module's switch instead.
  it('with the Health module off, leads to the Health module in Modules', async () => {
    const S = useStore.getState().S
    useStore.setState({ S: { ...S, modules: { ...(S.modules || {}), health: false } } })
    try {
      const el = await mount()
      await act(async () => { row(el, 'Apple Health').click() })
      expect(where.pathname).toBe('/settings/modules')
      expect(where.state).toEqual({ find: 'Health' })
    } finally { useStore.setState({ S }) }
  })

  it('says when the watch was not allowed to', async () => {
    mocks.health = { on: true }
    writeWatchStatus({ health: 'denied' })
    const el = await mount()
    expect(row(el, 'Apple Health').querySelector('.lrow-v').textContent).toBe('Not allowed')
    expect(el.textContent).toContain('Allow it in the Health app on your iPhone.')
  })

  // TestFlight "the watch is not syncing": the page shows whether the watch app ever checked in
  // (it does each time it starts), so "installed" alone no longer reads as "in touch".
  it('says whether the watch has checked in, and when it last did', async () => {
    let el = await mount()
    expect(el.textContent).toContain('Open openGym on the watch once.')
    writeWatchStatus({ health: 'on', at: Date.now() - 5 * 60e3 })
    el = await mount()
    expect(el.textContent).toContain('Last heard 5 minutes ago')
    expect(el.textContent).not.toContain('Open openGym on the watch once.')
  })

  it('has the switch for opening on the watch, on to begin with', async () => {
    const el = await mount()
    const sw = row(el, 'Open on the watch').querySelector('[role="switch"]')
    expect(sw.getAttribute('aria-checked')).toBe('true')
    await act(async () => { sw.click() })
    expect(readWatchPrefs().autoShow).toBe(false)
  })

  it('lets you pick what the watch shows, one switch at a time, clean to begin with', async () => {
    const el = await mount()
    const sw = title => row(el, title).querySelector('[role="switch"]')
    expect(sw('Exercise animation').getAttribute('aria-checked')).toBe('true')
    expect(sw('Calories').getAttribute('aria-checked')).toBe('true')
    expect(row(el, 'Time so far')).toBeUndefined()
    await act(async () => { sw('Calories').click() })
    await act(async () => { sw('Exercise animation').click() })
    expect(readWatchPrefs().show).toMatchObject({ kcal: false, clip: false, hr: true, rest: 'ring' })
    expect(row(el, 'The Digital Crown turns first')).toBeUndefined()
  })

  it('shows the rest timer as two watch screens to pick from', async () => {
    const el = await mount()
    const radios = () => [...el.querySelectorAll('[role="radiogroup"] [role="radio"]')]
    expect(el.querySelector('[role="radiogroup"]').getAttribute('aria-label')).toBe('Rest timer')
    expect(radios().map(r => r.textContent)).toEqual(['Progress bar', 'Countdown only'])
    expect(radios().every(r => r.querySelector('img').alt)).toBe(true)
    expect(radios().map(r => r.getAttribute('aria-checked'))).toEqual(['true', 'false'])
    await act(async () => { radios()[1].click() })
    expect(readWatchPrefs().show.rest).toBe('plain')
    expect(radios().map(r => r.getAttribute('aria-checked'))).toEqual(['false', 'true'])
    await act(async () => { radios()[1].dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true, cancelable: true })) })
    expect(readWatchPrefs().show.rest).toBe('ring')
    expect(radios().map(r => r.tabIndex)).toEqual([0, -1])
  })

  // Every state of the link says what to do next, in one pill on top.
  it('tells you what to do next, whatever state the watch is in', async () => {
    const todo = el => el.querySelector('.wpill-todo')?.textContent
    mocks.link = { paired: false, installed: false }
    let el = await mount()
    expect(pill(el)).toBe('setup')
    expect(todo(el)).toBe('Pair a watch in the Watch app.')
    mocks.link = { paired: true, installed: false }
    el = await mount()
    expect(pill(el)).toBe('setup')
    expect(todo(el)).toBe('Install openGym from the Watch app.')
    mocks.link = { paired: true, installed: true, reachable: false }
    el = await mount()
    expect(pill(el)).toBe('away')
    expect(todo(el)).toBe('Open openGym on the watch once.')
    writeWatchStatus({ health: 'on', at: Date.now() - 5 * 60e3 })
    el = await mount()
    expect(pill(el)).toBe('away')
    expect(el.querySelector('.wpill').textContent).toBe('Not in reachLast heard 5 minutes ago')
    expect(todo(el)).toBe('Open openGym on the watch, or bring it closer.')
    mocks.link = { paired: true, installed: true, reachable: true }
    el = await mount()
    expect(pill(el)).toBe('connected')
    expect(todo(el)).toBeUndefined()   // all well: one calm line, no next step
    expect(el.querySelector('.wpill-sign rect')).toBeTruthy()   // the Apple Watch's square face
  })

  it('has no pill with the switch off: the watch gets nothing', async () => {
    const el = await mount()
    await act(async () => { row(el, 'Send workouts to the watch').querySelector('[role="switch"]').click() })
    expect(el.querySelector('[data-watch-pill]')).toBeNull()
  })

  it('follows the link while the page is open: the app installed on the watch shows without leaving the page', async () => {
    vi.useFakeTimers()
    try {
      mocks.link = { paired: true, installed: false }
      const el = await mount()
      await act(async () => { await vi.advanceTimersByTimeAsync(10) })
      expect(pill(el)).toBe('setup')
      mocks.link = { paired: true, installed: true, reachable: true }
      await act(async () => { await vi.advanceTimersByTimeAsync(4100) })
      expect(pill(el)).toBe('connected')
      await act(async () => { document.body.replaceChildren() })
    } finally { vi.useRealTimers() }
  })

  it('watchLinkState: the link still starting is not "no watch"', () => {
    expect(watchLinkState(null)).toBe('checking')
    expect(watchLinkState({ activated: false, paired: false, installed: false })).toBe('starting')
    expect(watchLinkState({ activated: true, paired: false })).toBe('unpaired')
    expect(watchLinkState({ paired: true, installed: false })).toBe('missing')
    expect(watchLinkState({ paired: true, installed: true }, null)).toBe('silent')
    expect(watchLinkState({ paired: true, installed: true }, { at: 5 })).toBe('away')
    expect(watchLinkState({ paired: true, installed: true, reachable: true }, null)).toBe('live')
  })
})

describe('Routines on the watch, in the pill', () => {
  const at = Date.now() - 5 * 60e3
  beforeEach(() => { mocks.link = { paired: true, installed: true, reachable: true } })
  afterEach(() => noteRoutinesSent(null))
  it('says all of them are there, with how many and when the watch was last heard', async () => {
    noteRoutinesSent({ hash: 'h1', count: 24 })
    writeWatchStatus({ health: 'off', version: '1.4.6', at, routinesHash: 'h1', routinesCount: 24 })
    const el = await mount()
    expect(pill(el)).toBe('connected')
    expect(el.querySelector('.wpill').textContent).toContain('24 routines · Last heard 5 minutes ago')
    expect(el.querySelector('[data-watch-pill]').getAttribute('aria-live')).toBe('polite')
  })
  it('says syncing while the watch shows another list', async () => {
    noteRoutinesSent({ hash: 'h2', count: 24 })
    writeWatchStatus({ health: 'off', version: '1.4.6', at, routinesHash: '', routinesCount: 16 })
    const el = await mount()
    expect(pill(el)).toBe('syncing')
    expect(el.querySelector('.wpill-todo').textContent).toBe('Keep openGym open on the watch for a moment.')
  })
  it('asks for an update from a watch app that does not report it', async () => {
    noteRoutinesSent({ hash: 'h2', count: 24 })
    writeWatchStatus({ health: 'off', version: '1.4.5', at })
    const el = await mount()
    expect(pill(el)).toBe('update')
    expect(el.querySelector('.wpill-todo').textContent).toBe('Update openGym on the watch.')
  })
  it('says nothing about routines with nothing sent', async () => {
    writeWatchStatus({ health: 'off', version: '1.4.6', at, routinesHash: '', routinesCount: 0 })
    const el = await mount()
    expect(pill(el)).toBe('connected')
    expect(el.querySelector('.wpill').textContent).not.toContain('routines')
  })
})

describe('Settings → Apple Watch, the motion recordings', () => {
  it('lists the motion recordings on this phone, and nothing without the watch app', async () => {
    expect((await mount()).textContent).not.toContain('Watch recordings')
    mocks.files = []
    let el = await mount()
    expect(el.textContent).toContain('None yet. Switch on “Record motion” on the watch to collect some.')
    expect(row(el, 'Share')).toBeUndefined()
    mocks.files = [{ name: 'opengym-20261227-180000.json', uri: 'a', bytes: 1048576 }, { name: 'opengym-20261227-180000.motion', uri: 'b', bytes: 1048576 }]
    el = await mount()
    expect(row(el, 'Share').querySelector('.lrow-v').textContent).toBe('1 · 2.0 MB')
    expect(row(el, 'Delete')).toBeDefined()
    // No server to send them to.
    expect(row(el, 'Upload now')).toBeUndefined()
    expect(el.textContent).toContain('It stays on this phone until you share it.')
  })

  it('says how many the paired server has, and offers to upload the rest', async () => {
    mocks.files = [{ name: 'opengym-20261227-180000.json', uri: 'a', bytes: 1048576 }]
    setRemoteAuth('https://gym.example', 't')
    const { refreshConfig } = useStore.getState()
    useStore.setState({ refreshConfig: async () => ({ recordings: { chunkBytes: 4 } }) })
    const answer = JSON.stringify({ recordings: [{ bytes: 1048576 }, { bytes: 2097152 }] })
    vi.stubGlobal('fetch', vi.fn(async () => new Response(answer, { headers: { 'Content-Type': 'application/json' } })))
    try {
      const el = await mount()
      await vi.waitFor(() => expect(row(el, 'On your server')?.querySelector('.lrow-v').textContent).toBe('2 · 3.0 MB'))
      expect(row(el, 'Upload now')).toBeDefined()
      expect(el.textContent).not.toContain('It stays on this phone until you share it.')
    } finally {
      vi.unstubAllGlobals()
      useStore.setState({ refreshConfig })
      setRemoteAuth('', null)
    }
  })
})
