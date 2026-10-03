'use client'

import { useEffect, useMemo, useState } from 'react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { FormFieldWrapper, SelectField } from '@/components/ui/FormFieldWrapper'
import { Input } from '@/components/ui/input'
import { MONTH_NAMES } from '@/lib/fee-format'
import { isPaidLikePaymentStatus } from '@/lib/payment-status'
import { createClient } from '@/lib/supabase/client'
import { errorMessage, type PaymentRow } from '@/lib/payments-common'
import { isExemptPaymentRecord } from '@/lib/tuition-dues'
import type { AdminStudent } from '@/lib/payments-admin'

interface Props {
  student: AdminStudent | null
  onOpenChange: (open: boolean) => void
  payments: PaymentRow[]
  /** Called after the prior months were exempted. */
  onApplied: () => void
}

/** "Set Tuition Start Month" sheet: exempts every month of that year before the one the student joined. */
export function FeeStartDialog({ student, onOpenChange, payments, onApplied }: Props) {
  const supabase = useMemo(() => createClient(), [])
  const now = new Date()
  const [feeStartMonth, setFeeStartMonth] = useState(String(now.getMonth() + 1))
  const [feeStartYear, setFeeStartYear] = useState(String(now.getFullYear()))
  const [applying, setApplying] = useState(false)

  useEffect(() => {
    if (student) {
      setFeeStartMonth(String(new Date().getMonth() + 1))
      setFeeStartYear(String(new Date().getFullYear()))
    }
  }, [student])

  async function apply() {
    if (!student) return
    const startM = Number.parseInt(feeStartMonth, 10) || 0
    const startY = Number.parseInt(feeStartYear.trim(), 10) || 0
    // Guard the trust boundary: an invalid year must not insert year=NaN rows.
    if (startM < 1 || startM > 12 || startY < 2020 || startY > 2030) {
      toast.error('Please enter a valid year (2020-2030)')
      return
    }
    setApplying(true)
    try {
      const adminUid = (await supabase.auth.getUser()).data.user?.id ?? null
      const studentPayments = payments.filter((p) => p.student_id === student.id && p.year === startY)
      const nowIso = new Date().toISOString()
      const waivedRows: Record<string, unknown>[] = []
      for (let m = 1; m < startM; m++) {
        // Only an already-settled month is left alone: a failed / still-pending month before the start
        // month must not stay overdue forever.
        if (studentPayments.some((p) => p.month === m && (isPaidLikePaymentStatus(p.status) || isExemptPaymentRecord(p)))) continue
        waivedRows.push({
          student_id: student.id,
          amount: 0,
          currency: 'INR',
          month: m,
          year: startY,
          status: 'paid',
          payment_method: 'cash',
          paid_at: nowIso,
          waived_at: nowIso,
          waived_by: adminUid,
          description: `Exempted - Student joined in ${MONTH_NAMES[startM - 1]} ${startY}`,
          notes: 'Tuition start month adjustment by admin.',
        })
      }
      if (waivedRows.length > 0) {
        const { error } = await supabase.from('payments').insert(waivedRows)
        if (error) throw new Error(error.message)
      }
      toast.success(`Fee start set to ${MONTH_NAMES[startM - 1]} ${startY}. Prior months exempted!`)
      onOpenChange(false)
      onApplied()
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to set fee start month'))
    } finally {
      setApplying(false)
    }
  }

  const m = Math.min(12, Math.max(1, Number.parseInt(feeStartMonth, 10) || 1))
  const through = m - 1 > 0 ? MONTH_NAMES[m - 2] : 'None'
  const studentName = student ? student.full_name || student.email : ''

  return (
    <DialogBase
      open={student !== null}
      onOpenChange={(o) => {
        if (!applying) onOpenChange(o)
      }}
      title="Set Tuition Start Month"
      description={`${studentName} · Exempt months before joining`}
      size="md"
    >
      <div className="space-y-4">
        <p className="text-sm text-muted-foreground">
          Select the month this student officially joined SVR Tuition. All prior months in this year will be automatically marked as Exempt / Not Enrolled (no dues
          calculated and no alert symbols shown).
        </p>
        <div className="grid grid-cols-3 gap-2">
          <div className="col-span-2">
            <FormFieldWrapper label="Student Joined Month" required>
              <SelectField value={feeStartMonth} onChange={(e) => setFeeStartMonth(e.target.value)} options={MONTH_NAMES.map((name, i) => ({ value: String(i + 1), label: name }))} />
            </FormFieldWrapper>
          </div>
          <FormFieldWrapper label="Year" required>
            <Input type="number" inputMode="numeric" value={feeStartYear} onChange={(e) => setFeeStartYear(e.target.value)} min={2020} max={2030} />
          </FormFieldWrapper>
        </div>
        <div className="rounded-xl border border-indigo-200 bg-indigo-50 p-4 dark:border-indigo-500/40 dark:bg-indigo-500/10">
          <p className="text-sm font-bold text-indigo-700 dark:text-indigo-300">What this does:</p>
          <p className="mt-0.5 text-xs text-muted-foreground">
            Months 1 through {through} will be exempted for {feeStartYear}. The student will only owe tuition starting from {MONTH_NAMES[m - 1]} {feeStartYear}.
          </p>
        </div>
      </div>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={applying}>
          Cancel
        </Button>
        <Button type="button" onClick={apply} disabled={applying} className="sm:flex-[2]">
          {applying ? 'Applying...' : 'Apply Start Month'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
