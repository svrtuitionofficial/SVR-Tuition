'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { ArrowRight, Calendar, CheckCircle2, CreditCard, History, Lock, Receipt, Wallet } from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { Button } from '@/components/ui/button'
import { PageState } from '@/components/ui/PageState'
import { ReceiptModal } from '@/components/ui/ReceiptModal'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { formatRupees, MONTH_NAMES } from '@/lib/fee-format'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, isPendingPaymentStatus, normalizePaymentStatus } from '@/lib/payment-status'
import { historyDate, paymentLabelOf, receiptFor, type PaymentRow } from '@/lib/payments-common'
import { computeStudentDues, type MonthDueState } from '@/lib/tuition-dues'
import { loadFeeSchedule, type FeeSchedule } from '@/lib/fee-schedule'
import { getISTDateParts } from '@/lib/date-utils'
import { clearPendingUpi, getPendingUpi, type PendingUpiTarget } from '@/lib/upi-accounts'
import { cn } from '@/lib/utils'
import type { ReceiptData } from '@/lib/receipt'
import { FeeTrackerCard } from '@/components/payments/FeeTrackerCard'
import { PayChooserSheet } from '@/components/payments/PayChooserSheet'
import { PaymentConfirmationSheet } from '@/components/payments/PaymentConfirmationSheet'

interface StudentInfo {
  id: string
  full_name: string | null
  created_at: string | null
  role?: string | null
  is_suspended?: boolean | null
  is_payment_locked?: boolean | null
}

interface CachePayload {
  payments: PaymentRow[]
  studentInfo: StudentInfo | null
  schedule?: FeeSchedule | null
}

const STATUS_VARIANT: Record<string, 'success' | 'warning' | 'error' | 'neutral'> = { paid: 'success', pending: 'warning', failed: 'error', refunded: 'neutral' }

/** Why the account is restricted on the Fee Status page, or null when it is not. */
function paymentRestriction(p: StudentInfo | null): string | null {
  if (!p || p.role === 'admin') return null
  if (p.is_suspended) return 'Your account is currently suspended. Chat and downloads stay locked until it is restored.'
  if (p.is_payment_locked) return 'Chat and downloads are locked until your pending fees are cleared. Pay below and they unlock once the payment is verified.'
  return null
}

/** Route `/student/payments?pay=<id>`, header "Fee Status". */
export default function StudentPaymentsPage() {
  const supabase = useMemo(() => createClient(), [])
  const searchParams = useSearchParams()
  const payId = searchParams.get('pay') ?? searchParams.get('payId')

  const [payments, setPayments] = useState<PaymentRow[]>([])
  const [studentInfo, setStudentInfo] = useState<StudentInfo | null>(null)
  const [schedule, setSchedule] = useState<FeeSchedule | null>(null)
  const [uid, setUid] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState<string | null>(null)
  const [fromCache, setFromCache] = useState(false)
  const [hasData, setHasData] = useState(false)
  const currentYear = getISTDateParts().year
  const [yearFilter, setYearFilter] = useState(String(currentYear))
  const [chooserOpen, setChooserOpen] = useState(false)
  const [payTarget, setPayTarget] = useState<PendingUpiTarget | null>(null)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)
  const autoPaid = useRef<string | null>(null)

  const loadPayments = useCallback(async () => {
    setLoading(true)
    setLoadError(null)
    let hasCached = false

    // Auth with offline fallback
    let userId: string | null = null
    try {
      const { data: { user } } = await supabase.auth.getUser()
      userId = user?.id ?? null
      if (userId && typeof localStorage !== 'undefined') localStorage.setItem('svr:last-user-id', userId)
    } catch {
      /* offline */
    }
    if (!userId && typeof localStorage !== 'undefined') userId = localStorage.getItem('svr:last-user-id')
    if (!userId) {
      setLoading(false)
      return
    }
    setUid(userId)

    const cacheKey = `offline:student-payments:${userId}`
    const cached = await readOfflineCache<CachePayload>(cacheKey)
    if (cached) {
      hasCached = true
      setPayments(cached.payments || [])
      setStudentInfo(cached.studentInfo || null)
      setSchedule(cached.schedule ?? null)
      setFromCache(true)
      setHasData(true)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) return
    }

    let student: StudentInfo | null = null
    try {
      const { data: profile } = await supabase.from('profiles').select('id, full_name, created_at, role, is_suspended, is_payment_locked').eq('id', userId).maybeSingle()
      student = (profile as StudentInfo | null) ?? null
    } catch {
      student = null
    }

    const [{ data, error }, nextSchedule] = await Promise.all([
      supabase.from('payments').select('*').eq('student_id', userId).order('created_at', { ascending: false }),
      loadFeeSchedule(supabase, userId),
    ])
    if (error) {
      if (!hasCached) {
        setLoadError('Failed to load payments')
        toast.error('Failed to load payments')
      }
      setLoading(false)
      return
    }

    const nextPayments = (data as PaymentRow[]) || []
    setPayments(nextPayments)
    setSchedule(nextSchedule)
    if (student) setStudentInfo(student)
    setFromCache(false)
    setHasData(true)
    await writeOfflineCache(cacheKey, { payments: nextPayments, studentInfo: student, schedule: nextSchedule }, 7 * 24 * 60 * 60 * 1000)
    setLoading(false)
  }, [supabase])

  useEffect(() => {
    void loadPayments()
  }, [loadPayments])
  useOnlineSync(loadPayments)

  const createdAt = studentInfo?.created_at ?? null
  // `dues` is always the current year: the hero balance, the three tiles and the pay chooser talk about
  // "this month", so tapping a previous-year pill must not repoint them at last year's months.
  const dues = useMemo(() => computeStudentDues(createdAt, payments, currentYear, undefined, null, schedule), [createdAt, payments, currentYear, schedule])
  // The 12-month grid and the history list are the only things the year pill drives.
  const yearDues = useMemo(() => {
    const y = Number.parseInt(yearFilter, 10) || currentYear
    return y === currentYear ? dues : computeStudentDues(createdAt, payments, y, undefined, null, schedule)
  }, [dues, createdAt, payments, yearFilter, currentYear, schedule])
  const filteredHistory = useMemo(() => payments.filter((p) => String(p.year) === yearFilter), [payments, yearFilter])
  const studentLabel = studentInfo?.full_name || 'Student'

  // Open direct payment modal
  const initiatePayment = useCallback(
    (target: PendingUpiTarget) => {
      // A pending record stored with amount 0 leaves the modal with nothing payable and no field to set it.
      setPayTarget({ ...target, amountPaise: target.amountPaise > 0 ? target.amountPaise : dues.monthlyFeePaise })
    },
    [dues.monthlyFeePaise]
  )

  const payForMonthState = useCallback((m: MonthDueState<PaymentRow>) =>
    initiatePayment({
      paymentId: m.paymentRecord?.id ?? null,
      month: m.month,
      year: m.year,
      amountPaise: m.amountPaise,
      label: `Tuition Fee - ${m.monthName} ${m.year}`,
      monthsList: [{ month: m.month, year: m.year, amountPaise: m.amountPaise }],
    }), [initiatePayment])

  function payTotalOutstanding() {
    if (dues.unpaidMonths.length === 0) return
    initiatePayment({
      amountPaise: dues.totalDuePaise,
      label: `Total Outstanding (${dues.unpaidMonths.length} Months)`,
      monthsList: dues.unpaidMonths.map((m) => ({ month: m.month, year: m.year, amountPaise: m.amountPaise })),
      month: dues.oldestUnpaidMonth?.month ?? null,
      year: dues.oldestUnpaidMonth?.year ?? null,
    })
  }

  function payBackDues() {
    const pastMonths = dues.unpaidMonths.filter((m) => m.status === 'overdue')
    if (pastMonths.length === 0) return
    initiatePayment({
      amountPaise: dues.previousDuesPaise,
      label: `Past Back Dues (${pastMonths.length} Months)`,
      monthsList: pastMonths.map((m) => ({ month: m.month, year: m.year, amountPaise: m.amountPaise })),
      month: pastMonths[0].month,
      year: pastMonths[0].year,
    })
  }

  const payPending = useCallback(
    (p: PaymentRow) => {
      const d = new Date()
      initiatePayment({
        paymentId: p.id,
        month: p.month ? p.month : d.getMonth() + 1,
        year: p.year ? p.year : d.getFullYear(),
        amountPaise: p.amount,
        label: paymentLabelOf(p),
      })
    },
    [initiatePayment]
  )

  // Reopen a UPI payment interrupted while the UPI app was in front.
  useEffect(() => {
    if (!uid) return
    const p = getPendingUpi(uid)
    if (p) initiatePayment(p.target)
  }, [uid])

  // Push notification deep-link tap ('/student/payments?pay=<id>')
  useEffect(() => {
    if (!payId || autoPaid.current === payId || !hasData || fromCache) return
    autoPaid.current = payId
    const period = /^(\d{4})-(0[1-9]|1[0-2])$/.exec(payId)
    if (period) {
      const year = Number(period[1]), month = Number(period[2])
      const state = (year === currentYear ? dues : computeStudentDues(createdAt, payments, year, undefined, null, schedule)).months[month - 1]
      setYearFilter(String(year))
      if (state?.canPay) payForMonthState(state)
      return
    }
    const target = payments.find((p) => p.id === payId)
    if (target && isPendingPaymentStatus(target.status)) payPending(target)
    else if (target) toast.success('This fee is already cleared. Thank you!')
  }, [payId, hasData, fromCache, payments, payPending, createdAt, currentYear, dues, payForMonthState, schedule])

  const showReceipt = (p: PaymentRow) => setReceipt(receiptFor(p, { studentName: studentLabel }))
  const openChooser = () => setChooserOpen(true)

  const currentState = dues.currentMonthState
  const hasDue = dues.totalDuePaise > 0
  const restriction = paymentRestriction(studentInfo)

  const tile = (label: string, icon: React.ReactNode, value: string, valueClass: string, sub: string, onClick?: () => void) => {
    const inner = (
      <>
        <div className="flex items-center justify-between gap-2">
          <span className="truncate text-[11px] font-semibold text-muted-foreground">{label}</span>
          {icon}
        </div>
        <p className={cn('mt-0.5 truncate text-base font-extrabold', valueClass)}>{value}</p>
        <p className="text-[10px] text-muted-foreground">{sub}</p>
      </>
    )
    const cls = 'w-full rounded-2xl border border-border bg-card p-4 text-left text-card-foreground'
    return onClick ? (
      <button type="button" className={cn(cls, 'transition hover:brightness-[0.98]')} onClick={onClick}>
        {inner}
      </button>
    ) : (
      <div className={cls}>{inner}</div>
    )
  }
  const iconCircle = (bg: string, icon: React.ReactNode) => <span className={cn('flex h-6 w-6 shrink-0 items-center justify-center rounded-full', bg)}>{icon}</span>

  const payButton = (size: 'hero' | 'header') =>
    hasDue ? (
      <Button type="button" size="sm" className="rounded-full bg-rose-600 px-4 text-white hover:bg-rose-700" onClick={openChooser}>
        {size === 'header' ? <CreditCard className="h-3.5 w-3.5" /> : null}
        Pay Fees
        {size === 'hero' ? <ArrowRight className="h-3.5 w-3.5" /> : null}
      </Button>
    ) : (
      <Button type="button" size="sm" variant="outline" className="rounded-full px-4" onClick={openChooser}>
        {size === 'header' ? <Wallet className="h-3.5 w-3.5" /> : null}
        Pay Advance
      </Button>
    )

  return (
    <div className="mx-auto max-w-xl space-y-4 pb-16">
      {/* Say why chat/downloads are locked; the Pay buttons below are the way out. */}
      {restriction && (
        <div className="flex items-start gap-2 rounded-2xl border border-amber-200 bg-amber-50 p-4 dark:border-amber-500/35 dark:bg-amber-500/10">
          <Lock className="mt-0.5 h-4 w-4 shrink-0 text-amber-600" aria-hidden="true" />
          <div className="text-amber-800 dark:text-amber-300">
            <p className="text-sm font-extrabold">Account restricted</p>
            <p className="text-xs">{restriction}</p>
          </div>
        </div>
      )}

      <div className="flex flex-wrap items-center justify-between gap-2">
        <h1 className="text-[22px] font-extrabold">Fee Status</h1>
        {payButton('header')}
      </div>

      {loading && !hasData ? (
        <PageState isLoading loadingMessage="Loading fee & payment records..." />
      ) : loadError && !hasData ? (
        <PageState isError error={loadError} onRetry={() => void loadPayments()} />
      ) : (
        <>
          {/* Outstanding Balance Hero Card */}
          <div
            className={cn(
              'rounded-3xl border p-4',
              hasDue ? 'border-rose-200 bg-rose-50 dark:border-rose-500/30 dark:bg-rose-500/[0.08]' : 'border-emerald-200 bg-emerald-50 dark:border-emerald-500/30 dark:bg-emerald-500/[0.08]'
            )}
          >
            <span
              className={cn(
                'inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-bold tracking-wide',
                hasDue ? 'bg-rose-100 text-rose-700 dark:bg-rose-500/20 dark:text-rose-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300'
              )}
            >
              {hasDue ? <span className="h-1.5 w-1.5 rounded-full bg-rose-600" aria-hidden="true" /> : <CheckCircle2 className="h-[13px] w-[13px] text-emerald-600" aria-hidden="true" />}
              {hasDue ? `${dues.unpaidMonths.length} ${dues.unpaidMonths.length === 1 ? 'Month' : 'Months'} Pending` : 'All Fees Cleared'}
            </span>
            <div className="mt-1 flex items-center gap-3">
              <div className="min-w-0 flex-1">
                <p className="text-[10px] font-bold tracking-[0.08em] text-muted-foreground">{hasDue ? 'TOTAL OUTSTANDING' : 'BALANCE DUE'}</p>
                <p className={cn('truncate text-[26px] font-black tracking-tight', hasDue ? 'text-rose-700 dark:text-rose-300' : 'text-emerald-700 dark:text-emerald-300')}>
                  {hasDue ? formatRupees(dues.totalDuePaise) : '₹0'}
                </p>
              </div>
              {payButton('hero')}
            </div>
          </div>

          {/* Quick 3-Stat Overview */}
          <div className="grid grid-cols-1 gap-2 sm:grid-cols-3">
            {tile(
              'Back Dues',
              iconCircle('bg-rose-100 dark:bg-rose-500/15', <History className="h-3 w-3 text-rose-600" aria-hidden="true" />),
              formatRupees(dues.previousDuesPaise),
              dues.previousDuesPaise > 0 ? 'text-rose-600' : 'text-emerald-600',
              'Past months',
              () => (dues.previousDuesPaise > 0 ? payBackDues() : toast.info('No past back dues pending.'))
            )}
            {tile(
              `${MONTH_NAMES[new Date().getMonth()].slice(0, 3)} Fee`,
              iconCircle('bg-indigo-100 dark:bg-indigo-500/15', <Calendar className="h-3 w-3 text-indigo-600" aria-hidden="true" />),
              currentState?.status === 'paid' ? 'Paid ✓' : currentState?.status === 'verifying' ? 'Review' : formatRupees(dues.currentMonthDuePaise || dues.monthlyFeePaise),
              currentState?.status === 'paid' ? 'text-emerald-600' : 'text-indigo-600',
              'Current month',
              () => {
                if (currentState?.canPay) payForMonthState(currentState)
                else if (currentState?.status === 'paid') toast.info('Current month fee is already paid.')
                else if (currentState?.status === 'verifying') toast.info('Payment submitted and currently awaiting verification.')
              }
            )}
            {tile(
              'Monthly Fee',
              iconCircle('bg-slate-100 dark:bg-white/[0.06]', <Wallet className="h-3 w-3 text-muted-foreground" aria-hidden="true" />),
              formatRupees(dues.monthlyFeePaise),
              'text-foreground',
              'Tuition rate'
            )}
          </div>

          {/* 12-Month Interactive Grid with Integrated Year Switcher */}
          <FeeTrackerCard dues={yearDues} yearFilter={yearFilter} onYearChanged={setYearFilter} onShowReceipt={showReceipt} onPayMonth={payForMonthState} />

          {/* Payment History */}
          <div className="rounded-2xl border border-border bg-card p-4 text-card-foreground">
            <div className="flex items-center justify-between gap-2">
              <h2 className="font-bold">Payment History & Receipts</h2>
              <StatusBadge status={`${filteredHistory.length} records`} />
            </div>
            {filteredHistory.length === 0 ? (
              <div className="py-8 text-center">
                <Receipt className="mx-auto h-7 w-7 text-muted-foreground" aria-hidden="true" />
                <p className="mt-2 text-sm font-semibold">No payment records for {yearFilter}</p>
              </div>
            ) : (
              filteredHistory.map((p, i) => (
                <div key={p.id} className={cn('flex items-center gap-4 py-4', i < filteredHistory.length - 1 && 'border-b border-border')}>
                  <div className="min-w-0 flex-1">
                    <p className="font-bold">{paymentLabelOf(p)}</p>
                    <p className="text-sm text-muted-foreground">{historyDate(p.created_at)}</p>
                    <div className="mt-1 flex flex-wrap items-center gap-2">
                      {isPaidLikePaymentStatus(p.status) ? (
                        <StatusBadge status="Fee Cleared ✓" variant="success" />
                      ) : (
                        <>
                          <span className="text-lg font-extrabold text-rose-600">{formatRupees(p.amount)}</span>
                          <StatusBadge status={formatPaymentStatusLabel(p.status)} variant={STATUS_VARIANT[normalizePaymentStatus(p.status) ?? ''] ?? 'neutral'} />
                        </>
                      )}
                    </div>
                  </div>
                  {isPaidLikePaymentStatus(p.status) ? (
                    <Button type="button" size="sm" variant="outline" className="rounded-full" onClick={() => showReceipt(p)}>
                      <Receipt className="h-3.5 w-3.5" /> Receipt
                    </Button>
                  ) : (
                    <Button type="button" size="sm" className="rounded-full bg-amber-600 text-white hover:bg-amber-700" onClick={() => payPending(p)}>
                      Pay
                    </Button>
                  )}
                </div>
              ))
            )}
          </div>
        </>
      )}

      <PayChooserSheet open={chooserOpen} onOpenChange={setChooserOpen} title="Choose Fee Period" dues={dues} onPayTotalOutstanding={payTotalOutstanding} onPayBackDues={payBackDues} onPayMonth={payForMonthState} />
      <PaymentConfirmationSheet
        open={payTarget !== null}
        onClose={() => {
          clearPendingUpi()
          setPayTarget(null)
        }}
        paymentId={payTarget?.paymentId}
        studentId={uid}
        month={payTarget?.month}
        year={payTarget?.year}
        monthsList={payTarget?.monthsList}
        installmentsAllowed={schedule?.rules?.installments_allowed}
        paymentLabel={payTarget?.label || 'Tuition Fee'}
        dueAmountPaise={payTarget?.amountPaise ?? 0}
        studentLabel={studentLabel}
        onSaved={() => void loadPayments()}
      />
      <ReceiptModal receipt={receipt} open={receipt !== null} onOpenChange={(o) => !o && setReceipt(null)} />
    </div>
  )
}
