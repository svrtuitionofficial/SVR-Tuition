/**
 * Delivery engine of the messaging hub: in-app rows + push (send-push.ts, respects notification_prefs) +
 * email (Gmail, respects per-category opt-outs, drained across runner ticks) + the WhatsApp queue (rows the
 * sender works through on the phone). Every personalised message is a message_deliveries row inserted BEFORE
 * anything goes out, so a retried run skips recipients it already handled.
 */
import { randomUUID } from 'node:crypto'
import { sendPushBatch, sendPushToUsers } from '@/lib/send-push'
import { isDailyLimitError, isDeliverableEmail, isPaymentReminderMailerConfigured, sendNoticeEmail } from '@/lib/gmail-reminders'
import { categoryFor, shouldEmail } from '@/lib/notification-prefs'
import { isTransientError, runPool, withBackoff } from '@/lib/cron'
import { publicAppUrl } from '@/lib/app-url'
import { notificationTypeFor, renderTemplate, type TemplateVars } from './template'

// Service-role client, untyped: these tables are newer than src/types/database.ts.
type Db = any

export type Recipient = {
  userId: string | null
  studentId: string | null
  role: 'student' | 'parent'
  name: string
  phone: string | null
  email: string | null
  prefs: unknown
  vars: TemplateVars
}

export type MessageRow = {
  id: string
  title: string
  body: string
  channels: string[]
  category: string | null
  created_by: string | null
  sender_name: string | null
}

export type DeliveryStats = {
  recipients: number
  skippedExisting: number
  inapp: number
  pushSent: number
  pushFailed: number
  pushSuppressed: number
  emailQueued: number
  waQueued: number
}

const chunks = <T,>(list: T[], size: number): T[][] => Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, i * size + size))

/** In-app link for a category; parents are routed to their twin screen by the app. */
export function linkFor(category: string | null | undefined): string {
  return category === 'fees' ? '/student/payments' : '/student/notifications'
}

/** Plain in-app + push to a list of users (admins, tutors, a batch). Returns what went out. */
export async function notifyUsers(
  db: Db,
  userIds: string[],
  n: { title: string; message: string; type: 'announcement' | 'class' | 'payment' | 'system'; link: string; senderId?: string | null; senderName?: string | null; priority?: 'normal' | 'high' }
): Promise<{ inapp: number; pushSent: number }> {
  const ids = [...new Set(userIds.filter(Boolean))]
  if (!ids.length) return { inapp: 0, pushSent: 0 }
  const createdAt = new Date().toISOString()
  let inapp = 0
  for (const part of chunks(ids, 500)) {
    const { error } = await db.from('notifications').insert(
      part.map((user_id) => ({
        user_id,
        sender_id: n.senderId ?? null,
        sender_name: n.senderName ?? 'SVR Tuition',
        title: n.title.slice(0, 100),
        message: n.message.slice(0, 500),
        type: n.type,
        priority: n.priority ?? 'normal',
        link: n.link,
        read: false,
        created_at: createdAt,
      }))
    )
    if (error) console.error('[ops] notification insert failed:', error.message)
    else inapp += part.length
  }
  let pushSent = 0
  try {
    const push = await sendPushToUsers(ids, { title: n.title.slice(0, 100), body: n.message.slice(0, 500), url: n.link, tag: n.type, requireInteraction: n.priority === 'high' })
    pushSent = push.sent
  } catch (error) {
    console.error('[ops] push failed:', error instanceof Error ? error.message : error)
  }
  return { inapp, pushSent }
}

const recipientKey = (r: { user_id?: string | null; phone?: string | null; student_id?: string | null }) => `${r.user_id || r.phone || ''}:${r.student_id || ''}`

/** Grouped "update … where id in (…)" (one statement per status, 200 ids each). */
async function setStatus(db: Db, column: string, byStatus: Map<string, string[]>) {
  for (const [status, ids] of byStatus) {
    for (const part of chunks(ids, 200)) {
      const { error } = await db.from('message_deliveries').update({ [column]: status }).in('id', part)
      if (error) console.error(`[ops] ${column} update failed:`, error.message)
    }
  }
}

/**
 * Personalises [message] for every recipient and sends it on its channels. Recipients that already have a
 * delivery row for (message, runNo) are skipped, which makes a retried or recovered run safe.
 */
export async function deliverMessage(db: Db, message: MessageRow, recipients: Recipient[], runNo: number): Promise<DeliveryStats> {
  const stats: DeliveryStats = { recipients: 0, skippedExisting: 0, inapp: 0, pushSent: 0, pushFailed: 0, pushSuppressed: 0, emailQueued: 0, waQueued: 0 }
  const ch = new Set(message.channels)
  const category = categoryFor(notificationTypeFor(message.category), linkFor(message.category))
  const mailer = ch.has('email') && isPaymentReminderMailerConfigured()

  const existing = new Set<string>()
  for (let from = 0; ; from += 1000) {
    const { data, error } = await db.from('message_deliveries').select('user_id, phone, student_id').eq('message_id', message.id).eq('run_no', runNo).range(from, from + 999)
    if (error) throw new Error(error.message)
    for (const r of data ?? []) existing.add(recipientKey(r))
    if (!data || data.length < 1000) break
  }

  type Planned = { row: Record<string, unknown>; push: boolean }
  const planned: Planned[] = []
  const seen = new Set<string>()
  for (const r of recipients) {
    const key = recipientKey({ user_id: r.userId, phone: r.phone, student_id: r.studentId })
    if (seen.has(key)) continue
    seen.add(key)
    if (existing.has(key)) {
      stats.skippedExisting++
      continue
    }
    const inapp = ch.has('inapp') && !!r.userId
    const push = ch.has('push') && !!r.userId
    const email = mailer && isDeliverableEmail(r.email) && shouldEmail(r.prefs, category)
    const wa = ch.has('whatsapp_queue') && !!r.phone
    if (!inapp && !push && !email && !wa) continue
    planned.push({
      push,
      row: {
        id: randomUUID(),
        message_id: message.id,
        run_no: runNo,
        user_id: r.userId,
        student_id: r.studentId,
        recipient_name: r.name.slice(0, 120),
        recipient_role: r.role,
        phone: r.phone,
        email: email ? r.email : null,
        title: renderTemplate(message.title, r.vars).slice(0, 100),
        body: renderTemplate(message.body, r.vars).slice(0, 1000),
        notification_id: inapp ? randomUUID() : null,
        push_status: push ? 'pending' : 'skipped',
        email_status: email ? 'pending' : 'skipped',
        wa_status: wa ? 'pending' : null,
      },
    })
  }

  // 1. Claim: the delivery rows go in first.
  for (const part of chunks(planned, 500)) {
    const { error } = await db.from('message_deliveries').insert(part.map((p) => p.row))
    if (error) throw new Error(`Could not record deliveries: ${error.message}`)
  }
  stats.recipients = planned.length
  stats.emailQueued = planned.filter((p) => p.row.email_status === 'pending').length
  stats.waQueued = planned.filter((p) => p.row.wa_status === 'pending').length

  // 2. In-app rows (ids pre-generated, so the log can read their read flag).
  const type = notificationTypeFor(message.category)
  const link = linkFor(message.category)
  const createdAt = new Date().toISOString()
  const inappRows = planned
    .filter((p) => p.row.notification_id)
    .map((p) => ({
      id: p.row.notification_id,
      user_id: p.row.user_id,
      sender_id: message.created_by,
      sender_name: message.sender_name || 'SVR Tuition',
      title: p.row.title,
      message: String(p.row.body).slice(0, 500),
      type,
      priority: 'normal',
      related_id: message.id,
      link,
      read: false,
      created_at: createdAt,
    }))
  for (const part of chunks(inappRows, 500)) {
    const { error } = await db.from('notifications').insert(part)
    if (error) console.error('[ops] in-app insert failed:', error.message)
    else stats.inapp += part.length
  }

  // 3. Push, personalised per recipient.
  const pushPlanned = planned.filter((p) => p.push)
  if (pushPlanned.length) {
    const byStatus = new Map<string, string[]>()
    try {
      const results = await sendPushBatch(
        pushPlanned.map((p) => ({ userId: String(p.row.user_id), payload: { title: String(p.row.title), body: String(p.row.body).slice(0, 500), url: link, tag: type, data: { type, url: link } } }))
      )
      results.forEach((res, i) => {
        // No registered device is not a failure: the in-app row is still there.
        const status = res?.success ? 'sent' : res?.suppressed ? 'suppressed' : res?.error === 'No push subscription found' ? 'skipped' : 'failed'
        if (status === 'sent') stats.pushSent++
        else if (status === 'suppressed') stats.pushSuppressed++
        else if (status === 'failed') stats.pushFailed++
        byStatus.set(status, [...(byStatus.get(status) ?? []), String(pushPlanned[i].row.id)])
      })
    } catch (error) {
      console.error('[ops] push batch failed:', error instanceof Error ? error.message : error)
      byStatus.set('failed', pushPlanned.map((p) => String(p.row.id)))
      stats.pushFailed += pushPlanned.length
    }
    await setStatus(db, 'push_status', byStatus)
  }
  return stats
}

/**
 * Sends queued emails (oldest first) until [deadlineAt]; whatever is left goes out on the next runner tick.
 * Stops for the day on Gmail's daily limit (rows stay pending).
 */
export async function sendPendingEmails(db: Db, deadlineAt: number, limit = 60): Promise<{ sent: number; failed: number; left: boolean }> {
  if (!isPaymentReminderMailerConfigured() || Date.now() >= deadlineAt) return { sent: 0, failed: 0, left: false }
  const { data, error } = await db.from('message_deliveries').select('id, email, title, body').eq('email_status', 'pending').order('created_at', { ascending: true }).limit(limit)
  if (error || !data?.length) return { sent: 0, failed: 0, left: false }
  const { data: claimed } = await db.from('message_deliveries').update({ email_status: 'sending' }).in('id', data.map((r: { id: string }) => r.id)).eq('email_status', 'pending').select('id, email, title, body')
  const rows = (claimed ?? []) as Array<{ id: string; email: string | null; title: string; body: string }>
  const sent: string[] = []
  const failed: string[] = []
  const back: string[] = []
  let stop = false
  const appUrl = `${publicAppUrl()}/login`
  await runPool(
    rows,
    3,
    async (r) => {
      if (stop || Date.now() >= deadlineAt || !r.email) {
        ;(r.email ? back : failed).push(r.id)
        return
      }
      try {
        await withBackoff(() => sendNoticeEmail({ to: r.email!, subject: r.title, text: r.body, appUrl }), { retries: 2, deadlineAt, isRetryable: (e) => isTransientError(e) && !isDailyLimitError(e) })
        sent.push(r.id)
      } catch (e) {
        if (isDailyLimitError(e)) {
          stop = true
          back.push(r.id)
        } else {
          failed.push(r.id)
        }
      }
    },
    { deadlineAt }
  )
  // Rows the pool never started (deadline) go back to the queue too.
  const done = new Set([...sent, ...failed, ...back])
  for (const r of rows) if (!done.has(r.id)) back.push(r.id)
  await setStatus(db, 'email_status', new Map([['sent', sent], ['failed', failed], ['pending', back]].filter(([, ids]) => (ids as string[]).length) as Array<[string, string[]]>))
  return { sent: sent.length, failed: failed.length, left: back.length > 0 || data.length === limit }
}
