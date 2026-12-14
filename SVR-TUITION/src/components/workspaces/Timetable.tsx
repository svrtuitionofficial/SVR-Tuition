'use client'

import Link from 'next/link'
import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { parseScheduleSlot } from '@/lib/schedule-slot'
import { api, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, rowClass, Status, today, useAction, useResource, Workspace } from './shared'

const db = createClient
const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday']
type Batch = { id: string; name: string; schedule: { days?: string[]; time?: string } | null; room_id: string | null }
type Room = { id: string; name: string; capacity: number | null }
type Holiday = { id: string; name: string; date: string; applies_to: string; batch_ids: string[]; notified_at: string | null }

export function Timetable() {
  const [batchId, setBatch] = useState('')
  const [day, setDay] = useState(days[0])
  const [room, setRoom] = useState<Room | null>(null)
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const client = db()
    const [batches, rooms, holidays, tutors] = await Promise.all([
      read<Batch[]>(client.from('batches').select('id,name,schedule,room_id').eq('is_active', true).order('name')),
      read<Room[]>(client.from('rooms').select('id,name,capacity').eq('is_active', true).order('name')),
      read<Holiday[]>(client.from('holidays').select('id,name,date,applies_to,batch_ids,notified_at').gte('date', today()).order('date')),
      read<{ batch_id: string; tutor_id: string }[]>(client.from('batch_tutors').select('batch_id,tutor_id')),
    ])
    return { batches, rooms, holidays, tutors }
  }, []))
  const current = data.value?.batches.find(batch => batch.id === batchId)
  const classes = data.value?.batches.filter(batch => batch.schedule?.days?.some(item => item.toLowerCase() === day.toLowerCase())) ?? []
  const conflicts = classes.flatMap((batch, index) => {
    const slot = parseScheduleSlot(batch.schedule?.time ?? '')
    if (!slot) return []
    const tutors = new Set(data.value?.tutors.filter(link => link.batch_id === batch.id).map(link => link.tutor_id))
    return classes.slice(index + 1).flatMap(other => {
      const compare = parseScheduleSlot(other.schedule?.time ?? '')
      if (!compare || slot.start >= (compare.end ?? compare.start + 60) || compare.start >= (slot.end ?? slot.start + 60)) return []
      return batch.room_id && batch.room_id === other.room_id || data.value?.tutors.some(link => link.batch_id === other.id && tutors.has(link.tutor_id))
        ? [`${batch.name} overlaps with ${other.name} for a shared room or tutor.`] : []
    })
  })
  return <Workspace title="Timetable">
    <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
    {data.value && <>
      <Panel title="Weekly timetable">
        <div className={rowClass}>{days.map(value => <Button type="button" key={value} size="sm" variant={value === day ? 'default' : 'outline'} aria-pressed={day === value} onClick={() => setDay(value)}>{value}</Button>)}</div>
        {conflicts.map(conflict => <Status key={conflict} message={conflict} error />)}
        {!classes.length && <Status message={`No classes scheduled on ${day}.`} />}
        {classes.map(batch => <div className="flex flex-wrap justify-between gap-2 border-b pb-2" key={batch.id}>
          <p>{batch.schedule?.time || 'Time pending'} · {batch.name} · {data.value?.rooms.find(item => item.id === batch.room_id)?.name ?? 'No room assigned'}</p>
          <Button size="sm" variant="outline" onClick={() => setBatch(batch.id)}>Edit schedule</Button>
        </div>)}
        <Button asChild variant="outline"><Link href="/admin/timings">Set one-day timing or cancellation</Link></Button>
      </Panel>
      <Panel title="Batch schedule">
        <Picker label="Batch" value={batchId} onChange={setBatch} options={data.value.batches} />
        {current && <form key={current.id} className="space-y-3" onSubmit={event => {
          event.preventDefault()
          const values = new FormData(event.currentTarget)
          void action.run(async () => {
            const start = String(values.get('start') || ''), end = String(values.get('end') || '')
            if (end && (!start || end <= start)) throw new Error('The class must finish after it starts.')
            const time = start ? (end ? `${start}-${end}` : start) : String(values.get('existingTime') || '')
            await read(db().from('batches').update({
              room_id: values.get('room') || null, schedule: { ...current.schedule, days: values.getAll('days'), time },
            }).eq('id', current.id).select('id').single())
            data.reload()
          }, 'Schedule saved.')
        }}>
          <fieldset className={rowClass}><legend className="mb-2">Class days</legend>{days.map(value => <label className={rowClass} key={value}>
            <input name="days" type="checkbox" value={value} defaultChecked={current.schedule?.days?.some(item => item.toLowerCase() === value.toLowerCase())} />{value}
          </label>)}</fieldset>
          <div className={formClass}>
            <Field label="Start time (India time)"><input className={fieldClass} type="time" name="start" /></Field>
            <Field label="End time (India time)"><input className={fieldClass} type="time" name="end" /></Field>
            {!!current.schedule?.time && <p className="text-sm text-muted-foreground">Current time: {current.schedule.time}</p>}
            <input type="hidden" name="existingTime" value={current.schedule?.time ?? ''} />
            <Field label="Room"><select className={fieldClass} name="room" defaultValue={current.room_id ?? ''}>
              <option value="">No room</option>{data.value.rooms.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select></Field>
          </div>
          <Button disabled={action.busy}>Save schedule</Button>
        </form>}
      </Panel>
      <Panel title="Rooms">
        <form className={formClass} key={room?.id ?? 'new'} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void action.run(async () => {
            const row = { name: String(values.get('name') ?? '').trim(), capacity: values.get('capacity') ? Number(values.get('capacity')) : null }
            const query = db().from('rooms')
            await read(room ? query.update(row).eq('id', room.id).select('id').single() : query.insert(row))
            setRoom(null); form.reset(); data.reload()
          }, 'Room saved.')
        }}>
          <Field label="Room name"><input className={fieldClass} name="name" defaultValue={room?.name} maxLength={60} required /></Field>
          <Field label="Capacity (optional)"><input className={fieldClass} name="capacity" defaultValue={room?.capacity ?? ''} type="number" min={1} max={1000} /></Field>
          <div className={rowClass}><Button disabled={action.busy}>{room ? 'Update room' : 'Add room'}</Button>
            {room && <Button type="button" variant="outline" onClick={() => setRoom(null)}>Cancel</Button>}</div>
        </form>
        {data.value.rooms.map(item => <div className={rowClass} key={item.id}>
          <span>{item.name}{item.capacity ? ` · ${item.capacity} seats` : ''}</span>
          <Button size="sm" variant="outline" onClick={() => setRoom(item)}>Edit</Button>
          <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
            if (window.confirm(`Remove ${item.name} from the timetable?`)) void action.run(async () => {
              await read(db().from('rooms').delete().eq('id', item.id).select('id').single()); data.reload()
            }, 'Room removed.')
          }}>Delete</Button>
        </div>)}
      </Panel>
      <Panel title="Holidays">
        <form className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void action.run(async () => {
            const ids = values.getAll('holidayBatches')
            await read(db().from('holidays').insert({ name: values.get('name'), date: values.get('date'), applies_to: ids.length ? 'batches' : 'all', batch_ids: ids }))
            form.reset(); data.reload()
          }, 'Holiday saved.')
        }}>
          <Field label="Holiday name"><input className={fieldClass} name="name" required maxLength={80} /></Field>
          <Field label="Date"><input className={fieldClass} name="date" type="date" min={today()} required /></Field>
          <fieldset className="max-h-40 space-y-2 overflow-auto rounded-xl border p-2"><legend>Select batches, or leave clear for all batches</legend>
            {data.value.batches.map(batch => <label className={rowClass} key={batch.id}><input type="checkbox" name="holidayBatches" value={batch.id} /> {batch.name}</label>)}
          </fieldset>
          <Button className="self-end" disabled={action.busy}>Add holiday</Button>
        </form>
        {data.value.holidays.map(holiday => <div className={rowClass} key={holiday.id}>
          <span>{holiday.date} · {holiday.name} · {holiday.applies_to === 'all' ? 'All batches' : `${holiday.batch_ids.length} batches`}</span>
          <Button size="sm" variant="outline" disabled={action.busy || !!holiday.notified_at} onClick={() => {
            if (window.confirm('Notify the affected families of this holiday?')) void action.run(async () => {
              await api('/api/notifications/send', { title: 'Tuition holiday', message: `${holiday.name} on ${holiday.date}`, type: 'class', link: '/student/calendar',
                recipients: holiday.applies_to === 'all' ? 'all' : holiday.batch_ids.map(id => `batch:${id}`),
              })
              await read(db().from('holidays').update({ notified_at: new Date().toISOString() }).eq('id', holiday.id).select('id').single())
              data.reload()
            }, 'Families notified.')
          }}>{holiday.notified_at ? 'Families notified' : 'Notify families'}</Button>
          <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
            if (window.confirm(`Remove the ${holiday.name} holiday?`)) void action.run(async () => {
              await read(db().from('holidays').delete().eq('id', holiday.id).select('id').single()); data.reload()
            }, 'Holiday removed.')
          }}>Delete</Button>
        </div>)}
      </Panel>
    </>}
  </Workspace>
}
