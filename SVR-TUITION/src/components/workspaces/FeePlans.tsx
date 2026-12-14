'use client'

import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { selectAll } from '@/lib/select-all'
import { batches, Field, fieldClass, formClass, money, Panel, Picker, read, ResourceStatus, rowClass, Status, today, useAction, useResource, userId, Workspace } from './shared'

const db = createClient
const amount = (value: FormDataEntryValue | null) => Math.round(Number(value) * 100)
const month = (value: FormDataEntryValue | null) => value ? `${value}-01` : null
type Plan = { id: string; batch_id: string; monthly_fee: number; effective_from: string; notes: string | null }
type Override = { id: string; student_id: string; label: string | null; reason: string | null; custom_fee: number | null; discount_type: string; discount_value: number; valid_from: string; valid_to: string | null }
type Rules = { due_day: number; grace_days: number; late_fee_type: string; late_fee_value: number; late_fee_cap: number | null; late_fee_recurring: boolean; join_cutoff_day: number; installments_allowed: boolean }

export function FeePlans() {
  const [batchId, setBatch] = useState('')
  const [studentId, setStudent] = useState('')
  const [editPlan, setPlan] = useState<Plan | null>(null)
  const [editOverride, setOverride] = useState<Override | null>(null)
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const client = db()
    const [available, students, plans, overrides, rules] = await Promise.all([
      batches('admin'),
      selectAll<{ id: string; full_name: string | null; email: string }>((from, to) => client.from('profiles').select('id,full_name,email').eq('role','student').eq('is_active', true).order('full_name').order('id').range(from,to)),
      selectAll<Plan>((from, to) => client.from('fee_plans').select('*').order('effective_from', { ascending: false }).order('id').range(from,to)),
      selectAll<Override>((from, to) => client.from('student_fee_overrides').select('*').order('valid_from', { ascending: false }).order('id').range(from,to)),
      read<Rules>(client.from('fee_rules').select('*').eq('id', true).single()),
    ])
    return { available, students: students.map(row => ({ id: row.id, name: row.full_name || row.email })), plans, overrides, rules }
  }, []))
  const rows = data.value
  return <Workspace title="Fee Plans">
    <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
    {rows && <>
      <FeeRules key={JSON.stringify(rows.rules)} current={rows.rules} reload={data.reload} />
      <Panel title={editPlan ? 'Edit batch fee plan' : 'Batch fee plans'}>
        <form key={editPlan?.id ?? 'new'} className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const dataForm = new FormData(form)
          void action.run(async () => {
            const row = { batch_id: batchId, monthly_fee: amount(dataForm.get('fee')), effective_from: month(dataForm.get('start')), notes: dataForm.get('notes') || null }
            const query = db().from('fee_plans')
            await read(editPlan ? query.update(row).eq('id', editPlan.id).select('id').single() : query.upsert(row, { onConflict: 'batch_id,effective_from' }))
            form.reset(); setPlan(null); data.reload()
          }, 'Fee plan saved.')
        }}>
          <Picker required label="Batch" options={rows.available} value={batchId} onChange={setBatch} />
          <Field label="Monthly fee (₹)"><input name="fee" className={fieldClass} type="number" min={0.01} max={100000} step="0.01" required defaultValue={editPlan ? editPlan.monthly_fee / 100 : ''} /></Field>
          <Field label="Effective from"><input name="start" className={fieldClass} type="month" required defaultValue={editPlan?.effective_from.slice(0, 7) ?? today().slice(0, 7)} /></Field>
          <Field label="Notes"><input name="notes" className={fieldClass} maxLength={300} defaultValue={editPlan?.notes ?? ''} /></Field>
          <div className={rowClass}><Button disabled={action.busy}>Save fee plan</Button>{editPlan && <Button type="button" variant="outline" onClick={() => setPlan(null)}>Cancel</Button>}</div>
        </form>
        {rows.plans.filter(row => !batchId || row.batch_id === batchId).map(row => <div className={rowClass} key={row.id}>
          <span>{rows.available.find(batch => batch.id === row.batch_id)?.name || 'Batch'} · {money(row.monthly_fee / 100)} · from {row.effective_from.slice(0, 7)}</span>
          <Button size="sm" variant="outline" onClick={() => { setPlan(row); setBatch(row.batch_id) }}>Edit</Button>
          <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
            if (window.confirm('Delete this batch fee plan?')) void action.run(async () => {
              await read(db().from('fee_plans').delete().eq('id', row.id).select('id').single()); setPlan(null); data.reload()
            }, 'Fee plan deleted.')
          }}>Delete</Button>
        </div>)}
      </Panel>
      <Panel title={editOverride ? 'Edit student fee override' : 'Student fee overrides'}>
        <form key={editOverride?.id ?? 'new'} className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void action.run(async () => {
            const discount = String(values.get('discountType'))
            const custom = values.get('custom')
            const row = {
              student_id: studentId, custom_fee: custom === '' ? null : amount(custom),
              discount_type: discount, discount_value: discount === 'flat' ? amount(values.get('discount')) : discount === 'percent' ? Number(values.get('discount')) : 0,
              label: values.get('label') || null, reason: values.get('reason') || null,
              valid_from: month(values.get('from')), valid_to: month(values.get('to')),
            }
            if (row.custom_fee === null && discount === 'none') throw new Error('Enter a custom fee or choose a discount.')
            const query = db().from('student_fee_overrides')
            await read(editOverride ? query.update(row).eq('id', editOverride.id).select('id').single() : query.insert(row))
            setOverride(null); form.reset(); data.reload()
          }, 'Fee override saved.')
        }}>
          <Picker label="Student" required value={studentId} onChange={setStudent} options={rows.students} />
          <Field label="Custom monthly fee (₹, blank keeps batch fee)"><input className={fieldClass} type="number" name="custom" min={0} max={100000} step="0.01" defaultValue={editOverride?.custom_fee != null ? editOverride.custom_fee / 100 : ''} /></Field>
          <Field label="Discount type"><select className={fieldClass} name="discountType" defaultValue={editOverride?.discount_type ?? 'none'}><option value="none">None</option><option value="flat">Fixed amount</option><option value="percent">Percent</option></select></Field>
          <Field label="Discount (₹ or %)"><input className={fieldClass} type="number" name="discount" min={0} step="0.01" defaultValue={editOverride ? editOverride.discount_value / (editOverride.discount_type === 'flat' ? 100 : 1) : ''} /></Field>
          <Field label="Valid from"><input className={fieldClass} type="month" name="from" required defaultValue={editOverride?.valid_from.slice(0, 7) ?? today().slice(0, 7)} /></Field>
          <Field label="Valid through (optional)"><input className={fieldClass} type="month" name="to" defaultValue={editOverride?.valid_to?.slice(0, 7) ?? ''} /></Field>
          <Field label="Label"><input className={fieldClass} name="label" maxLength={40} defaultValue={editOverride?.label ?? ''} /></Field>
          <Field label="Reason"><input className={fieldClass} name="reason" maxLength={300} defaultValue={editOverride?.reason ?? ''} /></Field>
          <div className={rowClass}><Button disabled={action.busy}>Save override</Button>{editOverride && <Button type="button" variant="outline" onClick={() => setOverride(null)}>Cancel</Button>}</div>
        </form>
        {rows.overrides.filter(row => !studentId || row.student_id === studentId).map(row => <div key={row.id} className={rowClass}>
          <span>{rows.students.find(student => student.id === row.student_id)?.name || 'Student'} · {row.label || 'Fee override'} · {row.valid_from.slice(0, 7)} to {row.valid_to?.slice(0, 7) ?? 'ongoing'}</span>
          <Button size="sm" variant="outline" onClick={() => { setStudent(row.student_id); setOverride(row) }}>Edit</Button>
          <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
            if (window.confirm('Remove this student fee override?')) void action.run(async () => {
              await read(db().from('student_fee_overrides').delete().eq('id', row.id).select('id').single()); setOverride(null); data.reload()
            }, 'Fee override removed.')
          }}>Delete</Button>
        </div>)}
      </Panel>
    </>}
  </Workspace>
}

function FeeRules({ current, reload }: { current: Rules; reload: () => void }) {
  const [type, setType] = useState(current.late_fee_type)
  const action = useAction()
  return <Panel title="Fee collection rules">
    <form className={formClass} onSubmit={event => {
      event.preventDefault()
      const form = new FormData(event.currentTarget)
      void action.run(async () => {
        await read(db().from('fee_rules').update({
          due_day: Number(form.get('due')), grace_days: Number(form.get('grace')), join_cutoff_day: Number(form.get('cutoff')),
          late_fee_type: type, late_fee_value: type === 'flat' ? amount(form.get('value')) : type === 'percent' ? Number(form.get('value')) : 0,
          late_fee_cap: form.get('cap') ? amount(form.get('cap')) : null, late_fee_recurring: form.has('recurring'),
          installments_allowed: form.has('installments'), updated_by: await userId(),
        }).eq('id', true).select('id').single())
        reload()
      }, 'Fee collection rules saved.')
    }}>
      <Field label="Due day"><input className={fieldClass} type="number" min={1} max={28} required name="due" defaultValue={current.due_day} /></Field>
      <Field label="Grace days"><input className={fieldClass} type="number" min={0} max={27} required name="grace" defaultValue={current.grace_days} /></Field>
      <Field label="Joining cutoff day"><input className={fieldClass} type="number" min={1} max={31} required name="cutoff" defaultValue={current.join_cutoff_day} /></Field>
      <Field label="Late fee type"><select className={fieldClass} value={type} onChange={event => setType(event.target.value)}><option value="none">None</option><option value="flat">Fixed amount</option><option value="percent">Percent</option></select></Field>
      {type !== 'none' && <Field label={`Late fee (${type === 'flat' ? '₹' : '%'})`}><input key={type} className={fieldClass} type="number" min={0} max={type === 'percent' ? 100 : undefined}
        step={type === 'flat' ? '0.01' : '1'} name="value" defaultValue={type === current.late_fee_type ? current.late_fee_value / (type === 'flat' ? 100 : 1) : 0} required /></Field>}
      <Field label="Late fee cap (₹, optional)"><input className={fieldClass} type="number" name="cap" min={0} step="0.01" defaultValue={current.late_fee_cap !== null ? current.late_fee_cap / 100 : ''} /></Field>
      <label className={rowClass}><input type="checkbox" name="recurring" defaultChecked={current.late_fee_recurring} /> Apply late fees monthly</label>
      <label className={rowClass}><input type="checkbox" name="installments" defaultChecked={current.installments_allowed} /> Allow installments</label>
      <Button disabled={action.busy}>Save fee rules</Button>
    </form>
    <Status message={action.message} error={action.failed} />
  </Panel>
}
