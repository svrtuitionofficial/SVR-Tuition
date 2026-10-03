'use client'

import { useMemo, useState } from 'react'
import { Trash2 } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { FormFieldWrapper, FormSummaryErrors, SelectField } from '@/components/ui/FormFieldWrapper'
import { Input } from '@/components/ui/input'
import { formatRupees, MONTH_NAMES } from '@/lib/fee-format'
import { normalizePaymentStatus } from '@/lib/payment-status'
import { createClient } from '@/lib/supabase/client'
import { decodeHtml } from '@/lib/sanitize'
import { errorMessage, isNetworkError, numStr, type PaymentRow } from '@/lib/payments-common'
import { PRESET_AMOUNTS, nz, studentLabel, type AdminStudent } from '@/lib/payments-admin'
import { cn } from '@/lib/utils'
import type { ConfirmOptions } from '@/components/payments/ConfirmDialog'

export interface RecordDefaults {
  studentId?: string
  month?: number
  year?: number
  amountPaise?: number
}

export interface RecordTarget {
  editing?: PaymentRow | null
  defaults?: RecordDefaults
}

interface Props {
  target: RecordTarget | null
  onOpenChange: (open: boolean) => void
  students: AdminStudent[]
  /** Resolves `true` when the admin confirmed. */
  confirm: (message: string, options?: ConfirmOptions) => Promise<boolean>
  /** Called when a record was created, updated, waived or deleted. */
  onChanged: () => void
}

const pad = (n: number) => String(n).padStart(2, '0')
const dateISO = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`

/** "Record Payment" / "Update Payment" sheet. */
export function RecordPaymentDialog({ target, onOpenChange, students, confirm, onChanged }: Props) {
  const [saving, setSaving] = useState(false)
  const editing = target?.editing ?? null
  return (
    <DialogBase
      open={target !== null}
      onOpenChange={(o) => {
        if (!saving) onOpenChange(o)
      }}
      title={editing ? 'Update Payment' : 'Record Payment'}
      description={editing ? 'Update details for this payment record' : 'Add manual cash / offline / UPI payment for a student'}
      size="md"
    >
      {target && <RecordForm key={editing?.id ?? 'new'} target={target} students={students} confirm={confirm} onChanged={onChanged} close={() => onOpenChange(false)} onSavingChange={setSaving} />}
    </DialogBase>
  )
}

function RecordForm({
  target,
  students,
  confirm,
  onChanged,
  close,
  onSavingChange,
}: {
  target: RecordTarget
  students: AdminStudent[]
  confirm: Props['confirm']
  onChanged: () => void
  close: () => void
  onSavingChange: (v: boolean) => void
}) {
  const supabase = useMemo(() => createClient(), [])
  const e = target.editing ?? null
  const d = target.defaults ?? {}
  const now = new Date()

  const [fStudent, setFStudent] = useState(e?.student_id ?? d.studentId ?? '')
  const [fAmount, setFAmount] = useState(e ? numStr(e.amount / 100) : d.amountPaise != null ? numStr(d.amountPaise / 100) : '1000')
  const [fMonth, setFMonth] = useState(e ? (e.month ? String(e.month) : '') : d.month != null ? String(d.month) : String(now.getMonth() + 1))
  const [fYear, setFYear] = useState(e ? String(e.year ?? now.getFullYear()) : d.year != null ? String(d.year) : String(now.getFullYear()))
  const [fStatus, setFStatus] = useState<string>(e ? normalizePaymentStatus(e.status) ?? 'paid' : 'paid')
  const [fMethod, setFMethod] = useState<'cash' | 'gpay'>(e ? (e.payment_method === 'gpay' ? 'gpay' : 'cash') : 'cash')
  const [fPaidAt, setFPaidAt] = useState(() => {
    const parsed = e?.paid_at ? new Date(e.paid_at) : null
    return parsed && !Number.isNaN(parsed.getTime()) ? dateISO(parsed) : dateISO(now)
  })
  const [fTxn, setFTxn] = useState(e?.transaction_id ?? '')
  const [fDesc, setFDesc] = useState(e ? decodeHtml(e.description) : '')
  const [errors, setErrors] = useState<Record<string, string>>({})
  const [summary, setSummary] = useState<string[]>([])
  const [saving, setSavingState] = useState(false)

  const setSaving = (v: boolean) => {
    setSavingState(v)
    onSavingChange(v)
  }
  const clearError = (k: string) =>
    setErrors((prev) => {
      if (!(k in prev)) return prev
      const next = { ...prev }
      delete next[k]
      return next
    })

  async function submit(ev: React.FormEvent) {
    ev.preventDefault()
    const errs: Record<string, string> = {}
    const s: string[] = []
    const amount = Number.parseInt(fAmount.trim(), 10)
    const yr = Number.parseInt(fYear.trim(), 10)
    if (!fStudent) {
      errs.studentId = 'Please select a student'
      s.push('Student is required')
    }
    if (!(Number.isFinite(amount) && amount > 0)) {
      errs.amount = 'Please enter a valid amount'
      s.push('Valid amount is required')
    }
    if (!(Number.isFinite(yr) && yr >= 2020 && yr <= 2030)) {
      errs.year = 'Please enter a valid year (2020-2030)'
      s.push('Please enter a valid year (2020-2030)')
    }
    if (fMethod === 'gpay' && !fTxn.trim()) {
      errs.transactionId = 'Transaction ID is required for GPay payments'
      s.push('GPay transaction ID is required')
    }
    setErrors(errs)
    setSummary(s)
    if (s.length > 0) return
    setSaving(true)
    const m = fMonth ? Number.parseInt(fMonth, 10) : null
    // The API only accepts YYYY-MM-DD; a full ISO timestamp made it silently drop the admin's backdate.
    const paidAtDate = fStatus === 'paid' && fPaidAt ? fPaidAt : null
    const paidAtISO = paidAtDate ? new Date(`${paidAtDate}T12:00:00Z`).toISOString() : null
    const description = fDesc.trim() || `Fee payment for ${m ? `${MONTH_NAMES[m - 1]} ` : ''}${yr}`
    const txn = fMethod === 'gpay' ? fTxn.trim() : null
    // Re-sending an unchanged status makes the backend restamp paid_at / verified_*, so fixing a typo
    // moved the payment date to today. Send it only when the admin actually changed it.
    const statusChanged = !e || fStatus !== normalizePaymentStatus(e.status)

    try {
      try {
        const response = await fetch('/api/payments/record', {
          method: e ? 'PATCH' : 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            paymentId: e?.id,
            studentId: fStudent,
            amount: amount * 100,
            month: m,
            year: yr,
            ...(statusChanged ? { status: fStatus } : {}),
            paymentMethod: fMethod,
            paidAt: paidAtDate,
            transactionId: txn,
            description,
          }),
        })
        if (!response.ok) {
          const result = await response.json().catch(() => ({}))
          throw new Error(result.error || (e ? 'Failed to update payment record' : 'Failed to create payment record'))
        }
      } catch (apiErr) {
        // Only an unreachable network justifies bypassing the API. A 400/403/429 means the write was
        // rejected; writing straight to Supabase would skip event logging and tell the admin nothing.
        if (!isNetworkError(apiErr)) throw apiErr
        const adminUid = (await supabase.auth.getUser()).data.user?.id ?? null
        const nowIso = new Date().toISOString()
        const row: Record<string, unknown> = {
          student_id: fStudent,
          amount: amount * 100,
          currency: 'INR',
          month: m,
          year: yr,
          status: fStatus,
          payment_method: fMethod,
          transaction_id: txn,
          description,
          updated_at: nowIso,
        }
        if (fStatus === 'paid') {
          row.paid_at = paidAtISO ?? nowIso
          row.paid_by = adminUid
          row.verified_by = adminUid
          row.verified_at = nowIso
        }
        const { error } = e ? await supabase.from('payments').update(row).eq('id', e.id) : await supabase.from('payments').insert(row)
        if (error) throw new Error(error.message)
      }
      toast.success(e ? 'Payment updated successfully' : 'Payment recorded successfully')
      close()
      onChanged()
    } catch (err) {
      toast.error(errorMessage(err, e ? 'Failed to update payment record' : 'Failed to create payment record'))
    } finally {
      setSaving(false)
    }
  }

  async function waiveMonth() {
    if (!fStudent || !fMonth || !fYear) {
      toast.error('Please select student, month, and year')
      return
    }
    const m = Number.parseInt(fMonth, 10) || 0
    const y = Number.parseInt(fYear, 10) || 0
    if (!(await confirm(`Waive the fee for ${m}/${y}? A zero-amount paid record is created and the month no longer shows as due.`, { title: 'Waive month', confirmLabel: 'Waive' }))) return
    setSaving(true)
    try {
      const adminUid = (await supabase.auth.getUser()).data.user?.id ?? null
      const nowIso = new Date().toISOString()
      const { error } = await supabase.from('payments').insert({
        student_id: fStudent,
        amount: 0,
        currency: 'INR',
        month: m,
        year: y,
        status: 'paid',
        payment_method: 'cash',
        paid_at: nowIso,
        waived_at: nowIso,
        waived_by: adminUid,
        description: `Fee Waived / Exempted for ${MONTH_NAMES[m - 1]} ${y}`,
        notes: 'Exempted by admin. No fee due.',
      })
      if (error) throw new Error(error.message)
      toast.success(`Marked ${MONTH_NAMES[m - 1]} ${y} as Exempt / Waived!`)
      close()
      onChanged()
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to waive fee for this month'))
    } finally {
      setSaving(false)
    }
  }

  async function deletePayment(p: PaymentRow) {
    const s = students.find((x) => x.id === p.student_id)
    const who = s && nz(s.full_name) ? s.full_name : 'this student'
    if (!(await confirm(`Are you sure you want to delete the ${formatRupees(p.amount)} fee record for ${who}? This action cannot be undone.`, { title: 'Delete record', destructive: true, confirmLabel: 'Delete Record' }))) {
      return
    }
    try {
      const response = await fetch(`/api/payments/record?paymentId=${encodeURIComponent(p.id)}`, { method: 'DELETE' })
      if (!response.ok) {
        const result = await response.json().catch(() => ({}))
        throw new Error(result.error || 'Failed to delete payment record')
      }
      toast.success('Payment record deleted')
      close()
      onChanged()
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to delete payment record'))
    }
  }

  const canWaive = !e && !!fStudent && !!fMonth && !!fYear
  const chip = (label: string, selected: boolean, onClick: () => void, bold = true) => (
    <button
      key={label}
      type="button"
      onClick={onClick}
      className={cn(
        'rounded-full border px-3 py-1 text-xs transition',
        selected ? 'border-blue-600 bg-blue-600/10 font-bold text-blue-600' : 'border-border bg-background text-foreground',
        bold ? 'font-semibold' : 'font-medium'
      )}
    >
      {label}
    </button>
  )

  return (
    <form onSubmit={submit} className="space-y-4">
      <FormSummaryErrors errors={summary} />

      <FormFieldWrapper label="Student" required error={errors.studentId}>
        <SelectField
          value={fStudent}
          disabled={!!e}
          onChange={(ev) => {
            setFStudent(ev.target.value)
            clearError('studentId')
          }}
          placeholder="Select a student"
          options={students.map((s) => ({ value: s.id, label: studentLabel(s) }))}
        />
      </FormFieldWrapper>

      <FormFieldWrapper label="Amount (₹)" required error={errors.amount}>
        <Input
          type="number"
          inputMode="numeric"
          value={fAmount}
          min={1}
          onChange={(ev) => {
            setFAmount(ev.target.value)
            clearError('amount')
          }}
        />
        <div className="flex flex-wrap gap-1 pt-2">
          {PRESET_AMOUNTS.map((amt) =>
            chip(`₹${amt}`, fAmount === String(amt), () => {
              setFAmount(String(amt))
              clearError('amount')
            })
          )}
        </div>
      </FormFieldWrapper>

      <div className="grid grid-cols-2 gap-2">
        <FormFieldWrapper label="Month" required>
          <SelectField
            value={fMonth}
            onChange={(ev) => {
              setFMonth(ev.target.value)
              clearError('month')
            }}
            placeholder="Select month"
            options={MONTH_NAMES.map((name, i) => ({ value: String(i + 1), label: name }))}
          />
        </FormFieldWrapper>
        <FormFieldWrapper label="Year" required error={errors.year}>
          <Input
            type="number"
            inputMode="numeric"
            value={fYear}
            min={2020}
            max={2030}
            onChange={(ev) => {
              setFYear(ev.target.value)
              clearError('year')
            }}
          />
        </FormFieldWrapper>
      </div>

      <div>
        <p className="text-xs text-muted-foreground">Quick Select Month:</p>
        <div className="flex flex-wrap gap-1 pt-1.5">
          {MONTH_NAMES.map((name, idx) =>
            chip(
              name.slice(0, 3),
              fMonth === String(idx + 1),
              () => {
                setFMonth(String(idx + 1))
                clearError('month')
              },
              fMonth === String(idx + 1)
            )
          )}
        </div>
      </div>

      <FormFieldWrapper label="Date Received (Set backdate if paid earlier)">
        <Input type="date" value={fPaidAt} max={dateISO(new Date())} onChange={(ev) => setFPaidAt(ev.target.value)} />
      </FormFieldWrapper>

      <div className="grid grid-cols-2 gap-2">
        <FormFieldWrapper label="Status" required>
          <SelectField
            value={fStatus}
            onChange={(ev) => setFStatus(ev.target.value)}
            options={[
              { value: 'paid', label: 'Paid' },
              { value: 'pending', label: 'Pending' },
              { value: 'failed', label: 'Failed' },
              { value: 'refunded', label: 'Refunded' },
            ]}
          />
        </FormFieldWrapper>
        <FormFieldWrapper label="Method" required>
          <SelectField
            value={fMethod}
            onChange={(ev) => setFMethod(ev.target.value as 'cash' | 'gpay')}
            options={[
              { value: 'cash', label: 'Cash / In-Person' },
              { value: 'gpay', label: 'UPI / GPay' },
            ]}
          />
        </FormFieldWrapper>
      </div>

      {fMethod === 'gpay' && (
        <FormFieldWrapper label="Transaction ID / UTR" required error={errors.transactionId}>
          <Input
            value={fTxn}
            placeholder="Enter 12-digit UTR"
            className="uppercase"
            onChange={(ev) => {
              setFTxn(ev.target.value.toUpperCase())
              clearError('transactionId')
            }}
          />
        </FormFieldWrapper>
      )}

      <FormFieldWrapper label="Description (optional)">
        <Input value={fDesc} placeholder="e.g. September Tuition Fee" onChange={(ev) => setFDesc(ev.target.value)} />
      </FormFieldWrapper>

      <div className="mt-6 flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
        {e && (
          <Button type="button" variant="destructive" onClick={() => deletePayment(e)} disabled={saving}>
            <Trash2 className="h-[15px] w-[15px]" /> Delete
          </Button>
        )}
        <Button type="button" variant="outline" onClick={close} disabled={saving}>
          Cancel
        </Button>
        {canWaive && (
          <Button type="button" variant="outline" onClick={waiveMonth} disabled={saving}>
            Waive / Exempt
          </Button>
        )}
        <Button type="submit" disabled={saving}>
          {saving ? (e ? 'Updating...' : 'Recording...') : e ? 'Update Payment' : 'Record Payment'}
        </Button>
      </div>
    </form>
  )
}
