'use client'

import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { cleanMeetingUrl } from '@/lib/ops/template'
import { formatDateIST } from '@/lib/date-utils'
import { MATERIAL_ACCEPT, uploadMaterial, validateMaterialFile } from '@/lib/upload-material'
import { api, batches, dateTime, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, roster, rowClass, Status, useAction, useResource, userId, Workspace } from './shared'

type LiveClass = { id: string; batch_id: string; topic: string | null; meeting_url: string | null; status: string; scheduled_at: string | null; started_at: string | null }

export function LiveClasses({ role }: { role: 'student' | 'tutor' }) {
  const [batch, setBatch] = useState('')
  const [url, setUrl] = useState('')
  const [manualMeeting, setManualMeeting] = useState(false)
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const available = await batches(role)
    if (!available.length) return { available, classes: [], defaults: [], joined: [] }
    const db = createClient()
    const ids = available.map(item => item.id)
    const [classes, defaults] = await Promise.all([
      read<LiveClass[]>(db.from('live_classes').select('id,batch_id,topic,meeting_url,status,scheduled_at,started_at').in('batch_id', ids).in('status', ['live','active','scheduled','ended']).order('created_at', { ascending: false }).limit(80)),
      role === 'tutor'
        ? read<{ batch_id: string; meeting_url: string }[]>(db.from('batch_live_settings').select('batch_id,meeting_url').in('batch_id', ids))
        : [],
    ])
    const joined = role === 'student' && classes.length
      ? await read<{ live_class_id: string }[]>(db.from('live_class_attendance').select('live_class_id').eq('student_id', await userId()).in('live_class_id', classes.map(item => item.id)))
      : []
    return { available, classes, defaults, joined }
  }, [role]))

  function start(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    void action.run(async () => {
      const when = String(form.get('scheduledAt') || '')
      const scheduledAt = when ? new Date(when + ':00+05:30') : null
      if (scheduledAt && scheduledAt.getTime() <= Date.now() + 120000) throw new Error('Schedule at least two minutes in advance.')
      await api('/api/live/start', { batchId: batch, topic: form.get('topic'), meetingUrl: meetingUrl, scheduledAt: scheduledAt?.toISOString(), saveDefault: form.has('saveDefault') })
      data.reload()
    }, 'Class saved.')
  }

  const meetingUrl = manualMeeting ? url : data.value?.defaults.find(item => item.batch_id === batch)?.meeting_url ?? ''
  async function changeStatus(item: LiveClass, status: 'cancelled' | 'ended') {
    const db = createClient()
    const saved = await read<{ id: string } | null>(db.from('live_classes').update({
      status, ...(status === 'ended' ? { ended_at: new Date().toISOString() } : {}),
    }).eq('id', item.id).eq('status', item.status).select('id').maybeSingle())
    if (!saved) throw new Error('This class has changed. Refresh and try again.')
    data.reload()
  }

  return <Workspace title="Live Classes">
    <ResourceStatus resource={data} />
    {role === 'tutor' && !!data.value?.available.length && <Panel title="Start or schedule a class">
      <form className={formClass} onSubmit={start}>
        <Picker label="Batch" options={data.value.available} value={batch} onChange={value => { setBatch(value); setManualMeeting(false) }} required />
        <Field label="Topic"><input className={fieldClass} name="topic" maxLength={120} /></Field>
        <Field label="Meeting link"><input className={fieldClass} type="url" value={meetingUrl} onChange={event => { setUrl(event.target.value); setManualMeeting(true) }} required /></Field>
        <Field label="Scheduled time (India time, optional)"><input className={fieldClass} type="datetime-local" name="scheduledAt" /></Field>
        <label className={rowClass}><input name="saveDefault" type="checkbox" /> Save this link for the batch</label>
        <Button disabled={action.busy}>Save class</Button>
      </form>
    </Panel>}
    <Status message={action.message} error={action.failed} />
    {data.value?.classes.length === 0 && <Status message="There are no live, scheduled, or recently ended classes." />}
    {data.value?.classes.map(item => {
      const live = ['live', 'active'].includes(item.status)
      const joined = data.value?.joined.some(row => row.live_class_id === item.id)
      const safeUrl = cleanMeetingUrl(item.meeting_url)
      return <Panel key={item.id} title={item.topic || 'Live class'}>
        <p className="text-sm text-muted-foreground">{data.value?.available.find(row => row.id === item.batch_id)?.name} · {dateTime(item.scheduled_at || item.started_at)} · {item.status}{joined ? ' · Joined' : ''}</p>
        <div className={rowClass}>
          {live && safeUrl && <Button asChild><a href={safeUrl} target="_blank" rel="noopener noreferrer" onClick={() => {
            if (role !== 'student' || joined) return
            void action.run(async () => {
              const db = createClient()
              const uid = await userId()
              await read(db.from('live_class_attendance').insert({ live_class_id: item.id, student_id: uid }))
              data.reload()
            })
          }}>Join class</a></Button>}
          {role === 'tutor' && item.status === 'scheduled' && <>
            <Button disabled={action.busy} onClick={() => void action.run(async () => { await api('/api/live/start', { classId: item.id }); data.reload() }, 'Class started.')}>Start now</Button>
            <Button variant="outline" disabled={action.busy} onClick={() => void action.run(() => changeStatus(item, 'cancelled'), 'Class cancelled.')}>Cancel class</Button>
          </>}
          {role === 'tutor' && live && <Button variant="outline" disabled={action.busy} onClick={() => void action.run(() => changeStatus(item, 'ended'), 'Class ended.')}>End class</Button>}
        </div>
        {role === 'tutor' && item.status === 'ended' && item.started_at && <details className="border-t pt-3">
          <summary className="cursor-pointer font-medium">Attendance and class notes</summary>
          <ClassFollowup item={item} />
        </details>}
      </Panel>
    })}
  </Workspace>
}

function ClassFollowup({ item }: { item: LiveClass }) {
  const [review, setReview] = useState(false)
  const [changes, setChanges] = useState<Record<string, boolean>>({})
  const action = useAction()
  const resource = useResource(useCallback(async () => {
    if (!review) return null
    const [students, joins] = await Promise.all([
      roster(item.batch_id),
      read<{ student_id: string; joined_at: string }[]>(createClient().from('live_class_attendance').select('student_id,joined_at')
        .eq('live_class_id', item.id).order('joined_at').limit(1000)),
    ])
    const joined = new Map<string, string>()
    for (const row of joins) if (!joined.has(row.student_id)) joined.set(row.student_id, row.joined_at)
    return { students, joined }
  }, [item.batch_id, item.id, review]))
  const data = resource.value
  return <div className="mt-4 space-y-4">
    <Button type="button" variant="outline" onClick={() => setReview(!review)}>{review ? 'Hide attendance review' : 'Review attendance from joins'}</Button>
    <Status message={action.message} error={action.failed} />
    {review && <ResourceStatus resource={resource} />}
    {review && data && <form className="space-y-2" onSubmit={event => {
      event.preventDefault()
      if (!window.confirm('Save this attendance register for the class date?')) return
      void action.run(async () => {
        const entries = data.students.map(student => ({ studentId: student.id, status: (changes[student.id] ?? data.joined.has(student.id)) ? 'present' : 'absent' }))
        await api('/api/tutor/attendance/save-sheet', { batchId: item.batch_id, date: formatDateIST(item.started_at), entries })
        await read(createClient().from('live_classes').update({ attendance_marked_at: new Date().toISOString() }).eq('id', item.id).select('id').single())
        setReview(false)
      }, 'Attendance saved.')
    }}>
      {data.students.map(student => <label className={rowClass} key={student.id}>
        <input type="checkbox" checked={changes[student.id] ?? data.joined.has(student.id)} onChange={event => setChanges(current => ({ ...current, [student.id]: event.target.checked }))} />
        {student.name} · {data.joined.has(student.id) ? dateTime(data.joined.get(student.id)) : 'No join recorded'}
      </label>)}
      <Button disabled={action.busy || !data.students.length}>Save attendance</Button>
    </form>}
    <form className={formClass} onSubmit={event => {
      event.preventDefault()
      const form = event.currentTarget
      const values = new FormData(form)
      void action.run(async () => {
        const file = values.get('file')
        if (!(file instanceof File)) throw new Error('Choose a file.')
        const invalid = validateMaterialFile(file)
        if (invalid) throw new Error(invalid)
        const client = createClient()
        const upload = await uploadMaterial(client, file, item.batch_id)
        await read(client.from('batch_materials').insert({
          batch_id: item.batch_id, uploaded_by: await userId(), title: String(values.get('title')).trim(),
          file_name: upload.fileName, file_url: upload.downloadUrl || upload.url,
        }))
        form.reset()
      }, 'Class notes saved to Class Materials.')
    }}>
      <Field label="Class notes title"><input className={fieldClass} name="title" defaultValue={item.topic || 'Live class notes'} required maxLength={120} /></Field>
      <Field label="Class notes attachment"><input className={fieldClass} name="file" type="file" accept={MATERIAL_ACCEPT} required /></Field>
      <Button disabled={action.busy}>Upload class notes</Button>
    </form>
  </div>
}
