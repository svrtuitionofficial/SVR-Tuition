'use client'

import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { feeReference, normalizeFeeRef, parseBankStatement } from '@/lib/bank-statement'
import { selectAll } from '@/lib/select-all'
import { openFileUrl } from '@/lib/open-file'
import { resolveStoredFileUrl } from '@/lib/stored-file-url'
import { api, dateTime, Field, fieldClass, formClass, money, Panel, Picker, read, ResourceStatus, rowClass, Status, today, useAction, useResource, userId, Workspace } from './shared'

type Credit = { id: string; txn_date: string; narration: string; amount: number; allocated: number; utr: string | null; fee_ref: string | null; payment_ids: string[] }
type Claim = { id: string; student_id: string; amount: number; month: number; year: number; transaction_id: string | null; reference_id: string | null; bundle_ref: string | null; proof_url: string | null; status: string }
type Import = { id: string; file_name: string; new_count: number; duplicate_count: number; credit_count: number; created_at: string }

const db = createClient
const creditColumns = 'id,txn_date,narration,amount,allocated,utr,fee_ref,payment_ids'
const claimColumns = 'id,student_id,amount,month,year,transaction_id,reference_id,bundle_ref,proof_url,status'

export function Reconcile() {
  const [file, setFile] = useState<File | null>(null)
  const [stage, setStage] = useState<{ file: File; result: ReturnType<typeof parseBankStatement> } | null>(null)
  const [creditId, setCreditId] = useState('')
  const [selected, setSelected] = useState('')
  const [student, setStudent] = useState('')
  const [imported, setImported] = useState('')
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const client = db()
    // With no credit ID the function checks access and returns without changing any rows.
    await read(client.rpc('web_finish_statement_credit', { p_line_id: null }))
    const [credits, claims, students, imports] = await Promise.all([
      read<Credit[]>(client.from('statement_lines').select(creditColumns).eq('status','open').order('txn_date', { ascending: false }).order('id').limit(500)),
      read<Claim[]>(client.from('payments').select(claimColumns).eq('status','pending').or('transaction_id.not.is.null,proof_url.not.is.null,bundle_ref.not.is.null').order('created_at', { ascending: false }).limit(1000)),
      selectAll<{ id: string; full_name: string | null; email: string }>((from, to) => client.from('profiles').select('id,full_name,email').eq('role','student').order('full_name').order('id').range(from,to)),
      read<Import[]>(client.from('bank_statement_imports').select('id,file_name,new_count,duplicate_count,credit_count,created_at').order('created_at', { ascending: false }).limit(10)),
    ])
    return { credits, claims, students: students.map(row => ({ id: row.id, name: row.full_name || row.email })), imports }
  }, []))
  const linked = useResource(useCallback(() => creditId ? read<Credit | null>(db().from('statement_lines').select(creditColumns).eq('id',creditId).eq('status','open').maybeSingle()) : Promise.resolve(null), [creditId]))
  const credit = linked.value
  const allocated = useResource(useCallback(() => credit?.payment_ids.length
    ? read<Claim[]>(db().from('payments').select(claimColumns).in('id', credit.payment_ids))
    : Promise.resolve([]), [credit]))
  const rows = data.value
  const remaining = credit ? credit.amount - credit.allocated : 0
  const claims = rows?.claims.filter(payment => payment.amount > 0 && payment.amount <= remaining && !credit?.payment_ids.includes(payment.id)) ?? []
  const ref = normalizeFeeRef(credit?.fee_ref ?? null)
  const ranked = claims.map(payment => ({
    payment,
    score: (credit?.utr && credit.utr === payment.transaction_id ? 3 : 0)
      + (ref && [payment.reference_id, payment.bundle_ref].some(value => normalizeFeeRef(value) === ref) ? 2 : 0)
      + (payment.amount === remaining ? 1 : 0),
  })).sort((a,b) => b.score - a.score)
  const name = (id: string) => rows?.students.find(row => row.id === id)?.name ?? 'Student'

  async function verify(line: Credit, payment: Claim) {
    const client = db()
    await read(client.rpc('web_reserve_statement_payment', { p_line_id: line.id, p_payment_id: payment.id }))
    try {
      if (payment.status === 'pending') await api('/api/payments/record', {
        paymentId: payment.id, status: 'paid', paidAt: line.txn_date, ...(line.utr ? { transactionId: line.utr } : {}),
      }, 'PATCH')
      await read(client.rpc('web_finish_statement_credit', { p_line_id: line.id }))
      setSelected('')
    } finally {
      linked.reload(); allocated.reload(); data.reload()
    }
  }

  if (!rows) return <Workspace title="Bank Reconciliation"><ResourceStatus resource={data} /></Workspace>

  return <Workspace title="Bank Reconciliation">
    <Status message={action.message} error={action.failed} /><ResourceStatus resource={data} />
    <Panel title="Import a bank statement">
      <Field label="Statement file"><input className={fieldClass} type="file" accept=".csv,.tsv,.txt,.xls,.html" onChange={event => {
        setFile(event.target.files?.[0] ?? null); setStage(null); setImported('')
      }} /></Field>
      <div className={rowClass}>
        <Button variant="outline" disabled={!file || action.busy} onClick={() => void action.run(async () => {
          if (!file || file.size > 10 * 1024 * 1024) throw new Error('Choose a statement under 10 MB.')
          const result = parseBankStatement(await file.text())
          if (!result.credits.length) throw new Error('No incoming credits were found.')
          setStage({ file, result })
        })}>Preview import</Button>
        {stage && <Button disabled={action.busy || !!imported} onClick={() => void action.run(async () => {
          const client = db()
          const { id } = await read<{ id: string }>(client.from('bank_statement_imports').insert({
            file_name: stage.file.name.slice(0,200), credit_count: stage.result.credits.length, created_by: await userId(),
          }).select('id').single())
          let fresh = 0
          try {
            for (let i = 0; i < stage.result.credits.length; i += 200) {
              const { length } = await read<{ id: string }[]>(client.from('statement_lines').upsert(stage.result.credits.slice(i,i+200).map(row => ({ ...row, import_id: id })),
                { onConflict: 'line_hash', ignoreDuplicates: true },
              ).select('id'))
              fresh += length
            }
            const duplicates = stage.result.credits.length - fresh
            await read(client.from('bank_statement_imports').update({ new_count: fresh, duplicate_count: duplicates }).eq('id',id).select('id').single())
            setImported(`${fresh} new credits · ${duplicates} duplicates skipped`)
          } finally {
            data.reload()
          }
        })}>Import credits</Button>}
      </div>
      {stage && <p>{stage.result.credits.length} credits · {stage.result.skipped} ignored rows · {money(stage.result.credits.reduce((sum,row) => sum + row.amount,0)/100)}</p>}
      <Status message={imported} />
    </Panel>
    {rows && <>
      <Panel title="Open credits">
        <Picker label="Bank credit" value={creditId} options={rows.credits.map(line => ({ id: line.id, name: `${line.txn_date} · ${money(line.amount/100)} · ${line.narration.slice(0,70)}` }))} onChange={value => { setCreditId(value); setSelected(''); setStudent('') }} />
        {!rows.credits.length && <Status message="No open credits." />}
        <ResourceStatus resource={linked} />
        {credit && <>
          <p className="break-words">{credit.narration}</p>
          <p>{money(remaining/100)} unallocated · UTR {credit.utr || '—'} · Fee reference {credit.fee_ref || '—'}</p>
          <ResourceStatus resource={allocated} />
          {allocated.value?.map(payment => <div key={payment.id} className={rowClass}>
            <p>{name(payment.student_id)} · {money(payment.amount/100)} · {payment.status}</p>
            {payment.status === 'pending' && <Button size="sm" disabled={action.busy} onClick={() => void action.run(() => verify(credit, payment), 'Payment verified.')}>Retry verification</Button>}
          </div>)}
          {remaining === 0 && <Button variant="outline" disabled={action.busy} onClick={() => void action.run(async () => {
            await read(db().rpc('web_finish_statement_credit', { p_line_id: credit.id })); data.reload(); linked.reload()
          })}>Check settlement</Button>}
          {remaining > 0 && <>
            <Picker label="Match a pending payment" value={selected} onChange={setSelected} options={ranked.map(({payment, score}) => ({ id: payment.id,
              name: `${score >= 2 ? 'Reference match · ' : ''}${name(payment.student_id)} · ${payment.month}/${payment.year} · ${money(payment.amount/100)}`,
            }))} />
            <div className={rowClass}>
              {claims.find(row => row.id === selected)?.proof_url && <Button variant="outline" onClick={() => {
                const proof = claims.find(row => row.id === selected)?.proof_url
                if (proof) void action.run(async () => openFileUrl(await resolveStoredFileUrl(db(), proof)))
              }}>View payment proof</Button>}
              <Button disabled={!selected || action.busy} onClick={() => {
                const payment = claims.find(row => row.id === selected)
                if (payment && window.confirm(`Verify ${money(payment.amount/100)} for ${name(payment.student_id)} against this bank credit?`)) {
                  void action.run(() => verify(credit, payment), 'Payment verified.')
                }
              }}>Verify selected payment</Button>
            </div>
            <details><summary className="font-medium">Record an unclaimed fee payment</summary>
              <form className={`${formClass} mt-3`} onSubmit={event => {
                event.preventDefault()
                const values = new FormData(event.currentTarget)
                const [year, month] = String(values.get('period')).split('-').map(Number)
                const amount = Math.round(Number(values.get('amount')) * 100)
                if (!window.confirm(`Record ${money(amount/100)} from this credit for ${name(student)}?`)) return
                void action.run(async () => {
                  const { payment } = await api<{ payment: Claim }>('/api/payments/record', {
                    clientRequestId: `${feeReference(student,month,year)}-${credit.id.replaceAll('-','').slice(0,12)}`,
                    studentId: student, amount, month, year, status: 'pending', paymentMethod: 'upi',
                    ...(credit.utr ? { transactionId: credit.utr } : {}), description: `Bank statement ${credit.txn_date}`,
                  })
                  await verify(credit, payment)
                }, 'Bank payment recorded and verified.')
              }}>
                <Picker label="Student" options={rows.students} value={student} onChange={setStudent} required />
                <Field label="Fee month"><input name="period" className={fieldClass} type="month" required defaultValue={today().slice(0,7)} /></Field>
                <Field label="Allocate (₹)"><input name="amount" className={fieldClass} type="number" step="0.01" min={0.01} max={remaining/100} required /></Field>
                <Button className="self-end" disabled={action.busy}>Record and verify</Button>
              </form>
            </details>
          </>}
          {credit.allocated === 0 && <Button variant="outline" disabled={action.busy} onClick={() => {
            const note = window.prompt('Why is this credit not a tuition fee?')
            if (!note?.trim()) return
            void action.run(async () => {
              await read(db().from('statement_lines').update({ status: 'ignored', note: note.trim().slice(0,300), resolved_by: await userId(), resolved_at: new Date().toISOString() })
                .eq('id',credit.id).eq('allocated',0).eq('status','open').select('id').single())
              setCreditId(''); data.reload()
            }, 'Credit ignored.')
          }}>Ignore credit</Button>}
        </>}
      </Panel>
      <Panel title="Import history">
        {rows.imports.length === 0 && <Status message="No bank statements imported." />}
        {rows.imports.map(row => <p key={row.id} className="border-b pb-2">{row.file_name} · {dateTime(row.created_at)} · {row.new_count} new · {row.duplicate_count} duplicates · {row.credit_count} credits</p>)}
      </Panel>
    </>}
  </Workspace>
}
