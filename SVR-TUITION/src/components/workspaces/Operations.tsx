'use client'

import Link from 'next/link'
import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { isStagingWhatsAppBlocked } from '@/lib/staging-guard'
import { CHANNELS, renderTemplate, SEND_TO, TEMPLATE_CATEGORIES, type TemplateVars } from '@/lib/ops/template'
import { MessagingSettings, WhatsAppQueue } from './MessagingSettings'
import { api, batches, dateTime, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, roster, rowClass, Status, useAction, useResource, userId, Workspace } from './shared'

const db = createClient
const str = (form: FormData, field: string) => String(form.get(field) ?? '').trim()
const fromIst = (value: string) => value ? new Date(value + ':00+05:30').toISOString() : null
const toIst = (value?: string | null) => value ? new Date(Date.parse(value) + 19800000).toISOString().slice(0, 16) : ''
const label = (value: string) => value.replaceAll('_', ' ')
const LEAD_STATES = ['new', 'contacted', 'demo_scheduled', 'demo_done', 'joined', 'lost']
const SOURCES = ['walk_in', 'website', 'referral', 'phone', 'social', 'other']

type Lead = {
  id: string; name: string; phone: string | null; parent_name: string | null; parent_phone: string | null; email: string | null
  standard: string | null; board: string | null; area: string | null; subjects: string[]; status: string
  lost_reason: string | null; notes: string | null; source: string; referral_code: string | null
  next_follow_up_at: string | null; demo_at: string | null; demo_batch_id: string | null; converted_student_id: string | null
}

export function Admissions() {
  const [editing, setEditing] = useState<Lead | 'new' | null>(null)
  const [stage, setStage] = useState('')
  const [query, setQuery] = useState('')
  const data = useResource(useCallback(() => read<Lead[]>(db().from('leads').select('*').order('created_at', { ascending: false }).limit(1000)), []))
  const visible = data.value?.filter(row => (!stage || row.status === stage)
    && [row.name, row.parent_name, row.parent_phone, row.standard].some(value => value?.toLowerCase().includes(query.toLowerCase()))) ?? []
  return <Workspace title="Admissions">
    {editing ? <LeadEditor key={editing === 'new' ? 'new' : editing.id} lead={editing === 'new' ? null : editing} close={() => { setEditing(null); data.reload() }} />
      : <>
        <div className={rowClass}>
          <Button onClick={() => setEditing('new')}>Add enquiry</Button>
          <Button asChild variant="outline"><Link href="/enquire">Public enquiry form</Link></Button>
        </div>
        <Panel>
          <div className={formClass}>
            <Field label="Search enquiries"><input className={fieldClass} value={query} onChange={event => setQuery(event.target.value)} /></Field>
            <Picker label="Stage" options={LEAD_STATES.map(value => ({ id: value, name: label(value) }))} value={stage} onChange={setStage} placeholder="All stages" />
          </div>
          <ResourceStatus resource={data} />
          {data.value && !visible.length && <Status message="No enquiries match this view." />}
          {visible.map(row => <div key={row.id} className="flex flex-wrap items-center justify-between gap-2 border-b pb-2">
            <div><p className="font-semibold">{row.name} · <span className="capitalize">{label(row.status)}</span></p>
              <p className="text-sm text-muted-foreground">{[row.standard, row.parent_phone, row.next_follow_up_at && `Follow-up ${dateTime(row.next_follow_up_at)}`].filter(Boolean).join(' · ')}</p></div>
            <Button size="sm" variant="outline" onClick={() => setEditing(row)}>Open enquiry</Button>
          </div>)}
        </Panel>
      </>}
  </Workspace>
}

function LeadEditor({ lead, close }: { lead: Lead | null; close: () => void }) {
  const [current, setCurrent] = useState(lead)
  const [batch, setBatch] = useState('')
  const [stage, setStage] = useState(lead?.status ?? 'new')
  const action = useAction()
  const available = useResource(useCallback(() => batches('admin'), []))
  const id = current?.id
  const activities = useResource(useCallback(() => id ? read<{ id: string; kind: string; note: string | null; created_at: string }[]>(
    db().from('lead_activities').select('id,kind,note,created_at').eq('lead_id', id).order('created_at', { ascending: false }).limit(100),
  ) : Promise.resolve([]), [id]))
  return <>
    <div className={rowClass}><Button variant="outline" onClick={close}>Back to enquiries</Button>
      {current?.parent_phone && (isStagingWhatsAppBlocked()
        ? <Button variant="outline" disabled title="Outbound calls are sandboxed in staging">Call parent (Sandboxed)</Button>
        : <Button asChild variant="outline"><a href={`tel:${current.parent_phone.replace(/[^+\d]/g, '')}`}>Call parent</a></Button>)}
    </div>
    <Status message={action.message} error={action.failed} />
    <Panel title={current ? current.name : 'New enquiry'}>
      <form className={formClass} key={current ? `${current.id}:${current.status}:${current.demo_at}` : 'new'} onSubmit={event => {
        event.preventDefault()
        const form = new FormData(event.currentTarget)
        void action.run(async () => {
          const uid = await userId()
          const row = {
            name: str(form, 'name'), parent_name: str(form, 'parent_name') || null,
            phone: str(form, 'phone') || null, parent_phone: str(form, 'parent_phone') || null, email: str(form, 'email') || null,
            standard: str(form, 'standard') || null, board: str(form, 'board') || null, area: str(form, 'area') || null,
            subjects: str(form, 'subjects').split(',').map(item => item.trim()).filter(Boolean), notes: str(form, 'notes') || null,
            status: stage, source: str(form, 'source'), referral_code: str(form, 'referral_code') || null,
            lost_reason: stage === 'lost' ? str(form, 'lost_reason') || null : null, next_follow_up_at: fromIst(str(form, 'follow')),
          }
          const leads = db().from('leads')
          const saved = await read<Lead>(id ? leads.update({
            ...row, ...(row.next_follow_up_at !== current?.next_follow_up_at ? { follow_up_notified_at: null } : {}),
          }).eq('id', id).select('*').single() : leads.insert({ ...row, created_by: uid }).select('*').single())
          setCurrent(saved)
          if (!id || stage !== current?.status) {
            await read(db().from('lead_activities').insert({ lead_id: saved.id, kind: id ? 'status' : 'created', from_status: current?.status, to_status: stage, created_by: uid }))
            activities.reload()
          }
        }, 'Enquiry saved.')
      }}>
        <Field label="Student name"><input className={fieldClass} name="name" defaultValue={current?.name} required maxLength={120} /></Field>
        <Field label="Parent name"><input className={fieldClass} name="parent_name" defaultValue={current?.parent_name ?? ''} maxLength={120} /></Field>
        <Field label="Student phone"><input className={fieldClass} type="tel" name="phone" defaultValue={current?.phone ?? ''} maxLength={20} /></Field>
        <Field label="Parent phone"><input className={fieldClass} type="tel" name="parent_phone" defaultValue={current?.parent_phone ?? ''} maxLength={20} /></Field>
        <Field label="Email"><input className={fieldClass} type="email" name="email" defaultValue={current?.email ?? ''} maxLength={200} /></Field>
        <Field label="Class"><input className={fieldClass} name="standard" defaultValue={current?.standard ?? ''} maxLength={40} /></Field>
        <Field label="Board"><input className={fieldClass} name="board" defaultValue={current?.board ?? ''} maxLength={40} /></Field>
        <Field label="Area"><input className={fieldClass} name="area" defaultValue={current?.area ?? ''} maxLength={120} /></Field>
        <Field label="Subjects, separated by commas"><input className={fieldClass} name="subjects" defaultValue={current?.subjects.join(', ')} /></Field>
        <Field label="Source"><select name="source" className={fieldClass} defaultValue={current?.source ?? 'walk_in'}>{SOURCES.map(value => <option key={value} value={value}>{label(value)}</option>)}</select></Field>
        <Field label="Referral code"><input className={fieldClass} name="referral_code" defaultValue={current?.referral_code ?? ''} maxLength={40} /></Field>
        <Field label="Stage"><select className={fieldClass} value={stage} onChange={event => setStage(event.target.value)}>{LEAD_STATES.map(value => <option key={value} value={value}>{label(value)}</option>)}</select></Field>
        {stage === 'lost' && <Field label="Reason for closing"><input className={fieldClass} name="lost_reason" defaultValue={current?.lost_reason ?? ''} maxLength={300} /></Field>}
        <Field label="Next follow-up (India time)"><input className={fieldClass} type="datetime-local" name="follow" defaultValue={toIst(current?.next_follow_up_at)} /></Field>
        <Field label="Notes"><textarea className={fieldClass} name="notes" defaultValue={current?.notes ?? ''} maxLength={2000} /></Field>
        <Button disabled={action.busy}>Save enquiry</Button>
      </form>
    </Panel>
    {current && <>
      <LeadConversion key={current.id} lead={current} available={available.value ?? []} complete={saved => {
        setCurrent(saved); setStage(saved.status); activities.reload()
      }} />
      <Panel title="Book a demo">
        {current.demo_at && <p>Current demo: {dateTime(current.demo_at)}</p>}
        <ResourceStatus resource={available} />
        <form className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = new FormData(event.currentTarget)
          void action.run(async () => {
            await api(`/api/admissions/leads/${current.id}/demo`, { batchId: batch, demoAt: fromIst(str(form, 'when')), note: str(form, 'note') })
            setCurrent(await read<Lead>(db().from('leads').select('*').eq('id', current.id).single()))
            setStage('demo_scheduled'); activities.reload()
          }, 'Demo booked. Tutors were notified.')
        }}>
          <Picker label="Batch" required options={available.value ?? []} value={batch} onChange={setBatch} />
          <Field label="Date and time (India time)"><input className={fieldClass} type="datetime-local" name="when" required defaultValue={toIst(current.demo_at)} /></Field>
          <Field label="Note"><input className={fieldClass} name="note" maxLength={300} /></Field>
          <Button disabled={action.busy}>Book demo and notify tutors</Button>
        </form>
      </Panel>
      <Panel title="Activity">
        <form className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void action.run(async () => {
            await read(db().from('lead_activities').insert({ lead_id: current.id, kind: values.get('kind'), note: str(values, 'note'), created_by: await userId() }))
            form.reset(); activities.reload()
          }, 'Activity saved.')
        }}>
          <Field label="Activity type"><select className={fieldClass} name="kind">{['note', 'call', 'whatsapp', 'follow_up'].map(value => <option key={value} value={value}>{label(value)}</option>)}</select></Field>
          <Field label="Note"><textarea className={fieldClass} name="note" required maxLength={1000} /></Field>
          <Button disabled={action.busy}>Log activity</Button>
        </form>
        <ResourceStatus resource={activities} />
        {activities.value?.map(entry => <p className="border-b pb-2 text-sm" key={entry.id}>{dateTime(entry.created_at)} · {label(entry.kind)}{entry.note ? ` · ${entry.note}` : ''}</p>)}
      </Panel>
    </>}
  </>
}

function LeadConversion({ lead, available, complete }: {
  lead: Lead; available: { id: string; name: string }[]; complete: (data: Lead) => void
}) {
  const [batch, setBatch] = useState(lead.demo_batch_id ?? '')
  const [created, setCreated] = useState<{ id: string; email: string } | null>(null)
  const [note, setNote] = useState('')
  const action = useAction()
  return <Panel title="Convert enquiry to a student">
    <Status message={action.message} error={action.failed} /><Status message={note} />
    {lead.converted_student_id ? <p>Student account linked to this enquiry.</p> : <form className={formClass} onSubmit={event => {
      event.preventDefault()
      const values = new FormData(event.currentTarget)
      if (!window.confirm('Create or link the student account and mark this enquiry as joined?')) return
      void action.run(async () => {
        const client = db()
        const email = created?.email ?? str(values,'email').toLowerCase()
        let account = created
        if (!account) {
          const existing = await read<{ id: string; email: string; role: string } | null>(
            client.from('profiles').select('id,email,role').eq('email',email).maybeSingle(),
          )
          if (existing) {
            if (existing.role !== 'student') throw new Error('This email belongs to a different account role.')
            if (!window.confirm('A student account with this email already exists. Link that account to this enquiry?')) return
            account = existing
          } else {
            const { user } = await api<{ user: { id: string } }>('/api/admin/users', {
              role: 'student', email, password: str(values,'password'), full_name: lead.name, phone: lead.phone || '',
              father_name: lead.parent_name || '', father_phone: lead.parent_phone || '',
            })
            if (!user?.id) throw new Error('Could not confirm the student account was created.')
            account = { id:user.id, email }
          }
          setCreated(account)
        }
        if (batch) {
          const existing = await read<{ id: string; is_active: boolean } | null>(
            client.from('enrollments').select('id,is_active').eq('batch_id',batch).eq('student_id',account.id).maybeSingle(),
          )
          if (!existing) await read(client.from('enrollments').insert({ student_id:account.id, batch_id:batch, is_active:true }))
          else if (!existing.is_active) await read(client.from('enrollments').update({ is_active:true }).eq('id',existing.id).select('id').single())
        }
        const updated = await read<Lead>(client.from('leads').update({ status:'joined', converted_student_id:account.id, email, next_follow_up_at:null })
          .eq('id',lead.id).is('converted_student_id',null).select('*').single())
        complete(updated)
        const activity = await client.from('lead_activities').insert({ lead_id:lead.id, kind:'converted', from_status:lead.status, to_status:'joined',
          note:batch ? 'Student account linked and batch enrolment saved.' : 'Student account linked.', created_by:await userId() })
        const referral = lead.referral_code ? await client.rpc('apply_referral', { code:lead.referral_code, new_student_id:account.id }) : null
        if (referral?.error || activity.error) setNote('The account and enquiry were saved. Check the referral credit or activity log.')
      })
    }}>
      {!created && <>
        <Field label="Student sign-in email"><input className={fieldClass} type="email" name="email" defaultValue={lead.email ?? ''} required /></Field>
        <Field label="Temporary password for a new account"><input className={fieldClass} name="password" type="password" autoComplete="new-password" minLength={6} /></Field>
      </>}
      {created && <p>{created.email} is ready. Finish linking the account below.</p>}
      <Picker label="Enroll in batch (optional)" options={available} value={batch} onChange={setBatch} placeholder="Choose later" />
      <Button className="self-end" disabled={action.busy}>{created ? 'Finish conversion' : 'Convert to student'}</Button>
    </form>}
  </Panel>
}

type Template = { id: string; name: string; title: string; body: string; category: string }
type Message = { id: string; title: string; status: string; send_at: string; audience_label: string | null; channels: string[] }
type Preview = { recipients: number; withApp: number; withPhone: number; sample: { name: string; vars: TemplateVars } | null }
type DeliveryDetails = { summary: Record<string, number>; deliveries: { id: string; name: string | null; role: string; push: string | null; email: string | null; read: boolean | null; wa: string | null }[] }
const CHANNEL_LABELS = { inapp: 'In-app', push: 'Push', email: 'Email', whatsapp_queue: 'WhatsApp queue' } as const

export function Messaging({ role }: { role: 'admin' | 'tutor' }) {
  const [title, setTitle] = useState('')
  const [body, setBody] = useState('')
  const [templateId, setTemplate] = useState('')
  const [category, setCategory] = useState('general')
  const [batch, setBatch] = useState('')
  const [student, setStudent] = useState('')
  const [all, setAll] = useState(false)
  const [preview, setPreview] = useState<{ key: string; result: Preview } | null>(null)
  const [shown, setShown] = useState('')
  const [showSettings, setShowSettings] = useState(false)
  const action = useAction()
  const choices = useResource(useCallback(() => batches(role), [role]))
  const people = useResource(useCallback(() => batch ? roster(batch) : Promise.resolve([]), [batch]))
  const templates = useResource(useCallback(() => read<Template[]>(
    db().from('message_templates').select('id,name,title,body,category').order('name'),
  ), []))
  const messages = useResource(useCallback(async () => {
    const query = db().from('scheduled_messages').select('id,title,status,send_at,audience_label,channels').order('created_at', { ascending: false }).limit(80)
    return read<Message[]>(role === 'tutor' ? query.eq('created_by', await userId()) : query)
  }, [role]))
  const detail = useResource(useCallback(() => shown ? api<DeliveryDetails>(`/api/messaging/messages/${shown}`) : Promise.resolve(null), [shown]))
  return <Workspace title="Messaging Hub">
    {role === 'admin' && <Button variant="outline" onClick={() => setShowSettings(!showSettings)}>{showSettings ? 'Hide messaging settings' : 'Manage templates and automatic messages'}</Button>}
    {showSettings && <MessagingSettings onTemplatesChanged={templates.reload} />}
    <Panel title="Compose a message">
      <ResourceStatus resource={choices} /><ResourceStatus resource={templates} />
      <form className={formClass} onChange={() => setPreview(null)} onSubmit={event => {
        event.preventDefault()
        const form = new FormData(event.currentTarget)
        const requestedSchedule = fromIst(str(form, 'scheduled'))
        const payload = {
          title, body, category, templateId: templateId || undefined,
          audience: all ? { all: true } : student ? { studentIds: [student] } : { batchIds: batch ? [batch] : [] },
          audienceLabel: all ? 'All students' : student ? people.value?.find(row => row.id === student)?.name : choices.value?.find(row => row.id === batch)?.name,
          sendTo: str(form, 'sendTo'), channels: form.getAll('channels'), sendAt: requestedSchedule, repeat: str(form, 'repeat'),
        }
        const key = JSON.stringify(payload)
        const mode = (event.nativeEvent as SubmitEvent).submitter?.getAttribute('value')
        void action.run(async () => {
          if (mode !== 'send' || preview?.key !== key) {
            setPreview({ key, result: await api<Preview>('/api/messaging/preview', payload) })
            return
          }
          if (requestedSchedule && Date.parse(requestedSchedule) <= Date.now() + 60000) throw new Error('Choose a scheduled time at least one minute ahead.')
          if (!window.confirm(`${requestedSchedule ? 'Schedule' : 'Send'} this message for ${preview.result.recipients} recipients?`)) throw new Error('Delivery cancelled.')
          await api('/api/messaging/send', payload)
          setPreview(null); setTitle(''); setBody(''); messages.reload()
        }, mode === 'send' && preview?.key === key ? 'Message submitted.' : '')
      }}>
        <Picker label="Template" options={templates.value ?? []} value={templateId} onChange={value => {
          setTemplate(value); setPreview(null)
          const template = templates.value?.find(item => item.id === value)
          if (template) { setTitle(template.title); setBody(template.body); setCategory(template.category) }
        }} placeholder="Write a new message" />
        <Field label="Category"><select className={fieldClass} value={category} onChange={event => setCategory(event.target.value)}>{TEMPLATE_CATEGORIES.map(value => <option key={value} value={value}>{label(value)}</option>)}</select></Field>
        <Field label="Title"><input className={fieldClass} required maxLength={100} value={title} onChange={event => setTitle(event.target.value)} /></Field>
        <Field label="Message"><textarea className={fieldClass} required maxLength={1000} value={body} onChange={event => setBody(event.target.value)} /></Field>
        <p className="text-sm text-muted-foreground">{'{student}, {parent}, {batch}, {date}, {amount}, {month}, {tutor}'}</p>
        {role === 'admin' && <label className={rowClass}><input type="checkbox" checked={all} onChange={event => setAll(event.target.checked)} /> All active students</label>}
        {!all && <>
          <Picker label="Batch" options={choices.value ?? []} value={batch} onChange={value => { setBatch(value); setStudent(''); setPreview(null) }} />
          <Picker label="Individual student (optional)" options={people.value ?? []} value={student} onChange={setStudent} placeholder="Whole batch" />
          {batch && <ResourceStatus resource={people} />}
        </>}
        <Field label="Send to"><select className={fieldClass} name="sendTo" defaultValue="parents">{SEND_TO.map(value => <option key={value}>{value}</option>)}</select></Field>
        <fieldset className={rowClass}><legend className="mb-1 text-sm font-medium">Delivery channels</legend>
          {CHANNELS.map(value => <label className={rowClass} key={value}><input type="checkbox" name="channels" value={value} defaultChecked={value === 'inapp' || value === 'push'} />{CHANNEL_LABELS[value]}</label>)}
        </fieldset>
        <Field label="Schedule (India time, optional)"><input className={fieldClass} type="datetime-local" name="scheduled" /></Field>
        <Field label="Repeat"><select className={fieldClass} name="repeat"><option value="none">Once</option><option value="daily">Daily</option><option value="weekly">Weekly</option></select></Field>
        <div className={rowClass}>
          <Button value="preview" disabled={action.busy || (!batch && !all)}>Preview</Button>
          {!!preview?.result.recipients && <Button value="send" disabled={action.busy}>Confirm delivery</Button>}
        </div>
      </form>
      <Status message={action.message} error={action.failed} />
      {preview && <div className="space-y-2 rounded-xl bg-muted p-4"><p>{preview.result.recipients} recipients · {preview.result.withApp} with app access · {preview.result.withPhone} with a phone number</p>
        {preview.result.sample && <><p className="font-semibold">{renderTemplate(title, preview.result.sample.vars)}</p><p className="whitespace-pre-wrap">{renderTemplate(body, preview.result.sample.vars)}</p></>}
      </div>}
    </Panel>
    <WhatsAppQueue />
    <Panel title="Scheduled messages and delivery history">
      <ResourceStatus resource={messages} />
      {messages.value?.length === 0 && <Status message="No messages have been scheduled or sent." />}
      {messages.value?.map(message => <div className="space-y-2 border-b pb-3" key={message.id}>
        <p className="font-semibold">{message.title}</p>
        <p className="text-sm text-muted-foreground">{message.status} · {dateTime(message.send_at)} · {message.audience_label}</p>
        <div className={rowClass}>
          <Button size="sm" variant="outline" onClick={() => setShown(shown === message.id ? '' : message.id)}>{shown === message.id ? 'Hide delivery' : 'View delivery'}</Button>
          {message.status === 'scheduled' && <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
            if (window.confirm('Cancel all future deliveries of this message?')) void action.run(async () => {
              await api(`/api/messaging/messages/${message.id}`, { action: 'cancel' }, 'PATCH'); messages.reload()
            }, 'Scheduled delivery cancelled.')
          }}>Cancel schedule</Button>}
        </div>
        {shown === message.id && <div className="space-y-2">
          <ResourceStatus resource={detail} />
          {detail.value && <><p className="text-sm">{detail.value.summary.recipients} recipients · {detail.value.summary.read} read · {detail.value.summary.pushSent} push sent · {detail.value.summary.emailSent} emails sent</p>
            {detail.value.deliveries.map(delivery => <p className="text-sm" key={delivery.id}>{delivery.name || delivery.role} · {delivery.read ? 'Read' : 'Unread'} · Push {delivery.push || '—'} · Email {delivery.email || '—'} · WhatsApp {delivery.wa || '—'}</p>)}</>}
        </div>}
      </div>)}
    </Panel>
  </Workspace>
}
