/**
 * Formatting shared by the student / parent / admin fee screens (ports of the module-level helpers in the
 * Flutter payments screens and lib/date_utils.dart).
 */
import { MONTH_NAMES } from '@/lib/fee-format'
import type { ReceiptData } from '@/lib/receipt'

/** Raw `payments` row as the client reads it (snake_case). Declared as a type alias so it also satisfies
 *  `Record<string, unknown>` consumers such as finance-math's ageing helpers. */
export type PaymentRow = {
  id: string
  student_id: string
  amount: number
  currency?: string | null
  status: string
  description?: string | null
  month?: number | null
  year?: number | null
  due_date?: string | null
  paid_at?: string | null
  payment_method?: string | null
  transaction_id?: string | null
  stripe_payment_id?: string | null
  proof_url?: string | null
  waived_at?: string | null
  waived_by?: string | null
  waived_reason?: string | null
  paid_by?: string | null
  reference_id?: string | null
  verified_by?: string | null
  verified_at?: string | null
  notes?: string | null
  created_at: string
  [key: string]: unknown
}

/** `formatIndianNumber` from the Flutter app: Indian grouping, no currency symbol. */
export function formatIndianNumber(value: number, minFractionDigits = 0, maxFractionDigits = 3): string {
  return new Intl.NumberFormat('en-IN', { minimumFractionDigits: minFractionDigits, maximumFractionDigits: maxFractionDigits }).format(value)
}

const hasMonthYear = (p: Pick<PaymentRow, 'month' | 'year'>) => !!p.month && !!p.year

/** "September 2026" / description / "Tuition Fee" (student screen row title). */
export function paymentLabelOf(p: Pick<PaymentRow, 'month' | 'year' | 'description'>): string {
  return hasMonthYear(p) ? `${MONTH_NAMES[(p.month as number) - 1]} ${p.year}` : p.description || 'Tuition Fee'
}

/** Transaction note for a UPI link. */
export function paymentNoteOf(p: Pick<PaymentRow, 'month' | 'year' | 'description'>): string {
  if (hasMonthYear(p)) return `Fee payment - ${MONTH_NAMES[(p.month as number) - 1]} ${p.year}`
  return p.description ? `Fee payment - ${p.description}` : 'Fee payment - Tuition Fee'
}

/** Parent screen row title: description first, then "Fee for <Month> <Year>". */
export function paymentTitleOf(p: Pick<PaymentRow, 'month' | 'year' | 'description'>): string {
  if (p.description) return p.description
  return hasMonthYear(p) ? `Fee for ${MONTH_NAMES[(p.month as number) - 1]} ${p.year}` : 'Tuition Fee'
}

/** How a fee was paid, as families and staff read it ("Cash" / "GPay" / "UPI" / "Offline"). */
export function paymentMethodLabel(method: unknown): string {
  const m = typeof method === 'string' ? method.trim().toLowerCase() : ''
  switch (m) {
    case 'gpay':
      return 'GPay'
    case 'cash':
      return 'Cash'
    case 'upi':
    case '':
      return 'UPI'
    case 'offline':
      return 'Offline'
    default:
      return m[0].toUpperCase() + m.slice(1)
  }
}

/** `toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })`, or 'Invalid Date'. */
export function historyDate(v: unknown): string {
  const d = typeof v === 'string' ? new Date(v) : null
  if (!d || Number.isNaN(d.getTime())) return 'Invalid Date'
  return d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })
}

/** `SVR-<first 8 chars of id, uppercased>` */
export function receiptNumberOf(id: string): string {
  return `SVR-${id.slice(0, 8).toUpperCase()}`
}

/** ReceiptData for a payment row, as the student / parent / admin screens build it. */
export function receiptFor(
  p: PaymentRow,
  opts: { studentName: string; studentEmail?: string | null; payerName?: string }
): ReceiptData {
  return {
    receiptNumber: receiptNumberOf(p.id),
    institutionName: 'SVR Tuition',
    studentName: opts.studentName,
    studentEmail: opts.studentEmail ?? undefined,
    payerName: opts.payerName,
    amountPaise: p.amount,
    currency: p.currency ?? undefined,
    paymentStatus: p.status ?? '',
    paymentMethod: p.payment_method || 'upi',
    transactionId: p.transaction_id || p.stripe_payment_id || null,
    description: p.description ?? null,
    month: p.month ?? null,
    year: p.year ?? null,
    createdAt: p.created_at ?? '',
    paidAt: p.paid_at ?? null,
  }
}

/** JS `String(n)`: 1000 → "1000", 1000.5 → "1000.5". */
export const numStr = (n: number): string => String(n)

/** Whether a failed fetch is the network (not a server rejection): only then is a direct DB fallback justified. */
export function isNetworkError(e: unknown): boolean {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return true
  return e instanceof TypeError
}

/** Message from a thrown API/Supabase error, else the fallback. */
export function errorMessage(e: unknown, fallback: string): string {
  if (e instanceof Error && e.message) return e.message
  if (e && typeof e === 'object' && typeof (e as { message?: unknown }).message === 'string') return (e as { message: string }).message
  return fallback
}
