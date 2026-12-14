'use client'

import Link from 'next/link'
import { QRCodeSVG } from 'qrcode.react'
import { useCallback, useRef, useState, useSyncExternalStore, type ReactNode } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { certificateTypeLabel, type CertificateType, type Topper } from '@/lib/engagement/public'
import { selectAll } from '@/lib/select-all'
import { safeWebUrl } from '@/lib/open-file'
import { api, dateTime, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, rowClass, Status, today, useAction, useResource, Workspace, type Named } from './shared'

const db = createClient
const school = 'SVR Tuition'
const subscribeOrigin = () => () => {}
const browserOrigin = () => window.location.origin
const serverOrigin = () => ''
type Student = Named

async function loadStudents() {
  const rows = await selectAll<{ id: string; full_name: string | null; email: string }>(
    (from, to) => db().from('profiles').select('id,full_name,email').eq('role', 'student').eq('is_active', true).order('full_name').order('id').range(from, to),
  )
  return rows.map(row => ({ id: row.id, name: row.full_name || row.email }))
}

function printNodes(title: string, nodes: HTMLElement) {
  const popup = window.open('', '_blank')
  if (!popup) return
  popup.opener = null
  popup.document.title = title
  const styles = popup.document.createElement('style')
  styles.textContent = 'body{font:16px system-ui;margin:20px;color:#172033}.docs{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:14px}.print-card{break-inside:avoid;border:2px solid #263569;border-radius:12px;padding:18px}.print-card svg{width:90px;height:90px}h2,p{margin:8px 0}'
  popup.document.head.appendChild(styles)
  const copy = popup.document.importNode(nodes, true)
  popup.document.body.appendChild(copy)
  popup.print()
}

function ShareLink({ href, title }: { href: string; title: string }) {
  const action = useAction()
  const ref = useRef<HTMLDivElement>(null)
  return <Panel title={title}>
    <div className="space-y-2" ref={ref}>
      <QRCodeSVG value={href} size={136} marginSize={2} title={`QR code for ${title}`} />
      <p className="break-all text-sm">{href}</p>
    </div>
    <div className={rowClass}>
      <Button variant="outline" asChild><a href={href} target="_blank" rel="noopener noreferrer">Open page</a></Button>
      <Button variant="outline" disabled={action.busy} onClick={() => void action.run(async () => {
        if (navigator.share) {
          try { await navigator.share({ title, url: href }) } catch (error) {
            if (error instanceof DOMException && error.name === 'AbortError') return
            throw error
          }
        } else {
          await navigator.clipboard.writeText(href)
        }
      })}>Share link</Button>
      <Button variant="outline" onClick={() => { if (ref.current) printNodes(title, ref.current) }}>Print QR code</Button>
    </div><Status message={action.message} error={action.failed} />
  </Panel>
}

type Consent = { student_id: string; show_on_toppers: boolean; show_photo: boolean }
type Family = { student_id: string; full_name: string; attendance_pct: number; phone: string | null; last_asked_at: string | null }
type Referral = { code: string; new_student_id: string; points: number; created_at: string }

export function Marketing() {
  const [student, setStudent] = useState('')
  const [recipient, setRecipient] = useState('')
  const [family, setFamily] = useState('')
  const [sendReview, setSendReview] = useState(false)
  const [openedAt] = useState(Date.now)
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const client = db()
    const [students, toppers, consents, settings, referrals] = await Promise.all([
      loadStudents(),
      read<Topper[]>(client.rpc('public_toppers', { p_days: 120 })),
      read<Consent[]>(client.from('marketing_consents').select('student_id,show_on_toppers,show_photo')),
      read<{ value: string | null } | null>(client.from('app_settings').select('value').eq('key', 'google_review_link').maybeSingle()),
      read<Referral[]>(client.from('referral_uses').select('code,new_student_id,points,created_at').order('created_at', { ascending: false }).limit(30)),
    ])
    return { students, toppers, consents, settings, referrals }
  }, []))
  const families = useResource(useCallback(() => sendReview ? read<Family[]>(db().rpc('happy_families', { p_min_pct: 90, p_days: 60 })) : Promise.resolve([]), [sendReview]))
  const rows = data.value
  const consent = rows?.consents.find(row => row.student_id === student)
  const link = rows?.settings?.value?.startsWith('https://') ? safeWebUrl(rows.settings.value) : null
  const selected = families.value?.find(row => row.student_id === family)
  const origin = useSyncExternalStore(subscribeOrigin, browserOrigin, serverOrigin)

  return <Workspace title="Marketing Kit">
    <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
    {origin && <div className={formClass}>
      <ShareLink href={origin + '/toppers'} title="Public toppers page" />
      <ShareLink href={origin + '/enquire'} title="Admission enquiry form" />
    </div>}
    {rows && <>
      <Panel title="Toppers and family consent">
        {rows.toppers.length === 0 && <Status message="No consented student rankings have been published yet." />}
        {rows.toppers.slice(0, 5).map(row => <p key={row.rank + row.display_name}>#{row.rank} · {row.display_name} · {row.avg_percent}%</p>)}
        <Picker label="Student" options={rows.students} value={student} onChange={setStudent} />
        {student && <form key={student + JSON.stringify(consent)} className="space-y-2" onSubmit={event => {
          event.preventDefault()
          const values = new FormData(event.currentTarget)
          const listed = values.has('listed')
          if ((listed || values.has('photo')) && !window.confirm('Confirm that the family consented to the selected public listing and photo settings.')) return
          void action.run(async () => {
            await read(db().from('marketing_consents').upsert({ student_id: student, show_on_toppers: listed, show_photo: listed && values.has('photo'), updated_at: new Date().toISOString() }, { onConflict: 'student_id' }))
            data.reload()
          }, 'Consent preferences saved.')
        }}>
          <label className={rowClass}><input type="checkbox" name="listed" defaultChecked={consent?.show_on_toppers} /> Family permits public listing</label>
          <label className={rowClass}><input type="checkbox" name="photo" defaultChecked={consent?.show_photo} /> Family permits public photo</label>
          <Button disabled={action.busy}>Save consent</Button>
        </form>}
      </Panel>
      <Panel title="Referrals">
        <form className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void action.run(async () => {
            await read(db().rpc('apply_referral', { code: String(values.get('code')).trim().toUpperCase(), new_student_id: recipient }))
            form.reset(); setRecipient(''); data.reload()
          }, 'Referral recorded.')
        }}>
          <Picker label="New student" options={rows.students} value={recipient} onChange={setRecipient} required />
          <Field label="Referral code"><input className={fieldClass} name="code" required minLength={6} maxLength={6} /></Field>
          <Button disabled={action.busy}>Apply referral</Button>
        </form>
        {rows.referrals.map(row => <p key={row.new_student_id}>{row.code} · {rows.students.find(student => student.id === row.new_student_id)?.name ?? 'Student'} · {row.points} points · {dateTime(row.created_at)}</p>)}
      </Panel>
      <Panel title="Google review requests">
        <form className={formClass} key={link ?? 'none'} onSubmit={event => {
          event.preventDefault()
          const raw = String(new FormData(event.currentTarget).get('link') ?? '').trim()
          void action.run(async () => {
            const url = raw && safeWebUrl(raw)
            if (raw && (!url || !url.startsWith('https://'))) throw new Error('Enter an HTTPS review link.')
            await read(raw ? db().from('app_settings').upsert({ key: 'google_review_link', value: url, updated_at: new Date().toISOString() }, { onConflict: 'key' })
              : db().from('app_settings').delete().eq('key','google_review_link'))
            data.reload()
          }, 'Review link saved.')
        }}>
          <Field label="Google review link"><input className={fieldClass} name="link" type="url" defaultValue={link ?? ''} maxLength={2000} /></Field>
          <Button className="self-end" disabled={action.busy}>Save review link</Button>
        </form>
        {link && <Button variant="outline" onClick={() => setSendReview(!sendReview)}>{sendReview ? 'Hide eligible families' : 'Find eligible families'}</Button>}
        {link && sendReview && <>
          <ResourceStatus resource={families} />
          <Picker label="Family" options={(families.value ?? []).filter(row => !row.last_asked_at || (openedAt - Date.parse(row.last_asked_at)) > 90*86400000)
            .map(row => ({ id: row.student_id, name: `${row.full_name} · ${row.attendance_pct}% attendance` }))} value={family} onChange={setFamily} />
          {selected && <Button disabled={action.busy} onClick={() => {
            if (!window.confirm(`Send the review link to the family of ${selected.full_name}?`)) return
            void action.run(async () => {
              await api('/api/notifications/send', { title: 'How are we doing?', message: `Share your experience of SVR Tuition on Google. ${link}`, type: 'announcement', recipients: `family:${selected.student_id}` })
              await read(db().from('review_requests').insert({ student_id: selected.student_id, channel: 'push' }))
              setFamily(''); families.reload()
            }, 'Review request sent.')
          }}>Send review request</Button>}
        </>}
      </Panel>
    </>}
  </Workspace>
}

type Certificate = { id: string; number: string; student_name: string; student_id: string; type: CertificateType; title: string; description: string | null; issued_on: string; revoked: boolean }
const certColumns = 'id,number,student_name,student_id,type,title,description,issued_on,revoked'
const certificateTypes: CertificateType[] = ['completion','achievement','topper','participation']

function DocumentPreview({ title, children }: { title: string; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null)
  return <Panel title={title}>
    <div ref={ref} className="docs grid gap-3 sm:grid-cols-2">{children}</div>
    <Button variant="outline" onClick={() => { if (ref.current) printNodes(title, ref.current) }}>Print or save as PDF</Button>
  </Panel>
}

function CertificateCard({ certificate, origin }: { certificate: Certificate; origin: string }) {
  const link = `/verify/${encodeURIComponent(certificate.number)}`
  return <article className="print-card space-y-2 rounded-xl border p-4" >
    <p>{school}</p><h2 className="font-semibold">{certificateTypeLabel(certificate.type)}</h2>
    <p>{certificate.student_name}</p><p>{certificate.title}</p>
    {certificate.description && <p>{certificate.description}</p>}
    <p>{certificate.issued_on} · {certificate.number}{certificate.revoked ? ' · Withdrawn' : ''}</p>
    {origin && <QRCodeSVG value={origin + link} size={96} marginSize={2} title="Certificate verification QR code" />}
    <Link href={link} className="underline">Verify certificate</Link>
  </article>
}

export function IdCards() {
  const [selected, setSelected] = useState<string[]>([])
  const [query, setQuery] = useState('')
  const [validity, setValidity] = useState('')
  const [showCards, setShowCards] = useState(false)
  const [certificates, setCertificates] = useState<Certificate[]>([])
  const [certSearch, setCertSearch] = useState('')
  const action = useAction()
  const students = useResource<Awaited<ReturnType<typeof loadStudents>>>(loadStudents)
  const history = useResource(useCallback(() => {
    const query = db().from('certificates').select(certColumns).order('created_at', { ascending: false }).limit(150)
    const plain = certSearch.trim().replace(/[%_,()"]/g,'')
    return read<Certificate[]>(plain ? query.or(`number.ilike.%${plain}%,student_name.ilike.%${plain}%,title.ilike.%${plain}%`) : query)
  }, [certSearch]))
  const picked: Student[] = students.value?.filter(student => selected.includes(student.id)) ?? []
  const filtered = students.value?.filter(student => student.name.toLowerCase().includes(query.toLowerCase())) ?? []
  const origin = useSyncExternalStore(subscribeOrigin, browserOrigin, serverOrigin)
  return <Workspace title="ID Cards & Certificates">
    <Panel title="Select students">
      <ResourceStatus resource={students} /><Status message={action.message} error={action.failed} />
      <Field label="Search by name"><input className={fieldClass} value={query} onChange={event => setQuery(event.target.value)} /></Field>
      <div className="max-h-64 space-y-2 overflow-auto rounded-xl border p-3">
        {filtered.map(student => <label className={rowClass} key={student.id}><input type="checkbox" checked={selected.includes(student.id)} onChange={event => {
          setSelected(event.target.checked ? [...selected, student.id] : selected.filter(id => id !== student.id)); setShowCards(false)
        }} />{student.name}</label>)}
        {!filtered.length && <Status message="No students match your search." />}
      </div>
      <Field label="ID card validity text"><input className={fieldClass} value={validity} maxLength={120} onChange={event => setValidity(event.target.value)} /></Field>
      <Button disabled={!picked.length} variant="outline" onClick={() => setShowCards(!showCards)}>{showCards ? 'Hide ID cards' : `Preview ID cards (${picked.length})`}</Button>
    </Panel>
    {showCards && !!picked.length && <DocumentPreview title="Student ID cards">{picked.map(student => <article className="print-card rounded-xl border p-4" key={student.id}>
      <p>{school} · Student ID</p><h2 className="font-semibold">{student.name}</h2>
      <p>ID {student.id.slice(0, 8).toUpperCase()}</p>{validity && <p>{validity}</p>}
    </article>)}</DocumentPreview>}
    <Panel title="Issue certificates">
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        if (!window.confirm(`Issue ${picked.length} publicly verifiable certificates for the selected students?`)) return
        const values = new FormData(event.currentTarget)
        void action.run(async () => {
          const rows = await read<Certificate[]>(db().from('certificates').insert(picked.map(student => ({
            student_id: student.id, student_name: student.name.slice(0,120), type: values.get('type'), title: values.get('title'),
            description: values.get('description') || null, issued_on: values.get('date'),
          }))).select(certColumns))
          setCertificates(rows); history.reload()
        }, 'Certificates issued.')
      }}>
        <Field label="Type"><select className={fieldClass} name="type">{certificateTypes.map(type => <option key={type} value={type}>{certificateTypeLabel(type)}</option>)}</select></Field>
        <Field label="Title"><input className={fieldClass} name="title" minLength={3} maxLength={120} required /></Field>
        <Field label="Description"><textarea className={fieldClass} name="description" maxLength={300} /></Field>
        <Field label="Issue date"><input className={fieldClass} name="date" type="date" required defaultValue={today()} /></Field>
        <Button disabled={action.busy || !picked.length}>Issue certificates ({picked.length})</Button>
      </form>
    </Panel>
    {!!certificates.length && <DocumentPreview title="Printable certificates">{certificates.map(item => <CertificateCard key={item.id} certificate={item} origin={origin} />)}</DocumentPreview>}
    <Panel title="Certificate register">
      <Field label="Search number, student, or title"><input className={fieldClass} value={certSearch} onChange={event => setCertSearch(event.target.value)} /></Field>
      <ResourceStatus resource={history} />
      {history.value?.length === 0 && <Status message="No certificates match." />}
      {history.value?.map(item => <div className="space-y-2 border-b pb-2" key={item.id}>
        <p>{item.number} · {item.student_name} · {item.title} · {item.revoked ? 'Withdrawn' : 'Valid'}</p>
        <div className={rowClass}>
          <Button size="sm" variant="outline" onClick={() => setCertificates([item])}>Preview</Button>
          <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
            if (!window.confirm(`${item.revoked ? 'Restore' : 'Withdraw'} certificate ${item.number}?`)) return
            void action.run(async () => {
              const result = await read<Certificate>(db().from('certificates').update({ revoked: !item.revoked }).eq('id', item.id).select(certColumns).single())
              setCertificates(current => current.map(row => row.id === result.id ? result : row)); history.reload()
            }, 'Certificate updated.')
          }}>{item.revoked ? 'Restore' : 'Withdraw'}</Button>
        </div>
      </div>)}
    </Panel>
  </Workspace>
}
