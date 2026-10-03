/**
 * Payment activity log (port of Flutter lib/screens/admin/activity_screen.dart). Source: payment_audit
 * (20260928_payment_audit.sql, admin-only SELECT). Before that migration runs, a feed derived from payments
 * stands in. admin_actions is write-only (no reader), so it is not listed here either.
 */
import { normalizePaymentStatus } from '@/lib/payment-status'

export const activityPage = 50
export const legacyNotice = 'Full history (edits, deletions) starts once the audit migration is applied.'

export type AuditAction = 'recorded' | 'approved' | 'rejected' | 'edited' | 'deleted' | 'status_changed'

export const auditActions: AuditAction[] = ['recorded', 'approved', 'rejected', 'edited', 'deleted', 'status_changed']

export function parseAuditAction(v: unknown): AuditAction {
  return typeof v === 'string' && (auditActions as string[]).includes(v) ? (v as AuditAction) : 'edited'
}

export interface Person {
  name: string
  role: string | null
}

export type People = Map<string, Person>

const str = (v: unknown): string | null => (typeof v === 'string' ? v : null)
const int = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? Math.trunc(v) : null)

export interface ActivityEntry {
  id: string
  action: AuditAction
  /** 'System' when the change came from the service role (no signed-in actor). */
  actorName: string
  actorRole: string | null
  studentName: string | null
  amount: number | null
  oldAmount: number | null
  method: string | null
  month: number | null
  year: number | null
  oldStatus: string | null
  newStatus: string | null
  at: string
}

/** Edits and status changes carry a before value worth expanding. */
export function entryHasDiff(e: ActivityEntry): boolean {
  return e.action === 'edited' || e.action === 'status_changed' || (e.oldAmount !== null && e.oldAmount !== e.amount)
}

export interface ActivityFeed {
  items: ActivityEntry[]
  /** Derived from payments: payment_audit does not exist yet. */
  legacy: boolean
  more: boolean
  /** Source rows consumed (legacy paging offset; one payment row can yield two entries). */
  rows: number
}

/** PostgREST `or` filter for "older than" in (created_at desc, id desc) order; id breaks created_at ties. */
export function auditKeyset(at: string, id: string): string {
  return `created_at.lt."${at}",and(created_at.eq."${at}",id.lt.${id})`
}

function actorName(id: unknown, people: People): string {
  return typeof id === 'string' ? people.get(id)?.name ?? 'Unknown' : 'System'
}

export function auditEntry(r: Record<string, unknown>, people: People): ActivityEntry {
  const actor = r.actor_id
  const student = r.student_id
  return {
    id: String(r.id),
    action: parseAuditAction(r.action),
    actorName: actorName(actor, people),
    actorRole: typeof actor === 'string' ? str(r.actor_role) ?? people.get(actor)?.role ?? null : null,
    studentName: typeof student === 'string' ? people.get(student)?.name ?? null : null,
    amount: int(r.amount),
    oldAmount: int(r.old_amount),
    method: str(r.payment_method),
    month: int(r.month),
    year: int(r.year),
    oldStatus: str(r.old_status),
    newStatus: str(r.new_status),
    at: `${r.created_at ?? ''}`,
  }
}

const ms = (s: string): number => {
  const t = Date.parse(s)
  return Number.isNaN(t) ? 0 : t
}

/**
 * Pre-migration entries from payments rows, same derivation as the migration's backfill: recorded by paid_by at
 * created_at; approved/rejected by verified_by at verified_at, unless the recorder verified it within a minute.
 */
export function legacyEntries(rows: Record<string, unknown>[], filter: AuditAction | null, people: People): ActivityEntry[] {
  const verificationOnly = filter === 'approved' || filter === 'rejected'
  const entry = (r: Record<string, unknown>, verified: boolean): ActivityEntry => {
    const actor = verified ? r.verified_by : r.paid_by
    const status = normalizePaymentStatus(r.status as string | null)
    const student = r.student_id
    return {
      id: `${verified ? 'v' : 'r'}-${r.id}`,
      action: !verified ? 'recorded' : status === 'failed' ? 'rejected' : 'approved',
      actorName: actorName(actor, people),
      actorRole: typeof actor === 'string' ? people.get(actor)?.role ?? null : null,
      studentName: typeof student === 'string' ? people.get(student)?.name ?? null : null,
      amount: int(r.amount),
      oldAmount: null,
      method: str(r.payment_method),
      month: int(r.month),
      year: int(r.year),
      oldStatus: null,
      newStatus: status,
      at: `${(verified ? r.verified_at : r.created_at) ?? ''}`,
    }
  }

  const showVerification = (r: Record<string, unknown>): boolean => {
    const status = normalizePaymentStatus(r.status as string | null)
    const verifiedAt = typeof r.verified_at === 'string' ? Date.parse(r.verified_at) : NaN
    if (Number.isNaN(verifiedAt) || (status !== 'paid' && status !== 'failed')) return false
    if (filter === 'approved' && status !== 'paid') return false
    if (filter === 'rejected' && status !== 'failed') return false
    const createdAt = typeof r.created_at === 'string' ? Date.parse(r.created_at) : NaN
    const sameBreath = r.verified_by === r.paid_by && !Number.isNaN(createdAt) && verifiedAt <= createdAt + 60_000
    return !sameBreath
  }

  const items: ActivityEntry[] = []
  for (const r of rows) {
    if (!verificationOnly) items.push(entry(r, false))
    if (filter !== 'recorded' && showVerification(r)) items.push(entry(r, true))
  }
  // "All" pages by created_at, so an old payment approved today sorts within its page; temporary until the
  // audit migration runs.
  if (filter === null) items.sort((a, b) => ms(b.at) - ms(a.at))
  return items
}

/** Table/column/RPC not deployed yet (migration not applied). */
export function isMissingSchema(e: unknown): boolean {
  const code = e && typeof e === 'object' && 'code' in e ? (e as { code?: unknown }).code : null
  return typeof code === 'string' && ['42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'].includes(code)
}

const monthShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

export function monthYearLabel(month: number | null, year: number | null): string | null {
  return month !== null && month >= 1 && month <= 12 && year !== null ? `${monthShort[month - 1]} ${year}` : null
}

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

/** ₹ from paise; decimals shown only when the amount is not a whole rupee. */
export function formatRupees(paise: number): string {
  const decimals = paise % 100 !== 0
  return `₹${new Intl.NumberFormat('en-IN', {
    minimumFractionDigits: decimals ? 2 : 0,
    maximumFractionDigits: decimals ? 2 : 0,
  }).format(paise / 100)}`
}

/** Relative time used in feeds: Just now / 5m ago / 3h ago / Yesterday / 12 Mar. */
export function formatRelativeTime(input: string, now: Date = new Date()): string {
  const t = Date.parse(input)
  const d = Number.isNaN(t) ? new Date(0) : new Date(t)
  const m = Math.floor((now.getTime() - d.getTime()) / 60_000)
  if (m < 1) return 'Just now'
  if (m < 60) return `${m}m ago`
  const h = Math.floor(m / 60)
  if (h < 24) return `${h}h ago`
  const days = Math.floor(h / 24)
  if (days === 1) return 'Yesterday'
  const sameYear = d.getFullYear() === now.getFullYear()
  return new Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', day: 'numeric', month: 'short', ...(sameYear ? {} : { year: 'numeric' }) }).format(d)
}
