import { createAdminClient } from '@/lib/supabase/admin'
import { publicAppUrl } from '@/lib/app-url'
import { isDailyLimitError, isPaymentReminderMailerConfigured, sendPaymentReminderEmail } from '@/lib/gmail-reminders'
import { isPaidLikePaymentStatus, normalizePaymentStatus } from '@/lib/payment-status'
import { claimItems, fetchAllByKey, isTransientError, releaseItems, runPool, withBackoff } from '@/lib/cron'

type PaymentRecord = {
  id: string
  student_id: string
  amount: number
  month: number | null
  year: number | null
  due_date: string | null
  status: string
  reminder_sent_at: string | null
}

type ProfileRecord = {
  id: string
  full_name: string | null
  email: string
  is_active: boolean
}

type ParentStudentLink = {
  parent_id: string
  student_id: string
  can_receive_notifications: boolean
}

type Db = any

const INDIAN_TIMEZONE = 'Asia/Kolkata'
const DEADLINE_DAY = 10
/** Gmail SMTP: a few connections at once; the daily sending limit, not speed, is the real ceiling. */
const MAIL_CONCURRENCY = 3
const FALLBACK_JOB = 'payment-reminders:students'

export interface ReminderDispatchOptions {
  force?: boolean
  now?: Date
  /** Stop starting new sends after this epoch ms; unsent items are picked up by the next run. */
  deadlineAt?: number
}

export interface ReminderDispatchResult {
  success: boolean
  mode?: 'payments' | 'students'
  skipped?: boolean
  reason?: string
  month: number
  year: number
  processedPayments?: number
  remindersMarked?: number
  sentEmails?: number
  failedEmails?: number
  failures?: Array<{ paymentId: string; recipient: string; reason: string }>
  /** Items left for the next run (time budget or Gmail's daily limit). */
  remaining?: number
  stoppedForLimit?: boolean
}

function getIndiaNowParts(now = new Date()): { year: number; month: number; day: number } {
  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone: INDIAN_TIMEZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  })

  const parts = formatter.formatToParts(now)
  const year = Number(parts.find((part) => part.type === 'year')?.value)
  const month = Number(parts.find((part) => part.type === 'month')?.value)
  const day = Number(parts.find((part) => part.type === 'day')?.value)

  return { year, month, day }
}

function isUnpaidStatus(status: string | null | undefined): boolean {
  const normalized = normalizePaymentStatus(status)
  return normalized !== 'paid' && normalized !== 'refunded'
}

function getDisplayName(fullName: string | null, email: string): string {
  return fullName?.trim() || email
}

const chunk = <T,>(list: T[], size: number): T[][] => Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, i * size + size))

/** Student profiles + parent links + parent profiles, 200 ids per query (a long in.(…) list would blow the URL). */
async function getContactsForStudents(adminClient: Db, studentIds: string[]) {
  const studentMap = new Map<string, ProfileRecord>()
  const parentLinks: ParentStudentLink[] = []
  for (const ids of chunk(studentIds, 200)) {
    const [{ data: rawStudents, error: studentsError }, { data: rawLinks, error: linksError }] = await Promise.all([
      adminClient.from('profiles').select('id, full_name, email, is_active').in('id', ids),
      adminClient.from('parent_student').select('parent_id, student_id, can_receive_notifications').in('student_id', ids),
    ])
    if (studentsError) throw new Error(`Failed to fetch student profiles: ${studentsError.message || 'unknown error'}`)
    if (linksError) throw new Error(`Failed to fetch parent links: ${linksError.message || 'unknown error'}`)
    for (const s of (rawStudents || []) as ProfileRecord[]) studentMap.set(s.id, s)
    parentLinks.push(...((rawLinks || []) as ParentStudentLink[]))
  }

  const parentIds = Array.from(new Set(parentLinks.filter((l) => l.can_receive_notifications).map((l) => l.parent_id)))
  const parentMap = new Map<string, ProfileRecord>()
  for (const ids of chunk(parentIds, 200)) {
    const { data: rawParents, error: parentsError } = await adminClient
      .from('profiles')
      .select('id, full_name, email, is_active')
      .eq('role', 'parent')
      .in('id', ids)
    if (parentsError) throw new Error(`Failed to fetch parent profiles: ${parentsError.message || 'unknown error'}`)
    for (const p of (rawParents || []) as ProfileRecord[]) parentMap.set(p.id, p)
  }

  const linksByStudent = new Map<string, ParentStudentLink[]>()
  for (const link of parentLinks) linksByStudent.set(link.student_id, [...(linksByStudent.get(link.student_id) || []), link])
  return { studentMap, linksByStudent, parentMap }
}

type Recipient = { name: string; studentName: string; reviewUrl: string }

function recipientsFor(
  student: ProfileRecord,
  links: ParentStudentLink[],
  parentMap: Map<string, ProfileRecord>,
  reviewUrl: (role: 'student' | 'parent') => string
): Map<string, Recipient> {
  const recipients = new Map<string, Recipient>()
  const studentName = getDisplayName(student.full_name, student.email)
  recipients.set(student.email.toLowerCase(), { name: studentName, studentName, reviewUrl: reviewUrl('student') })
  for (const link of links) {
    if (!link.can_receive_notifications) continue
    const parent = parentMap.get(link.parent_id)
    if (!parent || !parent.email || !parent.is_active) continue
    recipients.set(parent.email.toLowerCase(), { name: getDisplayName(parent.full_name, parent.email), studentName, reviewUrl: reviewUrl('parent') })
  }
  return recipients
}

/** Gmail's daily limit stops the whole run (thrown past the pool's per-item isolation via this flag). */
class DailyLimitReached extends Error {}

const mailRetryable = (error: unknown) => isTransientError(error) && !isDailyLimitError(error)

/**
 * Sends to every recipient of one item. Returns whether at least one mail went out.
 * Throws DailyLimitReached when Gmail refuses for the day.
 */
async function sendToRecipients(
  recipients: Map<string, Recipient>,
  mail: { month: number | null; year: number | null; amountPaise: number | null; dueDate: string | null },
  failureId: string,
  failures: NonNullable<ReminderDispatchResult['failures']>,
  deadlineAt: number | undefined
): Promise<{ sent: number; any: boolean }> {
  let sent = 0
  for (const [email, recipient] of recipients.entries()) {
    try {
      await withBackoff(
        () =>
          sendPaymentReminderEmail({
            to: email,
            recipientName: recipient.name,
            studentName: recipient.studentName,
            month: mail.month,
            year: mail.year,
            amountPaise: mail.amountPaise,
            dueDate: mail.dueDate,
            appUrl: recipient.reviewUrl,
          }),
        { retries: 2, isRetryable: mailRetryable, deadlineAt }
      )
      sent += 1
    } catch (error) {
      if (isDailyLimitError(error)) throw new DailyLimitReached()
      const message = error instanceof Error ? error.message : 'Unknown mail error'
      failures.push({ paymentId: failureId, recipient: email, reason: message })
    }
  }
  return { sent, any: sent > 0 }
}

/**
 * Monthly fee reminder emails (cron on the 10th–12th IST + admin "Send reminders").
 *
 * - payments mode: unpaid payment rows of the month without reminder_sent_at; each row is stamped right after its
 *   mail goes out, so a timeout, retry or overlapping run never mails it twice and the next run resumes.
 * - students mode (no payment rows were ever reminded this month): active students without a paid entry; each
 *   student is claimed in cron_sent_items (month) before sending, so the fallback is idempotent too.
 * - force (admin): re-sends to everyone currently unpaid, ignoring previous reminders (explicit manual action).
 */
export async function runPaymentReminderDispatch(options: ReminderDispatchOptions = {}): Promise<ReminderDispatchResult> {
  const force = options.force ?? false
  const now = options.now ?? new Date()
  const deadlineAt = options.deadlineAt

  const { year, month, day } = getIndiaNowParts(now)

  if (!isPaymentReminderMailerConfigured()) {
    throw new Error('Email service is not configured. Set GMAIL_USER and GMAIL_APP_PASSWORD.')
  }

  const adminClient = createAdminClient() as Db
  if (!adminClient) {
    throw new Error('Admin client unavailable')
  }

  if (!force && day < DEADLINE_DAY) {
    return { success: true, skipped: true, reason: `Today is before day ${DEADLINE_DAY}; no reminders sent.`, month, year }
  }

  const appUrl = publicAppUrl()
  const buildReviewPayUrl = (role: 'student' | 'parent'): string => {
    const targetPath = role === 'parent' ? '/parent/payments' : '/student/payments'
    return `${appUrl}/login?redirect=${encodeURIComponent(targetPath)}`
  }

  // Keyset pages by id: a large centre's month can exceed PostgREST's 1000-row response cap.
  const rawPayments = await fetchAllByKey<PaymentRecord>((after, size) => {
    let q = adminClient
      .from('payments')
      .select('id, student_id, amount, month, year, due_date, status, reminder_sent_at')
      .eq('year', year)
      .eq('month', month)
    if (!force) q = q.is('reminder_sent_at', null)
    if (after) q = q.gt('id', after)
    return q.order('id', { ascending: true }).limit(size)
  }, 'id').catch((error: Error) => {
    throw new Error(`Failed to fetch payment records: ${error.message || 'unknown error'}`)
  })

  const duePayments = rawPayments.filter((payment) => isUnpaidStatus(payment.status))
  const failures: NonNullable<ReminderDispatchResult['failures']> = []

  if (duePayments.length > 0) {
    const studentIds = Array.from(new Set(duePayments.map((payment) => payment.student_id)))
    const { studentMap, linksByStudent, parentMap } = await getContactsForStudents(adminClient, studentIds)

    let sentEmails = 0
    let remindersMarked = 0
    let stoppedForLimit = false

    const pool = await runPool(
      duePayments,
      MAIL_CONCURRENCY,
      async (payment) => {
        if (stoppedForLimit) return
        const student = studentMap.get(payment.student_id)
        if (!student || !student.email || !student.is_active) return
        const recipients = recipientsFor(student, linksByStudent.get(payment.student_id) || [], parentMap, buildReviewPayUrl)
        try {
          const result = await sendToRecipients(
            recipients,
            { month: payment.month, year: payment.year, amountPaise: payment.amount, dueDate: payment.due_date },
            payment.id,
            failures,
            deadlineAt
          )
          sentEmails += result.sent
          if (!result.any) return
        } catch (error) {
          if (error instanceof DailyLimitReached) {
            stoppedForLimit = true
            return
          }
          throw error
        }
        // Stamp right away: the idempotency marker for retries, overlapping runs and the next day's resume.
        const { error: updateError } = await adminClient.from('payments').update({ reminder_sent_at: new Date().toISOString() }).eq('id', payment.id)
        if (updateError) {
          failures.push({ paymentId: payment.id, recipient: '-', reason: `Reminder sent but not recorded: ${updateError.message}` })
        } else {
          remindersMarked += 1
        }
      },
      {
        deadlineAt,
        onError: (error, payment) =>
          failures.push({ paymentId: payment.id, recipient: '-', reason: error instanceof Error ? error.message : 'Unexpected error' }),
      }
    )

    return {
      success: true,
      mode: 'payments',
      month,
      year,
      processedPayments: duePayments.length,
      remindersMarked,
      sentEmails,
      failedEmails: failures.length,
      failures,
      remaining: stoppedForLimit ? duePayments.length - remindersMarked : duePayments.length - pool.started,
      stoppedForLimit,
    }
  }

  if (!force) {
    // Payment rows were reminded earlier this month (payments mode ran): the fallback must not mail everyone again.
    const { data: reminded } = await adminClient
      .from('payments')
      .select('id')
      .eq('year', year)
      .eq('month', month)
      .not('reminder_sent_at', 'is', null)
      .limit(1)
    if (reminded?.length) {
      return { success: true, skipped: true, reason: 'Reminders for this month were already sent.', month, year }
    }
  }

  const activeStudents = (
    await fetchAllByKey<ProfileRecord & { role?: string }>((after, size) => {
      let q = adminClient.from('profiles').select('id, full_name, email, is_active, role').eq('role', 'student').eq('is_active', true)
      if (after) q = q.gt('id', after)
      return q.order('id', { ascending: true }).limit(size)
    }, 'id').catch((error: Error) => {
      throw new Error(`Failed to fetch active students: ${error.message || 'unknown error'}`)
    })
  ).filter((student) => Boolean(student.email))

  if (activeStudents.length === 0) {
    return { success: true, skipped: true, reason: 'No active students found for reminder processing.', month, year }
  }

  const allMonthPayments = await fetchAllByKey<{ id: string; student_id: string; status: string | null }>((after, size) => {
    let q = adminClient.from('payments').select('id, student_id, status').eq('year', year).eq('month', month)
    if (after) q = q.gt('id', after)
    return q.order('id', { ascending: true }).limit(size)
  }, 'id').catch((error: Error) => {
    throw new Error(`Failed to fetch monthly payment status: ${error.message || 'unknown error'}`)
  })

  const paidStudentIds = new Set(allMonthPayments.filter((payment) => isPaidLikePaymentStatus(payment.status)).map((payment) => payment.student_id))
  const unpaidStudents = activeStudents.filter((student) => !paidStudentIds.has(student.id))

  if (unpaidStudents.length === 0) {
    return { success: true, skipped: true, reason: 'All active students have paid payment entries for this month.', month, year }
  }

  const { linksByStudent, parentMap } = await getContactsForStudents(
    adminClient,
    unpaidStudents.map((student) => student.id)
  )

  const period = `${year}-${String(month).padStart(2, '0')}`
  let sentEmails = 0
  let remindedStudents = 0
  let stoppedForLimit = false

  const pool = await runPool(
    unpaidStudents,
    MAIL_CONCURRENCY,
    async (student) => {
      if (stoppedForLimit) return
      // Claimed before sending (at most once per student per month); forced manual runs are not tracked.
      if (!force && !(await claimItems(adminClient, FALLBACK_JOB, period, [student.id])).has(student.id)) return
      const recipients = recipientsFor(student, linksByStudent.get(student.id) || [], parentMap, buildReviewPayUrl)
      try {
        const result = await sendToRecipients(recipients, { month, year, amountPaise: null, dueDate: null }, `student:${student.id}`, failures, deadlineAt)
        sentEmails += result.sent
        if (result.any) remindedStudents += 1
        else if (!force) await releaseItems(adminClient, FALLBACK_JOB, period, [student.id])
      } catch (error) {
        if (!force) await releaseItems(adminClient, FALLBACK_JOB, period, [student.id])
        if (error instanceof DailyLimitReached) {
          stoppedForLimit = true
          return
        }
        throw error
      }
    },
    {
      deadlineAt,
      onError: (error, student) =>
        failures.push({ paymentId: `student:${student.id}`, recipient: '-', reason: error instanceof Error ? error.message : 'Unexpected error' }),
    }
  )

  return {
    success: true,
    mode: 'students',
    month,
    year,
    processedPayments: unpaidStudents.length,
    remindersMarked: remindedStudents,
    sentEmails,
    failedEmails: failures.length,
    failures,
    remaining: unpaidStudents.length - pool.started,
    stoppedForLimit,
  }
}
