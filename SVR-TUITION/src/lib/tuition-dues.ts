/**
 * Tuition dues schedule (port of the Flutter app's lib/tuition_dues.dart / RN lib/tuition-dues.ts).
 * Pure: takes raw `payments` rows (snake_case) and the student's join date, returns the 12-month state
 * grid plus the aggregates the fee screens show. Amounts are PAISE ints.
 */
import { isPaidLikePaymentStatus, isPendingPaymentStatus } from '@/lib/payment-status'
import { MONTH_NAMES } from '@/lib/fee-format'
import { getISTDateParts } from '@/lib/date-utils'
import { lateFee, priceFee, type FeeBreakdown, type FeeSchedule } from '@/lib/fee-schedule'

/** The columns a payment row must expose for dues maths. Any extra keys are carried through untouched. */
export type DuesPaymentRow = {
  amount?: number | null
  status?: string | null
  month?: number | null
  year?: number | null
  waived_at?: string | null
  waived_by?: string | null
  description?: string | null
  notes?: string | null
  proof_url?: string | null
  transaction_id?: string | null
}

export type MonthStatus =
  | 'not_enrolled' // Month before student joined (no fee required, no symbol)
  | 'exempt' // Month explicitly exempted / waived by admin (no symbol, ₹0 due)
  | 'paid' // Fee has been paid and verified
  | 'verifying' // Payment submitted (UTR/screenshot), awaiting admin approval
  | 'overdue' // Past active month with unpaid dues
  | 'due' // Current calendar month, unpaid
  | 'upcoming' // Future calendar month, available for advance payment

export interface MonthDueState<P extends DuesPaymentRow = DuesPaymentRow> {
  month: number // 1-12
  year: number
  monthName: string
  shortMonthName: string
  status: MonthStatus
  amountPaise: number
  paymentRecord: P | null
  canPay: boolean
  label: string
  breakdown?: FeeBreakdown
}

export interface StudentDuesSummary<P extends DuesPaymentRow = DuesPaymentRow> {
  months: MonthDueState<P>[]
  monthlyFeePaise: number
  totalPaidPaise: number
  thisYearPaidPaise: number
  previousDuesPaise: number
  currentMonthDuePaise: number
  totalDuePaise: number
  oldestUnpaidMonth: MonthDueState<P> | null
  currentMonthState: MonthDueState<P> | null
  nextMonthState: MonthDueState<P> | null
  unpaidMonths: MonthDueState<P>[]
  advanceMonths: MonthDueState<P>[]
  availableYears: number[]
}

export const DEFAULT_MONTHLY_FEE_PAISE = 100000 // ₹1,000

const amountOf = (p: DuesPaymentRow): number => (typeof p.amount === 'number' ? p.amount : 0)
const truthy = (v: unknown): boolean => v !== null && v !== undefined && v !== '' && v !== false && v !== 0

export function isExemptPaymentRecord(p?: DuesPaymentRow | null): boolean {
  if (!p) return false
  if (truthy(p.waived_at) || truthy(p.waived_by)) return true
  const desc = (p.description || '').toLowerCase()
  const notes = (p.notes || '').toLowerCase()
  if (desc.includes('waiv') || desc.includes('exempt') || notes.includes('waiv') || notes.includes('exempt')) return true
  if (isPaidLikePaymentStatus(p.status) && amountOf(p) === 0) return true
  return false
}

/**
 * Computes a student's real tuition dues schedule for a given year.
 * Handles:
 * - Past dues (months enrolled in the past without a payment)
 * - Current month due
 * - Advance payments for upcoming months
 * - Pre-admission months (not enrolled)
 * - Admin waived / exempted months (exempt)
 *
 * `payments` must be newest first (the monthly fee is read off the first non-exempt paid row).
 */
export function computeStudentDues<P extends DuesPaymentRow>(
  studentCreatedAt: string | null | undefined,
  payments: P[],
  targetYear: number,
  customFeePaise?: number,
  feeStart?: { month: number; year: number } | null,
  schedule?: FeeSchedule | null
): StudentDuesSummary<P> {
  const now = getISTDateParts()
  const currentYear = now.year
  const currentMonth = now.month

  // 1. Determine monthly tuition fee:
  // Use customFeePaise if provided, or find the most recent paid payment amount, or default to ₹1,000.
  const paidPayments = payments.filter((p) => isPaidLikePaymentStatus(p.status) && !isExemptPaymentRecord(p))
  const lastPaidRecord = paidPayments.length > 0 ? paidPayments[0] : null
  const legacyFee = customFeePaise ?? (lastPaidRecord && amountOf(lastPaidRecord) !== 0 ? amountOf(lastPaidRecord) : DEFAULT_MONTHLY_FEE_PAISE)
  const currentFee = schedule ? priceFee(schedule, currentYear, currentMonth, legacyFee) : null
  const monthlyFeePaise = currentFee && currentFee.basePaise > 0 ? currentFee.basePaise - currentFee.discountPaise : legacyFee

  // 2. Parse join date / fee start
  let joinYear = targetYear
  let joinMonth = 1
  if (feeStart && feeStart.year && feeStart.month) {
    joinYear = feeStart.year
    joinMonth = feeStart.month
  } else if (studentCreatedAt) {
    const d = new Date(studentCreatedAt)
    if (!Number.isNaN(d.getTime())) {
      const join = getISTDateParts(d)
      joinYear = join.year
      joinMonth = join.month
    }
  }

  // 3. Available years for dropdown
  const paymentYears = payments.map((p) => p.year).filter((y): y is number => typeof y === 'number' && y > 2000)
  const availableYears = [...new Set([currentYear, currentYear - 1, joinYear, ...paymentYears])].sort((a, b) => b - a)

  // 4. Build monthly states
  const months: MonthDueState<P>[] = []
  for (let m = 1; m <= 12; m++) {
    const monthName = MONTH_NAMES[m - 1]
    const shortMonthName = monthName.slice(0, 3).toUpperCase()
    const records = payments.filter((p) => p.year === targetYear && p.month === m)
    const exemptRecord = records.find(isExemptPaymentRecord) ?? null
    const paidRecord = records.find((p) => isPaidLikePaymentStatus(p.status) && !isExemptPaymentRecord(p)) ?? null
    const pendingRecord = records.find((p) => isPendingPaymentStatus(p.status) && !isExemptPaymentRecord(p)) ?? null

    let status: MonthStatus = 'upcoming'
    let paymentRecord: P | null = null
    let amountPaise = monthlyFeePaise
    let canPay = true
    let label = `${monthName} ${targetYear}`
    let breakdown: FeeBreakdown | undefined

    const isBeforeJoin = targetYear < joinYear || (targetYear === joinYear && m < joinMonth)
    const isPastMonth = targetYear < currentYear || (targetYear === currentYear && m < currentMonth)
    const isCurrentMonth = targetYear === currentYear && m === currentMonth
    const isFutureMonth = targetYear > currentYear || (targetYear === currentYear && m > currentMonth)

    const priced = schedule ? priceFee(schedule, targetYear, m, legacyFee) : null
    if (schedule && priced && !exemptRecord && !priced.fallbackBase) {
      const paid = records.filter(record => isPaidLikePaymentStatus(record.status) && !isExemptPaymentRecord(record))
        .reduce((sum, record) => sum + amountOf(record), 0)
      const submitted = records.filter(record => isPendingPaymentStatus(record.status) && !isExemptPaymentRecord(record)
        && (truthy(record.transaction_id) || truthy(record.proof_url)))
      const pending = submitted.reduce((sum, record) => sum + amountOf(record), 0)
      const net = priced.basePaise - priced.discountPaise
      if (net === 0 && paid === 0) {
        status = priced.free ? 'exempt' : 'not_enrolled'
        amountPaise = 0
        canPay = false
        label = `${monthName} (${priced.free ? 'No Fee' : 'Not Enrolled'})`
      } else if (paid > 0 && paid >= net) {
        status = 'paid'
        amountPaise = paid
        paymentRecord = paidRecord
        canPay = false
        label = `${monthName} (Paid)`
      } else if (submitted.length > 0 && paid + pending >= net) {
        status = 'verifying'
        amountPaise = pending
        paymentRecord = submitted[0]
        canPay = false
        label = `${monthName} (Verifying)`
      } else if (isBeforeJoin && paid + pending === 0) {
        status = 'not_enrolled'
        amountPaise = 0
        canPay = false
        label = `${monthName} (Not Enrolled)`
      } else {
        status = isPastMonth ? 'overdue' : isCurrentMonth ? 'due' : 'upcoming'
        const late = isFutureMonth ? 0 : lateFee(schedule, targetYear, m, net, now)
        amountPaise = Math.max(0, net + late - paid - pending)
        breakdown = { ...priced, lateFeePaise: late, alreadyPaidPaise: paid + pending }
        canPay = amountPaise > 0
        paymentRecord = pendingRecord
        label = `${monthName} (${paid + pending > 0 ? 'Balance Due' : isPastMonth ? 'Past Due' : isCurrentMonth ? 'This Month' : 'Advance'})`
      }
    } else if (exemptRecord) {
      status = 'exempt'
      paymentRecord = exemptRecord
      amountPaise = 0
      canPay = false
      label = `${monthName} (Exempt)`
    } else if (paidRecord) {
      status = 'paid'
      paymentRecord = paidRecord
      amountPaise = amountOf(paidRecord)
      canPay = false
      label = `${monthName} (Paid)`
    } else if (pendingRecord && (truthy(pendingRecord.proof_url) || truthy(pendingRecord.transaction_id))) {
      status = 'verifying'
      paymentRecord = pendingRecord
      amountPaise = amountOf(pendingRecord) !== 0 ? amountOf(pendingRecord) : monthlyFeePaise
      canPay = false
      label = `${monthName} (Verifying)`
    } else if (isBeforeJoin) {
      status = 'not_enrolled'
      amountPaise = 0
      canPay = false
      label = `${monthName} (Not Enrolled)`
    } else if (isPastMonth) {
      status = 'overdue'
      canPay = true
      label = `${monthName} (Past Due)`
      paymentRecord = pendingRecord
    } else if (isCurrentMonth) {
      status = 'due'
      canPay = true
      label = `${monthName} (This Month)`
      paymentRecord = pendingRecord
    } else if (isFutureMonth) {
      status = 'upcoming'
      canPay = true
      label = `${monthName} (Advance)`
      paymentRecord = pendingRecord
    }

    if (schedule && !breakdown && (status === 'overdue' || status === 'due')) {
      const base = priced ?? priceFee(schedule, targetYear, m, legacyFee)
      const net = base.basePaise - base.discountPaise
      const late = lateFee(schedule, targetYear, m, net, now)
      breakdown = { ...base, lateFeePaise: late }
      amountPaise = net + late
    }
    months.push({ month: m, year: targetYear, monthName, shortMonthName, status, amountPaise, paymentRecord, canPay, label, ...(breakdown && { breakdown }) })
  }

  // 5. Compute aggregates
  const totalPaidPaise = paidPayments.reduce((s, p) => s + amountOf(p), 0)
  const thisYearPaidPaise = paidPayments.filter((p) => p.year === targetYear).reduce((s, p) => s + amountOf(p), 0)

  // Unpaid months (overdue past months + current month)
  const unpaidMonths = months.filter((m) => m.status === 'overdue' || m.status === 'due')
  const previousDuesPaise = months.filter((m) => m.status === 'overdue').reduce((s, m) => s + m.amountPaise, 0)
  const currentMonthState = months.find((m) => m.year === currentYear && m.month === currentMonth) ?? null
  const currentMonthDuePaise =
    currentMonthState && (currentMonthState.status === 'due' || currentMonthState.status === 'overdue') ? currentMonthState.amountPaise : 0

  const totalDuePaise = previousDuesPaise + (currentMonthState?.status === 'due' ? currentMonthDuePaise : 0)

  // Oldest unpaid month for sequential due clearance
  const oldestUnpaidMonth = unpaidMonths.length > 0 ? unpaidMonths[0] : null

  // Next month for advance payment
  const nextMonthNum = currentMonth === 12 ? 1 : currentMonth + 1
  const nextYearNum = currentMonth === 12 ? currentYear + 1 : currentYear
  const nextMonthState = months.find((m) => m.year === nextYearNum && m.month === nextMonthNum) ?? null

  const advanceMonths = months.filter((m) => m.status === 'upcoming')

  return {
    months,
    monthlyFeePaise,
    totalPaidPaise,
    thisYearPaidPaise,
    previousDuesPaise,
    currentMonthDuePaise,
    totalDuePaise,
    oldestUnpaidMonth,
    currentMonthState,
    nextMonthState,
    unpaidMonths,
    advanceMonths,
    availableYears,
  }
}
