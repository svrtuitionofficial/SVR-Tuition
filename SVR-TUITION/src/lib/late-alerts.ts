/**
 * Late-arrival alerts to a student and their linked parents (in-app row + push + Gmail), sent after a tutor saves
 * the attendance sheet. Absences are not handled here: the tutor app's absentee alert (family:{id} via
 * /api/notifications/send) already covers them.
 *
 * Idempotent per (batch, student, date, late minutes) through cron_sent_items, so re-saving the same sheet or the
 * offline queue replaying it never alerts twice; a corrected minute count alerts again.
 */
import { after } from 'next/server'
import { claimItems, isTransientError, runPool, withBackoff } from '@/lib/cron'
import { dedupeRecipients, isDailyLimitError, isPaymentReminderMailerConfigured, sendNoticeEmail } from '@/lib/gmail-reminders'
import { sendPushBatch } from '@/lib/send-push'
import { publicAppUrl } from '@/lib/app-url'
import { shouldEmail } from '@/lib/notification-prefs'

type Db = any

export interface LateAlert {
  studentId: string
  lateMinutes: number | null
}

type Row = { status: string; late_minutes?: number | null }

/** Students whose status newly became 'late', or who stay late with a different minute count. */
export function lateAlertsFor(
  entries: Array<{ studentId: string; status: string; lateMinutes?: number | null }>,
  existing: Map<string, Row>
): LateAlert[] {
  return entries
    .filter((e) => {
      if (e.status !== 'late') return false
      const before = existing.get(e.studentId)
      return before?.status !== 'late' || (before.late_minutes ?? null) !== (e.lateMinutes ?? null)
    })
    .map((e) => ({ studentId: e.studentId, lateMinutes: e.lateMinutes ?? null }))
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

export function prettyDate(iso: string): string {
  const [y, m, d] = iso.split('-').map(Number)
  return `${d} ${MONTHS[m - 1]} ${y}`
}

/** "Arun reached Maths – Batch A 30 min late on 28 Sep 2026." */
export function lateAlertText(who: string, batchName: string, lateMinutes: number | null, date: string): string {
  const late = lateMinutes ? `${lateMinutes} min late` : 'late'
  return `${who} reached ${batchName} ${late} on ${prettyDate(date)}.`
}

/** Runs [task] after the response is sent (Vercel keeps the function alive); plain background promise elsewhere. */
export function runAfterResponse(task: () => Promise<unknown>): void {
  const safe = () => task().catch((error) => console.error('[after-response] task failed:', error))
  try {
    after(safe)
  } catch {
    void safe()
  }
}

type Person = { id: string; full_name: string | null; email: string | null; is_active?: boolean | null }

async function prefsOf(db: Db, ids: string[]): Promise<Map<string, unknown>> {
  const out = new Map<string, unknown>()
  if (!ids.length) return out
  const { data, error } = await db.from('profiles').select('id, notification_prefs').in('id', ids)
  if (error) return out // column not migrated yet: nobody opted out
  for (const r of (data ?? []) as Array<{ id: string; notification_prefs: unknown }>) out.set(r.id, r.notification_prefs)
  return out
}

export async function sendLateAlerts(
  db: Db,
  input: { batchId: string; batchName: string; date: string; alerts: LateAlert[]; senderId: string | null }
): Promise<{ alerted: number; notifications: number; pushSent: number; emailed: number }> {
  const out = { alerted: 0, notifications: 0, pushSent: 0, emailed: 0 }
  if (!input.alerts.length) return out
  const keyOf = (a: LateAlert) => `${input.batchId}:${a.studentId}:${a.lateMinutes ?? 0}`
  const claimed = await claimItems(db, 'late-alert', input.date, input.alerts.map(keyOf))
  const alerts = input.alerts.filter((a) => claimed.has(keyOf(a)))
  if (!alerts.length) return out
  out.alerted = alerts.length

  const studentIds = alerts.map((a) => a.studentId)
  const [{ data: students }, { data: links }] = await Promise.all([
    db.from('profiles').select('id, full_name, email, is_active').in('id', studentIds),
    db.from('parent_student').select('parent_id, student_id').in('student_id', studentIds).eq('can_receive_notifications', true),
  ])
  const linkRows = (links ?? []) as Array<{ parent_id: string; student_id: string }>
  const parentIds = [...new Set(linkRows.map((l) => l.parent_id))]
  const { data: parents } = parentIds.length
    ? await db.from('profiles').select('id, full_name, email, is_active').in('id', parentIds)
    : { data: [] }
  const people = new Map<string, Person>()
  for (const p of [...((students ?? []) as Person[]), ...((parents ?? []) as Person[])]) people.set(p.id, p)
  const prefs = await prefsOf(db, [...people.keys()])

  type Msg = { userId: string; title: string; message: string; link: string }
  const messages: Msg[] = []
  for (const a of alerts) {
    const student = people.get(a.studentId)
    if (!student || student.is_active === false) continue
    const name = student.full_name?.trim() || 'Your ward'
    messages.push({ userId: a.studentId, title: 'Late arrival', message: lateAlertText('You', input.batchName, a.lateMinutes, input.date), link: '/student/attendance' })
    for (const l of linkRows.filter((x) => x.student_id === a.studentId)) {
      const parent = people.get(l.parent_id)
      if (!parent || parent.is_active === false) continue
      messages.push({ userId: l.parent_id, title: `Late arrival: ${name}`, message: lateAlertText(name, input.batchName, a.lateMinutes, input.date), link: '/parent/attendance' })
    }
  }
  if (!messages.length) return out

  const createdAt = new Date().toISOString()
  const { error } = await db.from('notifications').insert(
    messages.map((m) => ({
      user_id: m.userId,
      sender_id: input.senderId,
      sender_name: 'SVR Tuition',
      title: m.title,
      message: m.message,
      type: 'class', // same type as the app's absentee alert
      priority: 'normal',
      link: m.link,
      read: false,
      created_at: createdAt,
    }))
  )
  if (error) console.error('[late-alerts] notification insert failed:', error.message)
  else out.notifications = messages.length

  const push = await sendPushBatch(messages.map((m) => ({ userId: m.userId, payload: { title: m.title, body: m.message, url: m.link, tag: 'attendance' } })))
  out.pushSent = push.filter((r) => r.success).length

  if (isPaymentReminderMailerConfigured()) {
    const appUrl = publicAppUrl()
    const mails = messages.flatMap((m) => {
      const email = dedupeRecipients([people.get(m.userId)?.email])[0]
      return email && shouldEmail(prefs.get(m.userId), 'academic') ? [{ ...m, email }] : []
    })
    let stop = false
    await runPool(mails, 3, async (m) => {
      if (stop) return
      try {
        await withBackoff(() => sendNoticeEmail({ to: m.email, subject: m.title, text: m.message, appUrl: appUrl ? `${appUrl}${m.link}` : null }), {
          retries: 2,
          isRetryable: (e) => isTransientError(e) && !isDailyLimitError(e),
        })
        out.emailed++
      } catch (e) {
        if (isDailyLimitError(e)) stop = true
        else console.error('[late-alerts] email failed:', e instanceof Error ? e.message : e)
      }
    })
  }
  return out
}
