'use client'

import { Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { AlertTriangle, Calendar, CheckCircle2, Clock, CreditCard, Eye, Wallet } from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { Button } from '@/components/ui/button'
import { PageState } from '@/components/ui/PageState'
import { ReceiptModal } from '@/components/ui/ReceiptModal'
import { SelectField } from '@/components/ui/select-field'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { ListSkeleton } from '@/components/ui/skeleton'
import { formatDisplayDateIST } from '@/lib/date-utils'
import { formatRupees, MONTH_NAMES } from '@/lib/fee-format'
import { isPaidLikePaymentStatus, isPendingPaymentStatus } from '@/lib/payment-status'
import { paymentMethodLabel, paymentTitleOf, receiptFor, type PaymentRow } from '@/lib/payments-common'
import { computeStudentDues, type MonthDueState, type StudentDuesSummary } from '@/lib/tuition-dues'
import { loadFeeSchedule, type FeeSchedule } from '@/lib/fee-schedule'
import { getISTDateParts } from '@/lib/date-utils'
import { clearPendingUpi, getPendingUpi, type PendingUpiTarget } from '@/lib/upi-accounts'
import { cn } from '@/lib/utils'
import type { ReceiptData } from '@/lib/receipt'
import { PayChooserSheet } from '@/components/payments/PayChooserSheet'
import { PaymentConfirmationSheet } from '@/components/payments/PaymentConfirmationSheet'
import { ReadOnlyNotice } from '@/components/payments/ReadOnlyNotice'
import { ShowMoreButton } from '@/components/payments/ShowMoreButton'
import { useWindowed } from '@/components/payments/use-windowed'

interface LinkedStudent {
  id: string
  full_name: string | null
  email: string
  created_at: string | null
}

type PayTarget = PendingUpiTarget

const pm = (m: MonthDueState<PaymentRow>) => ({ month: m.month, year: m.year, amountPaise: m.amountPaise })

const monthTarget = (m: MonthDueState<PaymentRow>): PayTarget => ({
  paymentId: m.paymentRecord?.id ?? null,
  month: m.month,
  year: m.year,
  amountPaise: m.amountPaise,
  label: `Tuition Fee - ${m.monthName} ${m.year}`,
  monthsList: [pm(m)],
})

function totalOutstandingTarget(dues: StudentDuesSummary<PaymentRow>): PayTarget | null {
  if (dues.unpaidMonths.length === 0) return null
  return {
    amountPaise: dues.totalDuePaise,
    label: `Total Outstanding (${dues.unpaidMonths.length} Months)`,
    monthsList: dues.unpaidMonths.map(pm),
    month: dues.oldestUnpaidMonth?.month ?? null,
    year: dues.oldestUnpaidMonth?.year ?? null,
  }
}

function backDuesTarget(dues: StudentDuesSummary<PaymentRow>): PayTarget | null {
  const pastMonths = dues.unpaidMonths.filter((m) => m.status === 'overdue')
  if (pastMonths.length === 0) return null
  return {
    amountPaise: dues.previousDuesPaise,
    label: `Past Back Dues (${pastMonths.length} Months)`,
    monthsList: pastMonths.map(pm),
    month: pastMonths[0].month,
    year: pastMonths[0].year,
  }
}

/** Route `/parent/payments?pay=<id>`: `useSearchParams` needs a Suspense boundary. */
export default function ParentPaymentsPage() {
  return (
    <Suspense fallback={<PageState isLoading loadingMessage="Loading fee status..." />}>
      <ParentPaymentsInner />
    </Suspense>
  )
}

function ParentPaymentsInner() {
  const supabase = useMemo(() => createClient(), [])
  const searchParams = useSearchParams()
  const payId = searchParams.get('pay') ?? searchParams.get('payId')

  const [students, setStudents] = useState<LinkedStudent[]>([])
  const [selectedStudent, setSelectedStudent] = useState<string | null>(null)
  const [payments, setPayments] = useState<PaymentRow[]>([])
  const [feeSchedule, setFeeSchedule] = useState<{ studentId: string; value: FeeSchedule | null } | null>(null)
  const paymentsRequest = useRef(0)
  const [loadedFor, setLoadedFor] = useState<string | null>(null)
  const [paymentsFromCache, setPaymentsFromCache] = useState(false)
  const [loading, setLoading] = useState(true)
  const [studentsError, setStudentsError] = useState<string | null>(null)
  const [paymentsError, setPaymentsError] = useState<string | null>(null)
  const [parentId, setParentId] = useState<string | null>(null)
  const [chooserOpen, setChooserOpen] = useState(false)
  const [payTarget, setPayTarget] = useState<PayTarget | null>(null)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)
  const currentYear = getISTDateParts().year

  const loadStudents = useCallback(async () => {
    setStudentsError(null)
    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) return
      setParentId(user.id)
      const cacheKey = `offline:parent-students:${user.id}`
      const cached = await readOfflineCache<LinkedStudent[]>(cacheKey)
      if (cached && cached.length > 0) {
        setStudents(cached)
        setSelectedStudent((prev) => prev ?? cached[0].id)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }

      const { data: links, error: linkErr } = await supabase.from('parent_student').select('student_id').eq('parent_id', user.id)
      if (linkErr) throw new Error(linkErr.message)
      if (!links || links.length === 0) {
        setStudents([])
        return
      }
      const studentIds = links.map((l: { student_id: string }) => l.student_id)
      const { data: profiles, error: profErr } = await supabase.from('profiles').select('*').in('id', studentIds)
      if (profErr) throw new Error(profErr.message)
      if (profiles) {
        const list = profiles as LinkedStudent[]
        setStudents(list)
        setSelectedStudent((prev) => (prev && list.some((s) => s.id === prev) ? prev : list[0]?.id ?? null))
        await writeOfflineCache(cacheKey, list, 30 * 60 * 1000)
      }
    } catch (error) {
      console.error('Error loading students:', error)
      setStudentsError(error instanceof Error ? error.message : 'Failed to load students')
    } finally {
      setLoading(false)
    }
  }, [supabase])

  const loadPayments = useCallback(async () => {
    if (!selectedStudent) return
    const request = ++paymentsRequest.current
    setPaymentsError(null)
    const sid = selectedStudent
    const cacheKey = parentId ? `offline:parent-payments:${parentId}:${sid}` : null
    if (cacheKey) {
      const cached = await readOfflineCache<PaymentRow[] | { payments: PaymentRow[]; schedule: FeeSchedule | null }>(cacheKey)
      if (request !== paymentsRequest.current) return
      if (cached) {
        setPayments(Array.isArray(cached) ? cached : cached.payments)
        setFeeSchedule({ studentId: sid, value: Array.isArray(cached) ? null : cached.schedule })
        setLoadedFor(sid)
        setPaymentsFromCache(true)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }
    }
    const [{ data, error }, schedule] = await Promise.all([
      supabase.from('payments').select('*').eq('student_id', sid).order('created_at', { ascending: false }),
      loadFeeSchedule(supabase, sid),
    ])
    if (request !== paymentsRequest.current) return
    if (error) {
      if (loadedFor !== sid) setPaymentsError(error.message || 'Failed to load payments')
      return
    }
    const next = (data as PaymentRow[]) || []
    setPayments(next)
    setFeeSchedule({ studentId: sid, value: schedule })
    setLoadedFor(sid)
    setPaymentsFromCache(false)
    if (cacheKey) await writeOfflineCache(cacheKey, { payments: next, schedule }, 20 * 60 * 1000)
  }, [parentId, selectedStudent, supabase])

  useEffect(() => {
    void loadStudents()
  }, [loadStudents])
  useEffect(() => {
    if (selectedStudent) void loadPayments()
  }, [selectedStudent, loadPayments])

  const sid = selectedStudent
  // Dues drive the header tiles, the Pay button and the month chooser: until THIS child's payments are in,
  // an empty list would read as "N months pending" and offer months that are already paid.
  const loaded = loadedFor === sid && sid !== null
  const selected = students.find((s) => s.id === sid) ?? null
  const rows = useMemo(() => (loaded ? payments : []), [loaded, payments])
  const schedule = feeSchedule?.studentId === sid ? feeSchedule.value : null
  const dues = useMemo(() => computeStudentDues(selected?.created_at, rows, currentYear, undefined, null, schedule), [selected?.created_at, rows, currentYear, schedule])
  const completed = useMemo(() => rows.filter((p) => isPaidLikePaymentStatus(p.status)), [rows])
  // Years of receipts: page them.
  const history = useWindowed(completed)

  const initiatePayment = useCallback(
    (t: PayTarget) => setPayTarget({ ...t, amountPaise: t.amountPaise > 0 ? t.amountPaise : dues.monthlyFeePaise }),
    [dues.monthlyFeePaise]
  )
  const payForMonthState = (m: MonthDueState<PaymentRow>) => initiatePayment(monthTarget(m))
  const payTotalOutstanding = () => {
    const t = totalOutstandingTarget(dues)
    if (t) initiatePayment(t)
  }
  const payBackDues = () => {
    const t = backDuesTarget(dues)
    if (t) initiatePayment(t)
  }

  // Reopen a UPI payment interrupted while the UPI app was in front.
  useEffect(() => {
    const p = getPendingUpi(sid)
    if (p) initiatePayment(p.target)
  }, [sid])

  // Push notification deep-link tap ('/parent/payments?pay=<id>')
  const autoPaid = useRef<string | null>(null)
  const ownerLookup = useRef<string | null>(null)
  useEffect(() => {
    if (!payId || autoPaid.current === payId || !loaded || paymentsFromCache) return
    const period = /^(\d{4})-(0[1-9]|1[0-2])(?::([\da-f-]{36}))?$/i.exec(payId)
    if (period) {
      const [, y, m, linkedId] = period
      if (linkedId && linkedId !== sid) {
        if (students.some(student => student.id === linkedId)) setSelectedStudent(linkedId)
        return
      }
      autoPaid.current = payId
      const year = Number(y), month = Number(m)
      const state = (year === currentYear ? dues : computeStudentDues(selected?.created_at, payments, year, undefined, null, schedule)).months[month - 1]
      if (state?.canPay) initiatePayment(monthTarget(state))
      return
    }
    const target = payments.find((p) => p.id === payId)
    if (!target) {
      // A reminder for the other child: find its owner, switch the selection to them and let this effect run
      // again once that child's payments load.
      if (ownerLookup.current === payId) return
      ownerLookup.current = payId
      void (async () => {
        try {
          const { data: row } = await supabase.from('payments').select('student_id').eq('id', payId).maybeSingle()
          const owner = (row as { student_id?: string } | null)?.student_id
          if (owner && owner !== sid && students.some((s) => s.id === owner)) setSelectedStudent(owner)
        } catch {
          /* ignore */
        }
      })()
      return
    }
    autoPaid.current = payId
    if (isPendingPaymentStatus(target.status)) {
      const d = new Date()
      initiatePayment({
        paymentId: target.id,
        month: target.month ? target.month : d.getMonth() + 1,
        year: target.year ? target.year : d.getFullYear(),
        amountPaise: target.amount,
        label: paymentTitleOf(target),
      })
    } else {
      toast.success('This fee is already cleared. Thank you!')
    }
  }, [payId, loaded, paymentsFromCache, payments, sid, students, supabase, initiatePayment, currentYear, dues, schedule, selected?.created_at])

  const studentName = selected?.full_name || 'Student'
  const showReceipt = (p: PaymentRow) => {
    try {
      setReceipt(receiptFor(p, { studentName, studentEmail: selected?.email, payerName: 'Parent / Guardian' }))
    } catch {
      toast.error('Could not display receipt. Please try again.')
    }
  }

  const due = dues.totalDuePaise > 0
  const curStatus = dues.currentMonthState?.status
  const curPaid = curStatus === 'paid'

  const statTile = (label: string, value: string, sub: string, color: string, icon: React.ReactNode) => (
    <div className="flex items-center gap-3 rounded-2xl border border-border bg-card p-4 text-card-foreground">
      <span className={cn('flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-muted', color)}>{icon}</span>
      <div className="min-w-0">
        <p className="text-xs text-muted-foreground">{label}</p>
        <p className={cn('truncate text-lg font-extrabold', color)}>{value}</p>
        <p className="text-xs text-muted-foreground">{sub}</p>
      </div>
    </div>
  )

  const row = (key: string, cls: string, children: React.ReactNode) => (
    <div key={key} className={cn('flex items-center gap-4 rounded-2xl border p-4', cls)}>
      {children}
    </div>
  )

  return (
    <div className="space-y-4">
      <div className="flex items-center gap-4">
        <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-amber-500/15">
          <CreditCard className="h-6 w-6 text-amber-500" aria-hidden="true" />
        </span>
        <div className="min-w-0 flex-1">
          <h1 className="text-2xl font-bold">Student Fee Status</h1>
          <p className="text-xs text-muted-foreground">Track monthly tuition dues, receipts, and pay anytime</p>
        </div>
        {loaded && (
          <Button type="button" size="sm" className="rounded-full px-4" onClick={() => setChooserOpen(true)}>
            <Wallet className="h-3.5 w-3.5" /> {due ? 'Pay Fees' : 'Pay Advance'}
          </Button>
        )}
      </div>

      {students.length > 1 &&
        (students.length <= 3 ? (
          <div className="flex gap-1 rounded-xl bg-muted p-1" role="tablist" aria-label="Select student">
            {students.map((s) => (
              <button
                key={s.id}
                type="button"
                role="tab"
                aria-selected={sid === s.id}
                onClick={() => setSelectedStudent(s.id)}
                className={cn('flex-1 truncate rounded-lg px-2 py-2 text-sm transition', sid === s.id ? 'bg-card font-bold shadow-sm' : 'font-medium text-muted-foreground')}
              >
                {s.full_name || s.email}
              </button>
            ))}
          </div>
        ) : (
          <SelectField aria-label="Select student" value={sid ?? ''} onChange={(e) => setSelectedStudent(e.target.value)}>
            {students.map((s) => (
              <option key={s.id} value={s.id}>
                {s.full_name || s.email}
              </option>
            ))}
          </SelectField>
        ))}

      {loading && students.length === 0 ? (
        <PageState isLoading loadingMessage="Loading linked students..." />
      ) : studentsError && students.length === 0 ? (
        <PageState isError error={studentsError} onRetry={() => void loadStudents()} />
      ) : sid === null ? (
        <div className="py-16 text-center">
          <Eye className="mx-auto mb-4 h-12 w-12 text-muted-foreground" aria-hidden="true" />
          <h2 className="text-xl font-bold">No Students Linked</h2>
          <p className="text-muted-foreground">Contact the administrator to link your account.</p>
        </div>
      ) : paymentsError && !loaded ? (
        <PageState isError error={paymentsError} onRetry={() => void loadPayments()} />
      ) : !loaded ? (
        <ListSkeleton />
      ) : (
        <>
          {statTile(
            'Tuition Status',
            due ? 'Fee Due' : 'All Cleared ✓',
            due ? `${dues.unpaidMonths.length} month(s) pending` : 'Up to date',
            due ? 'text-red-500' : 'text-green-500',
            due ? <AlertTriangle className="h-5 w-5" aria-hidden="true" /> : <CheckCircle2 className="h-5 w-5" aria-hidden="true" />
          )}
          <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
            {statTile('Outstanding Due', due ? formatRupees(dues.totalDuePaise) : '₹0 Due', due ? 'Clear previous dues' : 'Zero arrears', due ? 'text-red-500' : 'text-green-500', <Clock className="h-5 w-5" aria-hidden="true" />)}
            {statTile(
              `${MONTH_NAMES[new Date().getMonth()]} Fee`,
              curPaid ? 'Paid ✓' : curStatus === 'verifying' ? 'Review' : formatRupees(dues.currentMonthDuePaise || dues.monthlyFeePaise),
              curPaid ? `Paid by ${paymentMethodLabel(dues.currentMonthState?.paymentRecord?.payment_method)}` : 'Current month fee',
              curPaid ? 'text-green-500' : 'text-indigo-500',
              <Calendar className="h-5 w-5" aria-hidden="true" />
            )}
          </div>

          {/* Outstanding Dues Section */}
          {due ? (
            <div className="space-y-2 pt-2">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h2 className="flex items-center gap-2 text-lg font-bold text-red-600">
                  <Clock className="h-[18px] w-[18px] text-red-500" aria-hidden="true" /> Pending Tuition Dues ({formatRupees(dues.totalDuePaise)})
                </h2>
                {dues.unpaidMonths.length > 1 && (
                  <Button type="button" size="sm" className="rounded-full bg-red-600 px-3 text-white hover:bg-red-700" onClick={payTotalOutstanding}>
                    <Wallet className="h-3 w-3" /> Pay All ({formatRupees(dues.totalDuePaise)})
                  </Button>
                )}
              </div>
              {dues.unpaidMonths.map((m) => {
                const isPast = m.status === 'overdue'
                return row(
                  `${m.year}-${m.month}`,
                  isPast ? 'border-red-500/30 bg-red-500/[0.08] dark:bg-red-500/[0.12]' : 'border-indigo-500/30 bg-indigo-500/[0.08] dark:bg-indigo-500/[0.12]',
                  <>
                    <div className="min-w-0 flex-1">
                      <p className="font-bold">
                        {m.monthName} {m.year} Fee
                      </p>
                      <p className={cn('mt-1 flex items-center gap-1.5 text-sm', isPast ? 'text-red-500' : 'text-muted-foreground')}>
                        <Calendar className="h-3.5 w-3.5 text-muted-foreground" aria-hidden="true" /> {isPast ? 'Past Due' : 'Current Month Fee'}
                      </p>
                    </div>
                    <div className="flex shrink-0 flex-col items-end gap-1.5">
                      <span className={cn('text-lg font-bold', isPast ? 'text-red-500' : 'text-indigo-500')}>{formatRupees(m.amountPaise)}</span>
                      <Button type="button" size="sm" className={cn('text-white', isPast ? 'bg-red-600 hover:bg-red-700' : 'bg-indigo-600 hover:bg-indigo-700')} onClick={() => payForMonthState(m)}>
                        <Wallet className="h-3.5 w-3.5" /> Pay Now
                      </Button>
                      {isPast && <StatusBadge status="Past Due" variant="error" />}
                    </div>
                  </>
                )
              })}
            </div>
          ) : (
            <div className="pt-2">
              {row(
                'cleared',
                'border-emerald-300 bg-emerald-50 dark:bg-emerald-500/[0.12]',
                <>
                  <CheckCircle2 className="h-[22px] w-[22px] shrink-0 text-emerald-600" aria-hidden="true" />
                  <div className="min-w-0 flex-1">
                    <p className="font-bold text-emerald-700">All Dues Cleared</p>
                    <p className="text-sm text-muted-foreground">Tuition fees are completely paid up to date. You can pay upcoming months in advance.</p>
                  </div>
                  <Button type="button" size="sm" variant="outline" onClick={() => setChooserOpen(true)}>
                    Pay Advance
                  </Button>
                </>
              )}
            </div>
          )}

          {/* Payment History */}
          <div className="space-y-2">
            <h2 className="flex items-center gap-2 pt-2 text-lg font-bold">
              <CheckCircle2 className="h-[18px] w-[18px] text-green-500" aria-hidden="true" /> Payment History & Receipts
            </h2>
            {completed.length > 0 ? (
              <>
                {history.visible.map((p) =>
                  row(
                    p.id,
                    'border-border bg-card shadow-sm',
                    <>
                      <div className="min-w-0 flex-1">
                        <p className="font-bold">{paymentTitleOf(p)}</p>
                        {p.paid_at && (
                          <p className="mt-1 flex items-center gap-1.5 text-sm text-muted-foreground">
                            <Calendar className="h-3.5 w-3.5" aria-hidden="true" /> Paid on {formatDisplayDateIST(p.paid_at)} · {paymentMethodLabel(p.payment_method)}
                          </p>
                        )}
                      </div>
                      <div className="flex shrink-0 flex-col items-end gap-1.5">
                        <StatusBadge status="Fee Cleared ✓" variant="success" />
                        <Button type="button" size="sm" variant="outline" onClick={() => showReceipt(p)}>
                          Receipt
                        </Button>
                      </div>
                    </>
                  )
                )}
                <ShowMoreButton remaining={history.remaining} pageSize={history.pageSize} onClick={history.showMore} />
              </>
            ) : (
              <div className="rounded-2xl border border-border bg-card p-12 text-center">
                <CreditCard className="mx-auto mb-3 h-7 w-7 text-muted-foreground" aria-hidden="true" />
                <p className="font-semibold">No past payment records</p>
              </div>
            )}
          </div>

          <ReadOnlyNotice text="Tuition fees can be paid securely via UPI (GPay, PhonePe, Paytm, or QR) with instant receipt generation." />
        </>
      )}

      <PayChooserSheet open={chooserOpen} onOpenChange={setChooserOpen} title="Select Tuition Period" dues={dues} onPayTotalOutstanding={payTotalOutstanding} onPayBackDues={payBackDues} onPayMonth={payForMonthState} />
      <PaymentConfirmationSheet
        open={payTarget !== null}
        onClose={() => {
          clearPendingUpi()
          setPayTarget(null)
        }}
        paymentId={payTarget?.paymentId}
        studentId={sid}
        month={payTarget?.month}
        year={payTarget?.year}
        monthsList={payTarget?.monthsList}
        installmentsAllowed={schedule?.rules?.installments_allowed}
        paymentLabel={payTarget?.label || 'Tuition Fee'}
        dueAmountPaise={payTarget?.amountPaise ?? 0}
        studentLabel={studentName}
        onSaved={() => void loadPayments()}
      />
      <ReceiptModal receipt={receipt} open={receipt !== null} onOpenChange={(o) => !o && setReceipt(null)} />
    </div>
  )
}
