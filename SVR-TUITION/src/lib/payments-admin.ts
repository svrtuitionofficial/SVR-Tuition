/**
 * Admin Payments helpers (port of the Flutter app's screens/admin/payments/payments_common.dart and the
 * pure parts of dunning_card.dart). No React, no DOM: everything here is unit-testable.
 */
import { formatRupees, MONTH_NAMES } from '@/lib/fee-format'
import { isPaidLikePaymentStatus } from '@/lib/payment-status'
import type { PaymentRow } from '@/lib/payments-common'
import { generateUPILinkFor, UPI_CONFIG_SETTING_KEY, type UpiAccount } from '@/lib/upi-accounts'
import { UPI_CONFIG } from '@/lib/upi-payment'
import type { StudentDuesSummary } from '@/lib/tuition-dues'

export { UPI_CONFIG_SETTING_KEY }

/** Payment columns the admin payment views read (payments.* minus Stripe / overdue-job bookkeeping). */
export const ADMIN_PAYMENT_COLUMNS =
  'id, student_id, amount, currency, payment_method, transaction_id, status, description, month, year, due_date, paid_at, waived_by, waived_at, waived_reason, paid_by, reference_id, verified_by, verified_at, notes, proof_url, created_at'

export interface AdminStudent {
  id: string
  full_name: string | null
  email: string
  phone?: string | null
  father_phone?: string | null
  mother_phone?: string | null
  created_at?: string | null
  is_active?: boolean | null
}

export interface StudentDuesItem {
  student: AdminStudent
  payments: PaymentRow[]
  dues: StudentDuesSummary<PaymentRow>
}

type PageResult<T> = { data: T[] | null; error: { message: string } | null }

/**
 * PostgREST caps a response at 1000 rows: page with range() so a growing centre is never silently truncated.
 * `page(from, to)` must run a query ordered by a unique key (e.g. `.order('id')`) so pages do not overlap.
 */
export async function fetchAllRows<T>(page: (from: number, to: number) => PromiseLike<PageResult<T>>, pageSize = 1000): Promise<T[]> {
  const out: T[] = []
  for (let from = 0; ; from += pageSize) {
    const { data, error } = await page(from, from + pageSize - 1)
    if (error) throw new Error(error.message)
    const rows = data ?? []
    out.push(...rows)
    if (rows.length < pageSize) return out
  }
}

export const nz = (s: string | null | undefined): s is string => typeof s === 'string' && s.length > 0

/** `s.father_phone || s.mother_phone || s.phone` */
export function familyPhone(s: AdminStudent): string | null {
  if (nz(s.father_phone)) return s.father_phone
  if (nz(s.mother_phone)) return s.mother_phone
  if (nz(s.phone)) return s.phone
  return null
}

/** `s.full_name || s.email` */
export const studentLabel = (s: AdminStudent): string => (nz(s.full_name) ? s.full_name : s.email)

export const PRESET_AMOUNTS = [500, 1000, 1500, 2000, 2500, 3000]

export type StatusVariant = 'success' | 'warning' | 'error' | 'neutral'
export const STATUS_VARIANT: Record<string, StatusVariant> = { paid: 'success', pending: 'warning', failed: 'error' }

// ---------------------------------------------------------------- dunning (chat_settings.fee_dunning)

export const DUNNING_KEY = 'fee_dunning'

export interface Dunning {
  enabled: boolean
  beforeDue: boolean
  dueDay: boolean
  overdueWeekly: boolean
  lastRunDate?: string | null
}

export const DUNNING_DEFAULT: Dunning = { enabled: true, beforeDue: true, dueDay: true, overdueWeekly: true }

export type DunningStageKey = 'beforeDue' | 'dueDay' | 'overdueWeekly'

export const DUNNING_STAGES: { key: DunningStageKey; label: string }[] = [
  { key: 'beforeDue', label: '3 days before the due date' },
  { key: 'dueDay', label: 'On the due date' },
  { key: 'overdueWeekly', label: 'Every 7 days while overdue' },
]

/** `{ ...DUNNING_DEFAULT, ...row }` */
export function dunningFromJson(j: unknown): Dunning {
  const m = j && typeof j === 'object' ? (j as Record<string, unknown>) : {}
  return {
    enabled: typeof m.enabled === 'boolean' ? m.enabled : true,
    beforeDue: typeof m.beforeDue === 'boolean' ? m.beforeDue : true,
    dueDay: typeof m.dueDay === 'boolean' ? m.dueDay : true,
    overdueWeekly: typeof m.overdueWeekly === 'boolean' ? m.overdueWeekly : true,
    lastRunDate: typeof m.lastRunDate === 'string' ? m.lastRunDate : null,
  }
}

const n = (v: unknown): number => (typeof v === 'number' ? Math.trunc(v) : 0)

/** One-line summary of a `runFeeDunning` response (POST /api/admin/engagement {job:'dunning'}). */
export function dunningSummary(r: Record<string, unknown>): string {
  if (r.skipped === true) return typeof r.reason === 'string' ? r.reason : 'Nothing to send'
  const st = r.stages && typeof r.stages === 'object' ? (r.stages as Record<string, unknown>) : {}
  const parts = [
    `Reminded ${n(r.studentsReminded)} student(s)`,
    `${n(st.upcoming)} upcoming · ${n(st.due)} due today · ${n(st.overdue)} overdue`,
    `${n(r.notifications)} alerts, ${n(r.pushSent)} push delivered`,
  ]
  if (r.stoppedEarly === true) parts.push(`${n(r.remaining)} left (time limit) — run again`)
  return parts.join('\n')
}

/** Summary + whether it worked, for a `runPaymentReminderDispatch` response (POST /api/admin/payments/reminders). */
export function reminderSummary(r: Record<string, unknown>): { text: string; ok: boolean } {
  if (r.skipped === true) {
    return { text: typeof r.reason === 'string' && r.reason ? r.reason : 'No unpaid students found for reminders', ok: true }
  }
  const sent = n(r.sentEmails)
  const marked = n(r.remindersMarked)
  const failed = n(r.failedEmails)
  if (sent <= 0) {
    const failures = r.failures
    const first = Array.isArray(failures) && failures.length > 0 && failures[0] && typeof failures[0] === 'object' ? (failures[0] as { reason?: unknown }).reason : null
    const reason = typeof first === 'string' && first ? ` ${first}` : ''
    return { text: `No reminder emails were accepted by the mail server.${reason}`, ok: false }
  }
  const more = r.stoppedForLimit === true ? `\n${n(r.remaining)} left (mail limit) — the 11th/12th runs resume them` : ''
  if (failed > 0) return { text: `Partial: ${sent} accepted, ${failed} failed, ${marked} record(s) covered.${more}`, ok: true }
  return { text: `${sent} email(s) sent for ${marked} unpaid record(s).${more}`, ok: true }
}

// ---------------------------------------------------------------- WhatsApp reminder texts

const upiIdOf = (a?: UpiAccount | null) => (a?.upiId ? a.upiId : UPI_CONFIG.merchantId)
const upiNameOf = (a?: UpiAccount | null) => (a?.merchantName ? a.merchantName : UPI_CONFIG.merchantName)

/** Reminder for one pending payment record. */
export function paymentReminderText(p: PaymentRow, s: AdminStudent, account?: UpiAccount | null): string {
  const period = p.month ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : `${p.year ?? 'this term'}`
  const upi = generateUPILinkFor({ amount: p.amount / 100, studentId: s.id, studentName: studentLabel(s), description: period }, account)
  return `Dear Parent, the SVR Tuition fee of ${formatRupees(p.amount)} for ${nz(s.full_name) ? s.full_name : 'your ward'} (${period}) is pending. Pay instantly with any UPI app to ${upiIdOf(account)} (${upiNameOf(account)}), or open the SVR Tuition app → Fee Status → Pay.\n${upi}\nThank you!`
}

/** Reminder listing every unpaid month from the dues ledger. */
export function duesReminderText(item: StudentDuesItem, account?: UpiAccount | null): string {
  const s = item.student
  const dues = item.dues
  const unpaidListStr = dues.unpaidMonths.map((m) => `${m.monthName} ${m.year}`).join(', ')
  const upi = generateUPILinkFor(
    { amount: dues.totalDuePaise / 100, studentId: s.id, studentName: studentLabel(s), description: `Tuition fee (${unpaidListStr})` },
    account
  )
  return `Dear Parent, SVR Tuition fee for ${nz(s.full_name) ? s.full_name : 'your ward'} is pending for: ${unpaidListStr} (Total: ${formatRupees(dues.totalDuePaise)}).\nPay instantly with any UPI app (GPay/PhonePe/Paytm) to ${upiIdOf(account)} (${upiNameOf(account)}) or tap:\n${upi}\nOr open SVR Tuition app → Fee Status → Pay.\nThank you!`
}

// ---------------------------------------------------------------- CSV export of the rows in memory

const cell = (v: string) => (/[",\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v)

/** Payment report CSV (same columns as `exportPayments` in csv-export.ts) built from rows already loaded. */
export function paymentsCsv(rows: PaymentRow[], students: Map<string, AdminStudent>): string {
  const header = ['Student', 'Email', 'Amount', 'Status', 'Description', 'Due Date', 'Paid Date', 'Created']
  const fmt = (d: string | null | undefined) => (d ? new Date(d).toLocaleDateString('en-IN') : '')
  const lines = rows.map((p) => {
    const s = students.get(p.student_id)
    return [
      s?.full_name || 'Unknown',
      s?.email || '',
      `₹${(p.amount / 100).toFixed(2)}`,
      p.status ? p.status.charAt(0).toUpperCase() + p.status.slice(1) : '',
      p.description || (p.month && p.year ? `Fee for ${p.month}/${p.year}` : 'Tuition Fee'),
      fmt(p.due_date),
      fmt(p.paid_at),
      fmt(p.created_at),
    ]
      .map(cell)
      .join(',')
  })
  return [header.join(','), ...lines].join('\n')
}

/** Rows the "Export CSV" button writes: the current status / month filters applied, newest first. */
export function filterForExport(rows: PaymentRow[], status: string | null, month: number | null, year: number | null): PaymentRow[] {
  return rows.filter((p) => {
    if (status && p.status !== status) return false
    if (month && (p.month !== month || p.year !== year)) return false
    return true
  })
}

/** Total collected in a filtered view: paid-like rows only. */
export const collectedTotal = (rows: PaymentRow[]): number => rows.reduce((acc, p) => acc + (isPaidLikePaymentStatus(p.status) ? p.amount : 0), 0)
