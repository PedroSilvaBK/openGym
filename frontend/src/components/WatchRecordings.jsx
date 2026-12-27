import { useCallback, useEffect, useState } from 'react'
import { t } from '../lib/i18n.js'
import { api, remoteAuth } from '../lib/api.js'
import { fmtMB } from '../lib/media-limits.js'
import { clearRecordings, listRecordings, onRecordings, recordingsTotal, shareRecordings, uploadRecordings } from '../lib/watch-recordings.js'
import { useStore } from '../store/useStore.js'
import { useUI } from '../store/useUI.js'
import { confirmSheet } from '../sheets.jsx'
import { Section, Row } from './ui.jsx'

const amount = ({ count, bytes }) => `${count} · ${t('{0} MB', fmtMB(bytes / 1048576, { fixed: true }))}`

/* Settings → Apple Watch: the motion recordings on this phone (lib/watch-recordings.js), and how
   many the paired server has. Nothing where there is no Apple Watch app. */
export default function WatchRecordings() {
  const [files, setFiles] = useState(null)
  const [onServer, setOnServer] = useState(null)   // { count, bytes }, null: it takes none, or did not answer
  const [busy, setBusy] = useState(false)
  const refreshConfig = useStore(s => s.refreshConfig)
  const read = useCallback(async () => {
    setFiles(await listRecordings())
    const config = remoteAuth() ? await refreshConfig() : null
    if (!config?.recordings) { setOnServer(null); return }
    const list = await api('/api/recordings').then(r => r.recordings, () => null)
    setOnServer(list && { count: list.length, bytes: list.reduce((n, r) => n + r.bytes, 0) })
  }, [refreshConfig])
  useEffect(() => { read(); return onRecordings(read) }, [read])
  if (!files) return null

  const upload = async () => {
    setBusy(true)
    const r = await uploadRecordings(await refreshConfig()).catch(e => ({ error: e.message }))
    setBusy(false)
    if (!r || r.error) useUI.getState().toast(t('Couldn’t upload. They stay on this phone and go up next time.'))
  }
  const remove = () => confirmSheet({
    title: t('Delete the watch recordings?'), confirmText: t('Delete'), danger: true, onConfirm: clearRecordings,
  })
  const about = t('Motion your Apple Watch recorded during workouts, to train set detection.')
  return (
    <Section title={t('Watch recordings')} footer={onServer ? about : `${about} ${t('It stays on this phone until you share it.')}`}>
      {onServer && <Row icon="cloud" iconTint="var(--grey)" title={t('On your server')} value={amount(onServer)} />}
      {files.length > 0 ? <>
        {onServer && <Row icon="arrowUp" iconTint="var(--blue)" title={t('Upload now')} onClick={busy ? undefined : upload} />}
        <Row icon="share" iconTint="var(--blue)" title={t('Share')} value={amount(recordingsTotal(files))} onClick={() => shareRecordings(files).catch(() => {})} />
        <Row icon="trash" danger title={t('Delete')} onClick={remove} />
      </> : <Row icon="watch" iconTint="var(--grey)" title={t('None yet. Switch on “{0}” on the watch to collect some.', t('Record motion'))} />}
    </Section>
  )
}
