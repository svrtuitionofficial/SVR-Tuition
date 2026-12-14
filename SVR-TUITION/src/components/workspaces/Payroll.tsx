'use client'

import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { selectAll } from '@/lib/select-all'
import { calculatePayroll, type PayItem, type PayrollBatch, type PayRule, type Register, type Timing } from '@/lib/payroll-calculation'
import { api, batches, Field, fieldClass, formClass, money, Panel, Picker, read, ResourceStatus, rowClass, Status, today, useAction, useResource, userId, Workspace } from './shared'

const db = createClient
const periodOf = (month: number, year: number) => `${year}-${String(month).padStart(2, '0')}`
const types = { per_class: 'Per class', per_hour: 'Per hour', fixed_monthly: 'Fixed monthly', per_student: 'Per student' }
const methods = ['upi','bank','cash','card','other']
type Run = { id: string; month: number; year: number; status: 'draft' | 'approved' | 'paid'; notes: string | null }
type Adjustment = { kind: 'bonus' | 'deduction' | 'advance'; amount: number; reason: string }
type Line = { id: string; tutor_id: string; run_id: string; classes: number; minutes: number; net_amount: number; base_amount: number; status: string; paid_on: string | null; payment_method: string | null; reference_no: string | null; breakdown: PayItem[]; adjustments: Adjustment[] }
const runColumns = 'id,month,year,status,notes'
const lineColumns = 'id,tutor_id,run_id,classes,minutes,net_amount,base_amount,status,paid_on,payment_method,reference_no,breakdown,adjustments'

export function Payroll() {
  const [period, setPeriod] = useState(today().slice(0, 7))
  const [warnings, setWarnings] = useState<string[]>([])
  const action = useAction()
  const [year, month] = period.split('-').map(Number)
  const data = useResource(useCallback(async () => {
    const client = db()
    const [run, tutors] = await Promise.all([
      read<Run | null>(client.from('payroll_runs').select(runColumns).eq('year', year).eq('month', month).maybeSingle()),
      selectAll<{ id: string; full_name: string | null; email: string }>((from, to) => client.from('profiles').select('id,full_name,email').eq('role','tutor').order('id').range(from,to)),
    ])
    const lines = run ? await selectAll<Line>((from, to) => client.from('payroll_lines').select(lineColumns).eq('run_id',run.id).order('id').range(from,to)) : []
    return { run, tutors, lines }
  }, [month, year]))
  const run = data.value?.run

  function calculate() {
    void action.run(async () => {
      const client = db()
      const start = period + '-01'
      const end = new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10)
      const [rules, registers, allBatches, assignments, enrollments, tutors, timings] = await Promise.all([
        selectAll<PayRule>((from, to) => client.from('tutor_pay_rules').select('*').lte('effective_from', end).order('id').range(from,to)),
        selectAll<Register>((from, to) => client.rpc('payroll_class_days', { p_from: start, p_to: end }).order('tutor_id').order('batch_id').order('date').range(from,to), 50000),
        selectAll<PayrollBatch>((from, to) => client.from('batches').select('id,name,schedule').order('id').range(from,to)),
        selectAll<{ tutor_id: string; batch_id: string }>((from, to) => client.from('batch_tutors').select('tutor_id,batch_id').order('id').range(from,to)),
        selectAll<{ batch_id: string }>((from, to) => client.from('enrollments').select('batch_id').eq('is_active',true).order('id').range(from,to)),
        selectAll<{ id: string }>((from, to) => client.from('profiles').select('id').eq('role','tutor').eq('is_active',true).order('id').range(from,to)),
        selectAll<Timing>((from, to) => client.from('tuition_timings').select('batch_id,date,morning_start_time,morning_end_time,morning_active,evening_start_time,evening_end_time,evening_active,is_holiday')
          .gte('date',start).lte('date',end).not('batch_id','is',null).order('id').range(from,to)),
      ])
      const computed = calculatePayroll({ rules, registers, batches: allBatches, assignments, enrollments, tutors, timings, monthEnd: end })
      let current = run
      if (!current) {
        await read(client.from('payroll_runs').upsert({ year, month }, { onConflict: 'year,month', ignoreDuplicates: true }))
        current = await read<Run>(client.from('payroll_runs').select(runColumns).eq('year',year).eq('month',month).single())
      }
      if (current.status !== 'draft') throw new Error('Reopen this payroll before recalculating.')
      const runId = current.id
      const lines = computed.lines.map(line => ({ ...line, run_id: runId }))
      if (lines.length) await read(client.from('payroll_lines').upsert(lines, { onConflict: 'run_id,tutor_id', defaultToNull: false }))
      const existing = await selectAll<Line>((from, to) => client.from('payroll_lines').select(lineColumns).eq('run_id',runId).order('id').range(from,to))
      const expected = new Set(lines.map(line => line.tutor_id))
      const obsolete = existing.filter(line => !expected.has(line.tutor_id) && !line.adjustments.length)
      if (obsolete.length) await read(client.from('payroll_lines').delete().eq('run_id',runId).in('id', obsolete.map(line => line.id)))
      const retained = existing.filter(line => !expected.has(line.tutor_id) && line.adjustments.length)
      if (retained.length) await read(client.from('payroll_lines').update({ base_amount: 0, classes: 0, minutes: 0, students: 0, breakdown: [], batch_share: {} }).in('id', retained.map(line => line.id)))
      await read(client.from('payroll_runs').update({ notes: computed.warnings.join('\n').slice(0, 1000) || null }).eq('id',runId).eq('status','draft').select('id').single())
      setWarnings(computed.warnings)
      data.reload()
    }, 'Draft payroll calculated.')
  }

  function changeStatus(status: 'draft' | 'approved') {
    if (!run || !window.confirm(status === 'approved' ? 'Approve this payroll and make payslips available to tutors?' : 'Reopen this payroll as a draft?')) return
    void action.run(async () => {
      await read(db().from('payroll_runs').update({ status }).eq('id', run.id).eq('status', run.status).select('id').single()); data.reload()
    }, 'Payroll updated.')
  }

  return <Workspace title="Tutor Payroll">
    <Panel>
      <Field label="Payroll month"><input className={fieldClass} type="month" min="2020-01" max="2100-12" value={period} disabled={action.busy} onChange={event => {
        if (event.target.value) { setPeriod(event.target.value); setWarnings([]) }
      }} /></Field>
      <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
      <p>{run?.status ?? 'No payroll for this month'} · {money((data.value?.lines.reduce((sum, line) => sum + line.net_amount, 0) ?? 0) / 100)}</p>
      <div className={rowClass}>
        {(!run || run.status === 'draft') && <Button disabled={action.busy || !data.value} onClick={calculate}>{run ? 'Recalculate draft' : 'Calculate draft'}</Button>}
        {run?.status === 'draft' && !!data.value?.lines.length && <Button variant="outline" disabled={action.busy} onClick={() => changeStatus('approved')}>Approve payroll</Button>}
        {run?.status === 'draft' && <Button variant="outline" disabled={action.busy} onClick={() => {
          if (window.confirm('Delete this draft payroll? Tutor adjustments on this draft will also be deleted.')) void action.run(async () => {
            await read(db().from('payroll_runs').delete().eq('id',run.id).eq('status','draft').select('id').single()); setWarnings([]); data.reload()
          }, 'Draft deleted.')
        }}>Delete draft</Button>}
        {run?.status === 'approved' && <Button variant="outline" disabled={action.busy} onClick={() => changeStatus('draft')}>Reopen</Button>}
        {run && run.status !== 'draft' && <Button variant="outline" disabled={action.busy} onClick={() => {
          if (window.confirm('Notify tutors that their payslips are ready?')) void action.run(async () => { await api('/api/admin/payroll/notify', { runId: run.id }) }, 'Payslip notifications sent.')
        }}>Notify tutors</Button>}
      </div>
      {(warnings.length > 0 || run?.notes) && <p className="whitespace-pre-wrap text-sm text-muted-foreground">{warnings.length ? warnings.join('\n') : run?.notes}</p>}
    </Panel>
    {data.value?.lines.map(line => {
      const person = data.value?.tutors.find(tutor => tutor.id === line.tutor_id)
      return <PayrollLine key={line.id} line={line} name={person?.full_name || person?.email || 'Tutor'} period={period} run={run!} reload={data.reload} admin />
    })}
    <PayRules />
  </Workspace>
}

function PayrollLine({ line, name, period, run, reload, admin }: { line: Line; name: string; period: string; run: Run; reload: () => void; admin?: boolean }) {
  const action = useAction()
  const saveAdjustments = async (adjustments: Adjustment[]) => {
    await read(db().from('payroll_lines').update({ adjustments }).eq('id', line.id).select('id').single())
    reload()
  }
  return <Panel title={admin ? name : period}>
    <p>{line.classes} classes · {(line.minutes / 60).toFixed(1)} hours · {line.status}</p>
    <p className="font-semibold">Net pay {money(line.net_amount / 100)}</p>
    {!!line.paid_on && <p>Paid {line.paid_on} · {line.payment_method}{line.reference_no ? ` · ${line.reference_no}` : ''}</p>}
    {!!line.breakdown.length && <details><summary>Pay breakdown</summary>{line.breakdown.map((item, index) => <p className="border-b py-2" key={index}>
      {item.batch_name} · {types[item.type]} · {item.qty}{item.estimated ? ' estimated' : ''} · {money(item.amount / 100)}
    </p>)}</details>}
    {line.adjustments.map((item, index) => <div className={rowClass} key={index}>
      <p>{item.kind} · {money(item.amount / 100)} · {item.reason}</p>
      {admin && run.status === 'draft' && <Button variant="outline" size="sm" disabled={action.busy} onClick={() =>
        void action.run(() => saveAdjustments(line.adjustments.filter((_, position) => position !== index)), 'Adjustment removed.')
      }>Remove adjustment</Button>}
    </div>)}
    <Status message={action.message} error={action.failed} />
    {admin && run.status === 'draft' && <form className={formClass} onSubmit={event => {
      event.preventDefault()
      const form = event.currentTarget
      const values = new FormData(form)
      void action.run(async () => {
        const kind = values.get('kind') as Adjustment['kind']
        await saveAdjustments([...line.adjustments, { kind, amount: Math.round(Number(values.get('amount')) * 100), reason: String(values.get('reason')).trim() }])
        form.reset()
      }, 'Adjustment added.')
    }}>
      <Field label="Adjustment"><select name="kind" className={fieldClass}><option value="bonus">Bonus</option><option value="deduction">Deduction</option><option value="advance">Advance</option></select></Field>
      <Field label="Amount (₹)"><input className={fieldClass} name="amount" type="number" min={0.01} step="0.01" required /></Field>
      <Field label="Reason"><input className={fieldClass} name="reason" required maxLength={200} /></Field>
      <Button className="self-end" disabled={action.busy}>Add adjustment</Button>
    </form>}
    {admin && run.status === 'approved' && line.status !== 'paid' && <form className={formClass} onSubmit={event => {
      event.preventDefault()
      if (!window.confirm('Record this tutor payment in the expense ledger?')) return
      const values = new FormData(event.currentTarget)
      void action.run(async () => {
        const result = await read<{ approval_required?: boolean; request_id?: string }>(db().rpc('payroll_mark_paid', {
          p_line_id: line.id, p_paid_on: values.get('date'), p_method: values.get('method'), p_reference: values.get('reference') || null,
        }))
        if (result.approval_required || result.request_id) window.alert('Payment sent to the owner for approval.')
        reload()
      }, 'Payment request processed.')
    }}>
      <Field label="Paid on"><input className={fieldClass} type="date" name="date" defaultValue={today()} max={today()} required /></Field>
      <Field label="Method"><select className={fieldClass} name="method">{methods.map(method => <option key={method}>{method}</option>)}</select></Field>
      <Field label="Reference"><input className={fieldClass} name="reference" maxLength={80} /></Field>
      <Button className="self-end" disabled={action.busy}>Record payment</Button>
    </form>}
    {!admin && <Button variant="outline" onClick={() => printPayslip(line, name, period)}>Print or save payslip as PDF</Button>}
  </Panel>
}

function PayRules() {
  const [tutor, setTutor] = useState('')
  const [batch, setBatch] = useState('')
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const [people, available, rules] = await Promise.all([
      selectAll<{ id: string; full_name: string | null; email: string }>((from, to) => db().from('profiles').select('id,full_name,email').eq('role','tutor').eq('is_active',true).order('id').range(from,to)),
      batches('admin'),
      selectAll<PayRule>((from, to) => db().from('tutor_pay_rules').select('*').order('effective_from', { ascending: false }).order('id').range(from,to)),
    ])
    return { people: people.map(person => ({ id: person.id, name: person.full_name || person.email })), available, rules }
  }, []))
  return <Panel title="Tutor pay rates">
    <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
    {data.value && <>
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        const form = event.currentTarget
        const values = new FormData(form)
        void action.run(async () => {
          await read(db().from('tutor_pay_rules').insert({ tutor_id: tutor, batch_id: batch || null, type: values.get('type'), rate: Math.round(Number(values.get('rate')) * 100), effective_from: values.get('date'), notes: values.get('notes') || null }))
          form.reset(); data.reload()
        }, 'Tutor rate saved.')
      }}>
        <Picker label="Tutor" options={data.value.people} value={tutor} onChange={setTutor} required />
        <Picker label="Batch" options={data.value.available} value={batch} onChange={setBatch} placeholder="Default rate for this tutor" />
        <Field label="Rate type"><select name="type" className={fieldClass}>{Object.entries(types).map(([type, name]) => <option key={type} value={type}>{name}</option>)}</select></Field>
        <Field label="Rate (₹)"><input className={fieldClass} name="rate" type="number" min={0} max={1000000} step="0.01" required /></Field>
        <Field label="Effective from"><input className={fieldClass} name="date" type="date" defaultValue={today()} required /></Field>
        <Field label="Notes"><input className={fieldClass} name="notes" maxLength={300} /></Field>
        <Button disabled={action.busy}>Add pay rate</Button>
      </form>
      {data.value.rules.filter(rule => !tutor || rule.tutor_id === tutor).map(rule => <div className={rowClass} key={rule.id}>
        <span>{data.value?.people.find(person => person.id === rule.tutor_id)?.name ?? 'Tutor'} · {types[rule.type]} · {money(rule.rate / 100)} · {rule.effective_from}</span>
        <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
          if (window.confirm('Delete this tutor pay rate?')) void action.run(async () => {
            await read(db().from('tutor_pay_rules').delete().eq('id',rule.id).select('id').single()); data.reload()
          }, 'Pay rate deleted.')
        }}>Delete rate</Button>
      </div>)}
    </>}
  </Panel>
}

export function Payslips() {
  const data = useResource(useCallback(async () => {
    const uid = await userId()
    const client = db()
    const [lines, profile] = await Promise.all([
      read<Line[]>(client.from('payroll_lines').select(lineColumns).eq('tutor_id', uid).order('created_at', { ascending: false }).limit(36)),
      read<{ full_name: string | null; email: string }>(client.from('profiles').select('full_name,email').eq('id',uid).single()),
    ])
    const ids = [...new Set(lines.map(line => line.run_id))]
    const runs = ids.length ? await read<Run[]>(client.from('payroll_runs').select(runColumns).in('id', ids).in('status', ['approved','paid']).order('year', { ascending: false }).order('month', { ascending: false })) : []
    return { lines, runs, name: profile.full_name || profile.email }
  }, []))
  return <Workspace title="My Payslips">
    <ResourceStatus resource={data} />
    {data.value?.runs.length === 0 && <Status message="Approved payslips will appear here." />}
    {data.value?.runs.map(run => {
      const line = data.value?.lines.find(item => item.run_id === run.id)
      return line && <PayrollLine key={line.id} line={line} period={periodOf(run.month,run.year)} name={data.value!.name} run={run} reload={data.reload} />
    })}
  </Workspace>
}

function printPayslip(line: Line, name: string, period: string) {
  const popup = window.open('', '_blank')
  if (!popup) return
  popup.opener = null
  popup.document.title = `SVR Tuition payslip ${period}`
  const entries = [
    name, period, `Classes: ${line.classes} · Hours: ${(line.minutes / 60).toFixed(1)}`,
    ...line.breakdown.map(item => `${item.batch_name} · ${types[item.type]} · ${money(item.amount / 100)}`),
    ...line.adjustments.map(item => `${item.kind} · ${money(item.amount / 100)} · ${item.reason}`),
    `Base pay: ${money(line.base_amount / 100)}`, `Net pay: ${money(line.net_amount / 100)}`,
    line.paid_on ? `Paid on ${line.paid_on} by ${line.payment_method ?? 'recorded method'}` : 'Payment pending',
  ]
  const heading = popup.document.createElement('h1')
  heading.textContent = 'SVR Tuition payslip'
  popup.document.body.appendChild(heading)
  for (const entry of entries) {
    const element = popup.document.createElement('p')
    element.textContent = entry
    popup.document.body.appendChild(element)
  }
  popup.print()
}
