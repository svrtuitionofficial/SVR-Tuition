'use client'

import Link from 'next/link'
import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { AdminMfaSettings } from '@/components/admin/AdminMfa'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import { api, dateTime, Field, fieldClass, formClass, money, Panel, Picker, read, ResourceStatus, rowClass, Status, useAction, useResource, userId, Workspace } from './shared'

const db = createClient
const str = (form: FormData, name: string) => String(form.get(name) ?? '').trim()
const title = (value: string) => value.replaceAll('_', ' ')

type Approval = { id: string; type: string; summary: string; reason: string | null; status: string; amount: number | null; created_at: string; note: string | null }
type Rules = Record<string, { required: boolean; threshold: number }>

export function Approvals() {
  const [filter, setFilter] = useState('pending')
  const action = useAction()
  const requests = useResource(useCallback(() => read<Approval[]>(
    db().from('approval_requests').select('id,type,summary,reason,status,amount,created_at,note').eq('status', filter).order('created_at', { ascending: false }).limit(150),
  ), [filter]))
  const settings = useResource(useCallback(() => read<{ approval_rules: Rules }>(
    db().from('owner_settings').select('approval_rules').eq('id', 1).single(),
  ), []))
  return <Workspace title="Approvals">
    <Status message={action.message} error={action.failed} />
    <Panel title="Requests">
      <Picker label="Status" options={['pending','approved','rejected','failed','cancelled'].map(status => ({ id: status, name: status }))} value={filter} onChange={value => { if (value) setFilter(value) }} />
      <ResourceStatus resource={requests} />
      {requests.value?.length === 0 && <Status message="No requests with this status." />}
      {requests.value?.map(request => <article key={request.id} className="space-y-2 border-b pb-3">
        <h3 className="font-semibold">{request.summary}</h3>
        <p className="text-sm text-muted-foreground">{title(request.type)} · {dateTime(request.created_at)}{request.amount !== null && ` · ${money(request.amount / 100)}`}</p>
        {request.reason && <p>{request.reason}</p>}{request.note && <p>{request.note}</p>}
        {request.status === 'pending' && <form className={rowClass} onSubmit={event => {
          event.preventDefault()
          const decision = (event.nativeEvent as SubmitEvent).submitter?.getAttribute('value')
          if (decision !== 'approve' && decision !== 'reject') return
          if (!window.confirm(`${decision === 'approve' ? 'Approve' : 'Reject'} this request?`)) return
          const note = str(new FormData(event.currentTarget), 'note')
          void action.run(async () => {
            await api(`/api/admin/approvals/${request.id}/decide`, { decision, note }); requests.reload()
          }, 'Decision saved.')
        }}>
          <Field label="Decision note"><input className={fieldClass} name="note" maxLength={1000} /></Field>
          <Button value="approve" disabled={action.busy}>Approve</Button><Button value="reject" variant="outline" disabled={action.busy}>Reject</Button>
        </form>}
      </article>)}
    </Panel>
    <Panel title="Approval rules">
      <ResourceStatus resource={settings} />
      {settings.value && <form className="space-y-3" onSubmit={event => {
        event.preventDefault()
        const values = new FormData(event.currentTarget)
        const rules = Object.fromEntries(Object.keys(settings.value!.approval_rules).map(key => [key, {
          required: values.has(`required-${key}`), threshold: Math.round(Number(values.get(`threshold-${key}`)) * 100),
        }]))
        void action.run(async () => {
          await read(db().from('owner_settings').update({ approval_rules: rules }).eq('id', 1).select('id').single()); settings.reload()
        }, 'Approval rules saved.')
      }}>
        {Object.entries(settings.value.approval_rules).map(([key, rule]) => <div key={key} className={formClass}>
          <label className={`${rowClass} capitalize`}><input type="checkbox" name={`required-${key}`} defaultChecked={rule.required} /> Require approval for {title(key)}</label>
          <Field label={`Threshold for ${title(key)} (₹)`}><input className={fieldClass} type="number" step="0.01" min={0} name={`threshold-${key}`} defaultValue={rule.threshold / 100} required /></Field>
        </div>)}
        <Button disabled={action.busy}>Save approval rules</Button>
      </form>}
    </Panel>
  </Workspace>
}

type Audit = { id: number; actor: string | null; action: string; table_name: string; row_id: string | null; diff: Record<string, { old?: unknown; new?: unknown }>; created_at: string }
type AuditFilters = { table: string; actor: string; from: string; to: string; query: string }

export function AuditLog() {
  const [filters, setFilters] = useState<AuditFilters>({ table: '', actor: '', from: '', to: '', query: '' })
  const [page, setPage] = useState<number[]>([])
  const staff = useResource(useCallback(() => read<{ id: string; full_name: string | null; email: string }[]>(
    db().from('profiles').select('id,full_name,email').in('role', ['admin', 'tutor']).order('full_name').limit(500),
  ), []))
  const before = page.at(-1) ?? null
  const data = useResource(useCallback(() => read<Audit[]>(db().rpc('audit_search', {
    p_table: filters.table || null, p_actor: filters.actor || null, p_from: filters.from || null, p_to: filters.to || null,
    p_q: filters.query || null, p_before: before, p_limit: 50,
  })), [filters, before]))
  return <Workspace title="Audit Log">
    <Panel>
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        const values = new FormData(event.currentTarget)
        setFilters({ table: str(values, 'table'), actor: str(values, 'actor'), from: str(values, 'from'), to: str(values, 'to'), query: str(values, 'query') })
        setPage([])
      }}>
        <Field label="Table name"><input name="table" className={fieldClass} /></Field>
        <Field label="Changed by"><select name="actor" className={fieldClass}><option value="">All accounts</option>
          {staff.value?.map(person => <option key={person.id} value={person.id}>{person.full_name || person.email}</option>)}
        </select></Field>
        <Field label="From"><input name="from" className={fieldClass} type="date" /></Field>
        <Field label="Through"><input name="to" className={fieldClass} type="date" /></Field>
        <Field label="Search row ID or changes"><input name="query" className={fieldClass} maxLength={100} /></Field>
        <Button>Apply filters</Button>
      </form>
    </Panel>
    <Panel title="Recorded changes">
      <ResourceStatus resource={data} />
      {data.value?.length === 0 && <Status message="No recorded changes match these filters." />}
      {data.value?.map(item => <details className="border-b pb-3" key={item.id}>
        <summary className="cursor-pointer font-medium">{item.action} · {item.table_name} · {dateTime(item.created_at)}</summary>
        <p className="my-2 break-all text-sm">Row {item.row_id || '—'} · {staff.value?.find(person => person.id === item.actor)?.full_name || item.actor || 'Server job'}</p>
        {Object.entries(item.diff).map(([field, change]) => <div key={field} className="break-words border-t py-1 text-sm">
          <strong>{field}</strong><p>Before: {JSON.stringify(change.old) ?? '—'}</p><p>After: {JSON.stringify(change.new) ?? '—'}</p>
        </div>)}
      </details>)}
      <div className={rowClass}>
        <Button variant="outline" disabled={!page.length} onClick={() => setPage(page.slice(0, -1))}>Newer changes</Button>
        <Button variant="outline" disabled={data.value?.length !== 50} onClick={() => {
          const id = data.value?.at(-1)?.id
          if (id != null) setPage([...page, id])
        }}>Older changes</Button>
      </div>
    </Panel>
  </Workspace>
}

type Backup = { id: string; trigger: string; status: string; started_at: string; size_bytes: number | null; drive_file_url: string | null; error: string | null }

export function SecurityBackups() {
  const action = useAction()
  const runs = useResource(useCallback(() => read<Backup[]>(
    db().from('backup_runs').select('id,trigger,status,started_at,size_bytes,drive_file_url,error').order('started_at', { ascending: false }).limit(40),
  ), []))
  return <Workspace title="Security & Backups">
    <AdminMfaSettings />
    <Panel title="Database backups">
      <div className={rowClass}>
        <Button disabled={action.busy} onClick={() => {
          if (window.confirm('Create a backup on the configured private Google Drive?')) void action.run(async () => {
            await api('/api/admin/backup', {}); runs.reload()
          }, 'Backup uploaded.')
        }}>Back up to Drive</Button>
        <Button asChild variant="outline"><a href="/api/admin/backup?download=1" target="_blank" rel="noopener noreferrer">Download backup ZIP</a></Button>
      </div>
      <Status message={action.message} error={action.failed} /><ResourceStatus resource={runs} />
      {runs.value?.length === 0 && <Status message="No backup runs recorded." />}
      {runs.value?.map(item => <div className="space-y-1 border-b pb-2" key={item.id}>
        <p>{dateTime(item.started_at)} · {item.trigger} · {item.status}{item.size_bytes ? ` · ${Math.round(item.size_bytes / 1024)} KB` : ''}</p>
        {item.error && <p className="text-sm text-destructive">{item.error}</p>}
        {item.drive_file_url?.startsWith('https://drive.google.com/') && <a className="text-sm underline" href={item.drive_file_url} target="_blank" rel="noopener noreferrer">Open backup in Drive</a>}
      </div>)}
    </Panel>
  </Workspace>
}

type AppError = { id: string; message: string; kind: string; route: string | null; stack: string | null; occurrences: number; last_seen: string; platform: string | null; status: string }

export function SystemHealth() {
  const [filter, setFilter] = useState('open')
  const action = useAction()
  const data = useResource(useCallback(() => read<AppError[]>(db().from('app_error_reports')
    .select('id,message,kind,route,stack,occurrences,last_seen,platform,status').eq('status', filter).order('last_seen', { ascending: false }).limit(100)), [filter]))
  return <Workspace title="System Health">
    <Panel title="Data maintenance">
      <div className={rowClass}>
        <Button variant="outline" disabled={action.busy} onClick={() => {
          if (window.confirm('Scan authentication accounts and add any missing profiles?')) void action.run(async () => {
            const result = await api<{ scanned: number; created: number }>('/api/admin/repair', {})
            window.alert(`Scanned ${result.scanned} accounts and created ${result.created} profiles.`)
          })
        }}>Repair missing profiles</Button>
        <Button asChild variant="outline"><Link href="/admin/linking">Review student and parent links</Link></Button>
      </div>
    </Panel>
    <Panel title="App error reports">
      <Picker label="Report status" value={filter} options={['open','resolved','ignored'].map(value => ({ id: value, name: value }))} onChange={value => { if (value) setFilter(value) }} />
      <Status message={action.message} error={action.failed} /><ResourceStatus resource={data} />
      {data.value?.length === 0 && <Status message="No reports with this status." />}
      {data.value?.map(item => <div className="space-y-2 border-b pb-3" key={item.id}>
        <p className="break-words font-medium">{item.message}</p>
        <p className="text-sm text-muted-foreground">{item.kind} · {item.platform || 'Unknown platform'} · {item.route || 'Unknown route'} · {item.occurrences} occurrences · {dateTime(item.last_seen)}</p>
        {item.stack && <details><summary>Stack trace</summary><pre className="max-h-60 overflow-auto whitespace-pre-wrap text-xs">{item.stack}</pre></details>}
        {item.status === 'open' && <div className={rowClass}>{(['resolved','ignored'] as const).map(status => <Button key={status} size="sm" variant="outline" disabled={action.busy} onClick={() => void action.run(async () => {
          await read(db().from('app_error_reports').update({ status, resolved_by: await userId(), resolved_at: new Date().toISOString() }).eq('id', item.id).eq('status', 'open').select('id').single())
          data.reload()
        }, 'Report updated.')}>{status === 'resolved' ? 'Resolve' : 'Ignore'}</Button>)}</div>}
      </div>)}
    </Panel>
  </Workspace>
}

type GrowthStats = {
  period: { from: string; to: string }
  series: { month: string; active: number; prev_active: number; churned: number; new_students: number; revenue: number; payers: number }[]
  seat_fill: { batch_id: string; name: string; active: number; capacity: number | null }[]
  cohorts: { cohort: string; size: number; active: number[] }[]
  ltv: { paying_students: number; total: number; by_batch: { batch_id: string; name: string; students: number; total: number }[] }
  profit: { batch_id: string; name: string; fees: number; payroll: number; expenses: number }[]
  funnel: Record<string, number> | null
  plan_monthly: number | null
  forecast_inputs: { active_students: number; expected_monthly: number; students_with_fee: number }
}

export function Growth() {
  const [range, setRange] = useState({ from: '', to: '' })
  const [drill, setDrill] = useState<{ kind: 'active' | 'churned' | 'payers' | 'cohort' | 'ltv' | 'batch'; key: string; title: string } | null>(null)
  const resource = useResource(useCallback(() => read<GrowthStats>(db().rpc('admin_growth', { p_months: 12, p_from: range.from || null, p_to: range.to || null })), [range]))
  const stats = resource.value
  const from = stats?.period?.from
  const to = stats?.period?.to
  const drilldowns = useResource(useCallback(() => drill ? read<{ id: string; name: string; detail: string; value: number }[]>(
    db().rpc('admin_growth_list', { p_kind:drill.kind, p_key:drill.key, p_from:from ?? null, p_to:to ?? null }),
  ) : Promise.resolve([]), [drill, from, to]))
  return <Workspace title="Growth Analytics">
    <Panel>
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        const form = new FormData(event.currentTarget)
        setRange({ from: str(form, 'from'), to: str(form, 'to') })
        setDrill(null)
      }}>
        <Field label="From"><input className={fieldClass} type="date" name="from" /></Field>
        <Field label="Through"><input className={fieldClass} type="date" name="to" max={getTodayIST()} /></Field>
        <Button>Apply dates</Button>
      </form>
    </Panel>
    <ResourceStatus resource={resource} />
    {drill && <Panel title={drill.title}>
      <Button size="sm" variant="outline" onClick={() => setDrill(null)}>Close student list</Button>
      <ResourceStatus resource={drilldowns} />
      {drilldowns.value?.length === 0 && <Status message="No students match this selection." />}
      <div className="max-h-96 overflow-y-auto">
        <DataTable labels={['Student','Value','Details']} rows={(drilldowns.value ?? []).map(row => [
          row.name, ['payers','ltv','batch'].includes(drill.kind) ? money(row.value / 100) : row.value, row.detail,
        ])} />
      </div>
    </Panel>}
    {stats && <>
      <Panel title="Enrolment and fees">
        <p>{stats.forecast_inputs.active_students} active students · {money((stats.plan_monthly ?? stats.forecast_inputs.expected_monthly) / 100)} expected monthly fees</p>
        <DataTable labels={['Month','Active','New','Churned','Payers','Revenue']} rows={(stats.series ?? []).map(month => [
          month.month, <DrillButton key="active" onClick={() => setDrill({ kind:'active', key:month.month, title:`Active students · ${month.month}` })} value={month.active} />,
          month.new_students, <DrillButton key="churned" onClick={() => setDrill({ kind:'churned', key:month.month, title:`Students who stopped attending · ${month.month}` })} value={month.churned} />,
          <DrillButton key="payers" onClick={() => setDrill({ kind:'payers', key:month.month, title:`Fee payments · ${month.month}` })} value={month.payers} />, money(month.revenue / 100),
        ])} />
      </Panel>
      <Panel title="Seat fill"><DataTable labels={['Batch','Active students','Capacity']} rows={stats.seat_fill.map(batch => [
        batch.name, <DrillButton key="batch" onClick={() => setDrill({ kind:'batch', key:batch.batch_id, title:batch.name })} value={batch.active} />, batch.capacity ?? '—',
      ])} /></Panel>
      <Panel title="Student retention by joining month">
        <div className="overflow-x-auto"><DataTable labels={['Cohort','Joined','Monthly retention']} rows={stats.cohorts.map(cohort => [
          cohort.cohort, <DrillButton key="cohort" onClick={() => setDrill({ kind:'cohort', key:cohort.cohort, title:`Joined in ${cohort.cohort}` })} value={cohort.size} />,
          cohort.active.map(active => `${Math.round(active * 100 / Math.max(cohort.size, 1))}%`).join(' · '),
        ])} /></div>
      </Panel>
      <Panel title="Lifetime payments"><p>{money(stats.ltv.total / 100)} from {stats.ltv.paying_students} students</p>
        <DataTable labels={['Batch','Students','Lifetime payments']} rows={stats.ltv.by_batch.map(row => [
          row.name, row.students, <DrillButton key="ltv" onClick={() => setDrill({ kind:'ltv', key:row.batch_id, title:`Lifetime payments · ${row.name}` })} value={money(row.total / 100)} />,
        ])} />
      </Panel>
      <Panel title="Batch profit">
        <DataTable labels={['Batch','Fees','Payroll','Expenses','Profit']} rows={stats.profit.map(row => [
          row.name, money(row.fees / 100), money(row.payroll / 100), money(row.expenses / 100), money((row.fees - row.payroll - row.expenses) / 100),
        ])} />
      </Panel>
      {stats.funnel && <Panel title="Admissions funnel"><dl className={formClass}>{Object.entries(stats.funnel).filter(([, value]) => typeof value === 'number').map(([field, amount]) =>
        <div key={field}><dt className="capitalize">{title(field)}</dt><dd className="font-semibold">{amount}</dd></div>,
      )}</dl></Panel>}
    </>}
  </Workspace>
}

function DrillButton({ onClick, value }: { onClick: () => void; value: string | number }) {
  return <Button size="sm" variant="link" onClick={onClick}>{value}</Button>
}

function DataTable({ labels, rows }: { labels: string[]; rows: React.ReactNode[][] }) {
  return <div className="overflow-x-auto"><table className="w-full text-left text-sm">
    <thead><tr>{labels.map(label => <th className="p-2" key={label} scope="col">{label}</th>)}</tr></thead>
    <tbody>{rows.map((row, i) => <tr className="border-t" key={i}>{row.map((cell, j) => <td className="p-2" key={j}>{cell}</td>)}</tr>)}</tbody>
  </table></div>
}
