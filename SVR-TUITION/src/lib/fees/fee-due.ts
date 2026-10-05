import { claimItems, fetchAllByKey, isMissingDbObject, releaseItems } from '@/lib/cron'
import { getISTDateParts } from '@/lib/date-utils'
import { sendPushBatch } from '@/lib/send-push'

/**
 * Monthly fee-due reminders (in-app notification + push) with a one-tap pay link:
 *  - on the due day of fee_rules ("Fee due today"),
 *  - and, when a late fee is configured, on the last grace day ("Last day to avoid the late fee").
 * Only students with an active enrollment whose month is not settled (paid, waived, or submitted with a UTR /
 * screenshot) are reminded, plus their linked parents. Idempotent per (month, kind, student) via cron_sent_items.
 */

type Db = any

export type FeeRulesRow = { due_day: number; grace_days: number; late_fee_type: string; late_fee_value: number }
export type FeeDueKind = 'due' | 'grace_end'

export const DEFAULT_FEE_RULES: FeeRulesRow = { due_day: 10, grace_days: 5, late_fee_type: 'none', late_fee_value: 0 }

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

/** Which reminder (if any) goes out on [day] of a month with [daysInMonth] days. */
export function feeDueKind(day: number, rules: FeeRulesRow, daysInMonth = 31): FeeDueKind | null {
  const due = Math.min(Math.max(1, rules.due_day || 10), 28)
  if (day === due) return 'due'
  const hasLateFee = rules.late_fee_type !== 'none' && (rules.late_fee_value ?? 0) > 0
  const graceEnd = due + Math.max(0, rules.grace_days ?? 0)
  if (hasLateFee && rules.grace_days > 0 && graceEnd <= daysInMonth && day === graceEnd) return 'grace_end'
  return null
}

export function feeDueText(kind: FeeDueKind, month: number, year: number): { title: string; message: string } {
  const period = `${MONTHS[month - 1]} ${year}`
  return kind === 'due'
    ? { title: 'Tuition fee due today', message: `The ${period} fee is due today. Tap to pay by UPI in one step.` }
    : { title: 'Last day to avoid the late fee', message: `Pay the ${period} fee today to avoid the late fee. Tap to pay by UPI.` }
}

type MonthRow = { student_id: string; status: string | null; amount: number | null; transaction_id: string | null; proof_url: string | null; waived_at: string | null }

/** Students whose month is still open: no paid / waived row and no pending row with a UTR or screenshot. */
export function studentsToRemind(studentIds: readonly string[], monthRows: readonly MonthRow[]): string[] {
  const settled = new Set<string>()
  for (const r of monthRows) {
    const status = (r.status ?? '').toLowerCase()
    const paid = status === 'paid' || status === 'confirmed'
    const submitted = status === 'pending' && (!!r.transaction_id || !!r.proof_url)
    if (paid || submitted || r.waived_at) settled.add(r.student_id)
  }
  return studentIds.filter((id) => !settled.has(id))
}

/** Deep links the app opens on tap: the student's own fee screen, or the parent's with that child selected. */
export function feeDueLinks(studentId: string, month: number, year: number): { student: string; parent: string } {
  const ym = `${year}-${String(month).padStart(2, '0')}`
  return { student: `/student/payments?pay=${ym}`, parent: `/parent/payments?pay=${ym}:${studentId}` }
}

export interface FeeDueResult {
  success: boolean
  skipped?: boolean
  reason?: string
  kind?: FeeDueKind
  month: number
  year: number
  students?: number
  notified?: number
}

export async function runFeeDueReminders(db: Db, opts: { now?: Date; deadlineAt?: number } = {}): Promise<FeeDueResult> {
  const { year, month, day } = getISTDateParts(opts.now ?? new Date())
  const daysInMonth = new Date(Date.UTC(year, month, 0)).getUTCDate()

  let rules = DEFAULT_FEE_RULES
  const { data: rulesRow, error: rulesError } = await db.from('fee_rules').select('due_day, grace_days, late_fee_type, late_fee_value').limit(1).maybeSingle()
  if (rulesError && !isMissingDbObject(rulesError)) throw new Error(rulesError.message)
  if (rulesRow) rules = rulesRow as FeeRulesRow

  const kind = feeDueKind(day, rules, daysInMonth)
  if (!kind) return { success: true, skipped: true, reason: `Not a reminder day (due on the ${rules.due_day})`, month, year }

  const students = await fetchAllByKey<{ id: string }>((after, size) => {
    let q = db.from('profiles').select('id').eq('role', 'student').eq('is_active', true)
    if (after) q = q.gt('id', after)
    return q.order('id', { ascending: true }).limit(size)
  }, 'id')
  const enrolled = new Set(
    (
      await fetchAllByKey<{ id: string; student_id: string }>((after, size) => {
        let q = db.from('enrollments').select('id, student_id').eq('is_active', true)
        if (after) q = q.gt('id', after)
        return q.order('id', { ascending: true }).limit(size)
      }, 'id')
    ).map((e) => e.student_id)
  )
  const monthRows = await fetchAllByKey<MonthRow & { id: string }>((after, size) => {
    let q = db.from('payments').select('id, student_id, status, amount, transaction_id, proof_url, waived_at').eq('month', month).eq('year', year)
    if (after) q = q.gt('id', after)
    return q.order('id', { ascending: true }).limit(size)
  }, 'id')

  const targets = studentsToRemind(
    students.map((s) => s.id).filter((id) => enrolled.has(id)),
    monthRows
  )
  const period = `${year}-${String(month).padStart(2, '0')}-${kind}`
  const claimed = [...(await claimItems(db, 'fee-due', period, targets))]
  if (!claimed.length) return { success: true, kind, month, year, students: 0, notified: 0 }

  const { title, message } = feeDueText(kind, month, year)
  const createdAt = new Date().toISOString()
  let notified = 0
  for (let i = 0; i < claimed.length; i += 200) {
    const chunk = claimed.slice(i, i + 200)
    if (opts.deadlineAt && Date.now() >= opts.deadlineAt) {
      // Out of time: give the rest back so a rerun the same day (same period key) still sends them.
      await releaseItems(db, 'fee-due', period, claimed.slice(i))
      break
    }
    const { data: links } = await db.from('parent_student').select('parent_id, student_id, can_receive_notifications').in('student_id', chunk)
    const recipients: Array<{ userId: string; link: string; studentId: string }> = []
    for (const sid of chunk) {
      const l = feeDueLinks(sid, month, year)
      recipients.push({ userId: sid, link: l.student, studentId: sid })
      for (const p of (links ?? []) as Array<{ parent_id: string; student_id: string; can_receive_notifications: boolean | null }>) {
        if (p.student_id === sid && p.can_receive_notifications !== false) recipients.push({ userId: p.parent_id, link: l.parent, studentId: sid })
      }
    }
    const { error } = await db.from('notifications').insert(
      recipients.map((r) => ({
        user_id: r.userId,
        sender_name: 'SVR Tuition',
        title,
        message,
        type: 'payment',
        priority: kind === 'grace_end' ? 'high' : 'normal',
        link: r.link,
        read: false,
        created_at: createdAt,
      }))
    )
    if (error) {
      console.error('[fee-due] notification insert failed:', error.message)
      await releaseItems(db, 'fee-due', period, chunk)
      continue
    }
    notified += recipients.length
    await sendPushBatch(recipients.map((r) => ({ userId: r.userId, payload: { title, body: message, url: r.link, tag: `fee-due-${period}` } })))
  }
  return { success: true, kind, month, year, students: claimed.length, notified }
}
