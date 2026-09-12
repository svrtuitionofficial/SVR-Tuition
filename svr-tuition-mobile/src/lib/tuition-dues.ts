import { isPaidLikePaymentStatus, isPendingPaymentStatus } from './payment-status'
import { MONTH_NAMES } from './date-utils'
import type { Payment } from '../types/database'

export type MonthStatus =
  | 'not_enrolled' // Month before student joined (no fee required, no symbol)
  | 'exempt' // Month explicitly exempted / waived by admin (no symbol, ₹0 due)
  | 'paid' // Fee has been paid and verified
  | 'verifying' // Payment submitted (UTR/screenshot), awaiting admin approval
  | 'overdue' // Past active month with unpaid dues
  | 'due' // Current calendar month, unpaid
  | 'upcoming' // Future calendar month, available for advance payment

export type MonthDueState = {
  month: number // 1-12
  year: number
  monthName: string
  shortMonthName: string
  status: MonthStatus
  amountPaise: number
  paymentRecord: Payment | null
  canPay: boolean
  label: string
}

export type StudentDuesSummary = {
  months: MonthDueState[]
  monthlyFeePaise: number
  totalPaidPaise: number
  thisYearPaidPaise: number
  previousDuesPaise: number
  currentMonthDuePaise: number
  totalDuePaise: number
  oldestUnpaidMonth: MonthDueState | null
  currentMonthState: MonthDueState | null
  nextMonthState: MonthDueState | null
  unpaidMonths: MonthDueState[]
  advanceMonths: MonthDueState[]
  availableYears: number[]
}

const DEFAULT_MONTHLY_FEE_PAISE = 100000 // ₹1,000

export function isExemptPaymentRecord(p?: Payment | null): boolean {
  if (!p) return false
  if (p.waived_at || p.waived_by) return true
  const desc = (p.description || '').toLowerCase()
  const notes = (p.notes || '').toLowerCase()
  if (desc.includes('waiv') || desc.includes('exempt') || notes.includes('waiv') || notes.includes('exempt')) return true
  if (isPaidLikePaymentStatus(p.status) && p.amount === 0) return true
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
 */
export function computeStudentDues(
  studentCreatedAt: string | null | undefined,
  payments: Payment[],
  targetYear: number,
  customFeePaise?: number,
  feeStart?: { month: number; year: number } | null
): StudentDuesSummary {
  const now = new Date()
  const currentYear = now.getFullYear()
  const currentMonth = now.getMonth() + 1 // 1-based

  // 1. Determine monthly tuition fee:
  // Use customFeePaise if provided, or find the most recent paid payment amount, or default to ₹1,000.
  const paidPayments = payments.filter((p) => isPaidLikePaymentStatus(p.status) && !isExemptPaymentRecord(p))
  const lastPaidRecord = paidPayments.length > 0 ? paidPayments[0] : null
  const monthlyFeePaise = customFeePaise ?? (lastPaidRecord?.amount ? lastPaidRecord.amount : DEFAULT_MONTHLY_FEE_PAISE)

  // 2. Parse join date / fee start
  let joinYear = targetYear
  let joinMonth = 1
  if (feeStart && feeStart.year && feeStart.month) {
    joinYear = feeStart.year
    joinMonth = feeStart.month
  } else if (studentCreatedAt) {
    const d = new Date(studentCreatedAt)
    if (!Number.isNaN(d.getTime())) {
      joinYear = d.getFullYear()
      joinMonth = d.getMonth() + 1
    }
  }

  // 3. Available years for dropdown
  const paymentYears = payments.map((p) => p.year).filter((y): y is number => typeof y === 'number' && y > 2000)
  const availableYears = [...new Set([currentYear, currentYear - 1, joinYear, ...paymentYears])].sort((a, b) => b - a)

  // 4. Build monthly states
  const months: MonthDueState[] = []
  for (let m = 1; m <= 12; m++) {
    const monthName = MONTH_NAMES[m - 1]
    const shortMonthName = monthName.slice(0, 3).toUpperCase()
    const records = payments.filter((p) => p.year === targetYear && p.month === m)
    const exemptRecord = records.find(isExemptPaymentRecord)
    const paidRecord = records.find((p) => isPaidLikePaymentStatus(p.status) && !isExemptPaymentRecord(p))
    const pendingRecord = records.find((p) => isPendingPaymentStatus(p.status) && !isExemptPaymentRecord(p))

    let status: MonthStatus = 'upcoming'
    let paymentRecord: Payment | null = null
    let amountPaise = monthlyFeePaise
    let canPay = true
    let label = `${monthName} ${targetYear}`

    const isBeforeJoin = targetYear < joinYear || (targetYear === joinYear && m < joinMonth)
    const isPastMonth = targetYear < currentYear || (targetYear === currentYear && m < currentMonth)
    const isCurrentMonth = targetYear === currentYear && m === currentMonth
    const isFutureMonth = targetYear > currentYear || (targetYear === currentYear && m > currentMonth)

    if (exemptRecord) {
      status = 'exempt'
      paymentRecord = exemptRecord
      amountPaise = 0
      canPay = false
      label = `${monthName} (Exempt)`
    } else if (paidRecord) {
      status = 'paid'
      paymentRecord = paidRecord
      amountPaise = paidRecord.amount
      canPay = false
      label = `${monthName} (Paid)`
    } else if (pendingRecord && (pendingRecord.proof_url || pendingRecord.transaction_id)) {
      status = 'verifying'
      paymentRecord = pendingRecord
      amountPaise = pendingRecord.amount || monthlyFeePaise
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
      paymentRecord = pendingRecord ?? null
    } else if (isCurrentMonth) {
      status = 'due'
      canPay = true
      label = `${monthName} (This Month)`
      paymentRecord = pendingRecord ?? null
    } else if (isFutureMonth) {
      status = 'upcoming'
      canPay = true
      label = `${monthName} (Advance)`
      paymentRecord = pendingRecord ?? null
    }

    months.push({
      month: m,
      year: targetYear,
      monthName,
      shortMonthName,
      status,
      amountPaise,
      paymentRecord,
      canPay,
      label,
    })
  }

  // 5. Compute aggregates
  const totalPaidPaise = paidPayments.reduce((s, p) => s + p.amount, 0)
  const thisYearPaidPaise = paidPayments.filter((p) => p.year === targetYear).reduce((s, p) => s + p.amount, 0)

  // Unpaid months (overdue past months + current month)
  const unpaidMonths = months.filter((m) => m.status === 'overdue' || m.status === 'due')
  const previousDuesPaise = months.filter((m) => m.status === 'overdue').reduce((s, m) => s + m.amountPaise, 0)
  const currentMonthState = months.find((m) => m.year === currentYear && m.month === currentMonth) || null
  const currentMonthDuePaise = currentMonthState && (currentMonthState.status === 'due' || currentMonthState.status === 'overdue')
    ? currentMonthState.amountPaise
    : 0

  const totalDuePaise = previousDuesPaise + (currentMonthState?.status === 'due' ? currentMonthDuePaise : 0)

  // Oldest unpaid month for sequential due clearance
  const oldestUnpaidMonth = unpaidMonths.length > 0 ? unpaidMonths[0] : null

  // Next month for advance payment
  const nextMonthNum = currentMonth === 12 ? 1 : currentMonth + 1
  const nextYearNum = currentMonth === 12 ? currentYear + 1 : currentYear
  const nextMonthState = months.find((m) => m.year === nextYearNum && m.month === nextMonthNum) || null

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
