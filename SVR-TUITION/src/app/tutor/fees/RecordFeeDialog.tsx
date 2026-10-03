'use client'

import { useEffect, useMemo, useRef, useState } from 'react'
import { Banknote, Camera, IndianRupee, Loader2, Smartphone, X } from 'lucide-react'
import { toast } from 'sonner'
import { DialogBase, DialogFooter, DialogSection } from '@/components/ui/DialogBase'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Textarea } from '@/components/ui/textarea'
import { SelectField } from '@/components/ui/select-field'
import { createClient } from '@/lib/supabase/client'
import { getISTDateParts, getTodayIST } from '@/lib/date-utils'
import { MONTH_NAMES, formatRupees, paymentMethodLabel } from '@/lib/fee-format'
import { uploadPaymentProof } from '@/lib/payment-proof-upload'
import { cn } from '@/lib/utils'
import type { FeePayment, StudentLite } from './types'

type Method = 'cash' | 'gpay' | 'upi'

const pad2 = (n: number) => String(n).padStart(2, '0')

interface RecordFeeDialogProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  student: StudentLite | null
  editing: FeePayment | null
  onSaved: () => Promise<void> | void
}

/** "Record Fee" / "Edit Fee Entry" sheet (port of `_RecordFeeSheet` in the Flutter tutor fees screen). */
export function RecordFeeDialog({ open, onOpenChange, student, editing, onSaved }: RecordFeeDialogProps) {
  const supabase = createClient()
  const e = editing
  const [amount, setAmount] = useState('')
  const [method, setMethod] = useState<Method>('cash')
  const [date, setDate] = useState(getTodayIST())
  const [forMonth, setForMonth] = useState('')
  const monthTouched = useRef(false)
  const [transactionId, setTransactionId] = useState('')
  const [proof, setProof] = useState<File | null>(null)
  const [proofPreview, setProofPreview] = useState<string | null>(null)
  const [note, setNote] = useState('')
  const [saving, setSaving] = useState(false)
  const fileRef = useRef<HTMLInputElement>(null)

  // Reset the form each time the sheet opens for a student / entry.
  useEffect(() => {
    if (!open) return
    setAmount(e ? String(Math.round(e.amount / 100)) : '')
    // An edited entry keeps its own method: a student's UPI submission must not silently become "Cash".
    const m = (e?.payment_method ?? '').toLowerCase()
    setMethod(m === 'gpay' ? 'gpay' : m === 'cash' ? 'cash' : e ? 'upi' : 'cash')
    const d = e ? ((e.paid_at ?? e.created_at ?? '').length >= 10 ? (e.paid_at ?? e.created_at!).slice(0, 10) : getTodayIST()) : getTodayIST()
    setDate(d)
    // The fee period is its own field. Deriving it from the received date filed a September fee collected on
    // 2 Oct as October, and the dashboard kept showing September unpaid.
    setForMonth(e && e.month ? `${e.year}-${pad2(e.month)}` : d.slice(0, 7))
    monthTouched.current = !!e
    setTransactionId(e?.transaction_id ?? '')
    setProof(null)
    setNote(e?.description ?? '')
    setSaving(false)
  }, [open, e])

  useEffect(() => {
    if (!monthTouched.current && date.length >= 7) setForMonth(date.slice(0, 7))
  }, [date])

  useEffect(() => {
    if (!proof) {
      setProofPreview(null)
      return
    }
    const url = URL.createObjectURL(proof)
    setProofPreview(url)
    return () => URL.revokeObjectURL(url)
  }, [proof])

  const monthOptions = useMemo(() => {
    const p = getISTDateParts()
    const keys: Array<{ value: string; label: string }> = []
    for (let i = 1; i >= -10; i--) {
      const d = new Date(Date.UTC(p.year, p.month - 1 + i, 1))
      keys.push({ value: `${d.getUTCFullYear()}-${pad2(d.getUTCMonth() + 1)}`, label: `${MONTH_NAMES[d.getUTCMonth()]} ${d.getUTCFullYear()}` })
    }
    return keys
  }, [])

  const online = method !== 'cash'
  const showUpiOption = method === 'upi' || (!!e && !['cash', 'gpay'].includes((e.payment_method ?? '').toLowerCase()))

  const close = () => {
    if (!saving) onOpenChange(false)
  }

  const submit = async () => {
    if (!student) return
    const rupees = Number.parseInt(amount.trim(), 10)
    if (!Number.isFinite(rupees) || rupees <= 0) {
      toast.error('Enter a valid amount in rupees')
      return
    }
    if (online && !transactionId.trim() && !proof && !e?.proof_url) {
      toast.error('For GPay, enter the transaction ID or attach the screenshot')
      return
    }
    const [yStr, mStr] = forMonth.split('-')
    const y = Number.parseInt(yStr ?? '', 10) || 0
    const m = Number.parseInt(mStr ?? '', 10) || 0
    setSaving(true)
    try {
      let proofUrl: string | null = e?.proof_url ?? null
      if (online && proof) proofUrl = (await uploadPaymentProof(supabase, proof, student.id)).url
      if (!online) proofUrl = null
      const txn = transactionId.trim().toUpperCase()
      const body: Record<string, unknown> = {
        paymentId: e?.id,
        studentId: student.id,
        amount: rupees * 100,
        month: m,
        year: y,
        paymentMethod: method,
        paidAt: date,
        proofUrl,
        transactionId: online ? (txn || null) : null,
        description: note.trim() || `Fee collected (${paymentMethodLabel(method)}) for ${m >= 1 && m <= 12 ? MONTH_NAMES[m - 1] : ''} ${y}`,
      }
      // New cash/offline collections are paid on entry. Edits leave the status alone: approving a pending
      // submission is its own action, and re-sending "paid" would read as one.
      if (!e) body.status = 'paid'
      const res = await fetch('/api/payments/record', {
        method: e ? 'PATCH' : 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      })
      const data = await res.json().catch(() => ({}))
      if (!res.ok) throw new Error(typeof data?.error === 'string' && data.error ? data.error : 'Failed to save payment. Check connection and try again.')
      toast.success(`${formatRupees(rupees * 100)} ${e ? 'updated' : 'recorded'} for ${student.full_name?.trim() ? student.full_name : student.email}`)
      onOpenChange(false)
      await onSaved()
    } catch (err) {
      toast.error(err instanceof Error && err.message ? err.message : 'Failed to save payment. Check connection and try again.')
    } finally {
      setSaving(false)
    }
  }

  const subtitle = student ? `${student.full_name?.trim() ? student.full_name : 'Student'} · ${student.email}` : undefined

  return (
    <DialogBase open={open} onOpenChange={(v) => (!v && saving ? undefined : onOpenChange(v))} title={e ? 'Edit Fee Entry' : 'Record Fee'} description={subtitle} size="md">
      <DialogSection className="max-h-[65vh] overflow-y-auto pr-1">
        <div className="grid gap-2">
          <Label htmlFor="fee-amount">
            Amount (₹) <span className="text-destructive">*</span>
          </Label>
          <div className="relative">
            <IndianRupee className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
            <Input id="fee-amount" type="number" inputMode="numeric" min={1} value={amount} onChange={(ev) => setAmount(ev.target.value)} placeholder="e.g. 1500" className="rounded-xl pl-9" autoFocus={!e} />
          </div>
        </div>

        <div className="grid gap-2">
          <Label>Payment Method</Label>
          <div className="grid grid-cols-3 gap-1 rounded-xl bg-muted p-1" role="radiogroup" aria-label="Payment method">
            {(['cash', 'gpay', ...(showUpiOption ? (['upi'] as Method[]) : [])] as Method[]).map((opt) => (
              <button
                key={opt}
                type="button"
                role="radio"
                aria-checked={method === opt}
                onClick={() => setMethod(opt)}
                className={cn('h-9 rounded-lg text-sm font-medium transition', method === opt ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground')}
              >
                {opt === 'cash' ? 'Cash' : opt === 'gpay' ? 'GPay' : 'UPI'}
              </button>
            ))}
          </div>
        </div>

        <div className="grid gap-2">
          <Label htmlFor="fee-date">
            Date Received <span className="text-destructive">*</span>
          </Label>
          <Input id="fee-date" type="date" value={date} max={getTodayIST()} onChange={(ev) => setDate(ev.target.value)} className="rounded-xl" />
        </div>

        <div className="grid gap-2">
          <Label htmlFor="fee-month">
            For month <span className="text-destructive">*</span>
          </Label>
          <SelectField
            id="fee-month"
            value={forMonth}
            onChange={(ev) => {
              monthTouched.current = true
              setForMonth(ev.target.value)
            }}
          >
            {!monthOptions.some((o) => o.value === forMonth) && forMonth && <option value={forMonth}>{forMonth}</option>}
            {monthOptions.map((o) => (
              <option key={o.value} value={o.value}>
                {o.label}
              </option>
            ))}
          </SelectField>
          <p className="text-xs text-muted-foreground">Which month this fee covers, not when it was handed over.</p>
        </div>

        {online ? (
          <>
            <div className="grid gap-2">
              <Label htmlFor="fee-txn">GPay Transaction ID</Label>
              <div className="relative">
                <Smartphone className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
                <Input id="fee-txn" value={transactionId} onChange={(ev) => setTransactionId(ev.target.value.toUpperCase())} placeholder="UPI ref / UTR" className="rounded-xl pl-9 uppercase" />
              </div>
              <p className="text-xs text-muted-foreground">Optional if screenshot attached</p>
            </div>
            <div className="grid gap-2">
              <Label>Screenshot (optional)</Label>
              <input
                ref={fileRef}
                type="file"
                accept="image/jpeg,image/png,image/webp"
                className="hidden"
                onChange={(ev) => {
                  const f = ev.target.files?.[0] ?? null
                  if (f) setProof(f)
                  ev.target.value = ''
                }}
              />
              {proof ? (
                <div className="flex items-center gap-3 rounded-xl border border-border/60 p-2">
                  {proofPreview && (
                    // eslint-disable-next-line @next/next/no-img-element
                    <img src={proofPreview} alt="" className="h-14 w-14 rounded-lg object-cover" />
                  )}
                  <p className="min-w-0 flex-1 break-all text-sm text-foreground">{proof.name}</p>
                  <Button type="button" variant="ghost" size="icon-sm" aria-label="Remove screenshot" onClick={() => setProof(null)}>
                    <X className="h-4 w-4" />
                  </Button>
                </div>
              ) : (
                <div className="space-y-2">
                  {e?.proof_url && <p className="text-xs text-muted-foreground">Existing screenshot kept unless you attach a new one.</p>}
                  <Button type="button" variant="outline" size="sm" className="w-full rounded-xl" onClick={() => fileRef.current?.click()}>
                    <Camera className="h-4 w-4" /> Choose Image
                  </Button>
                </div>
              )}
            </div>
          </>
        ) : (
          <div className="flex items-start gap-2 rounded-xl bg-muted/60 p-3 text-sm text-muted-foreground">
            <Banknote className="mt-0.5 h-4 w-4 shrink-0" />
            <span>Cash received in hand. It shows as paid (Cash) for the family right away.</span>
          </div>
        )}

        <div className="grid gap-2">
          <Label htmlFor="fee-note">Note</Label>
          <Textarea id="fee-note" value={note} onChange={(ev) => setNote(ev.target.value)} placeholder="Optional (e.g. partial fee, late fee)" className="min-h-[72px] rounded-xl" />
        </div>
      </DialogSection>

      <DialogFooter>
        <Button type="button" variant="outline" className="rounded-xl" onClick={close} disabled={saving}>
          Cancel
        </Button>
        <Button type="button" className="rounded-xl" onClick={submit} disabled={saving}>
          {saving ? (
            <>
              <Loader2 className="h-4 w-4 animate-spin" /> Saving...
            </>
          ) : e ? (
            'Update'
          ) : (
            'Save Payment'
          )}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
