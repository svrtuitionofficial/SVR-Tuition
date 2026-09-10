import { createAdminClient } from '@/lib/supabase/admin'
import { isPaymentReminderMailerConfigured, sendPaymentReminderEmail } from '@/lib/gmail-reminders'
import { isPaidLikePaymentStatus, normalizePaymentStatus } from '@/lib/payment-status'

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

const INDIAN_TIMEZONE = 'Asia/Kolkata'
const DEADLINE_DAY = 10

export interface ReminderDispatchOptions {
  force?: boolean
  now?: Date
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

export async function runPaymentReminderDispatch(
  options: ReminderDispatchOptions = {}
): Promise<ReminderDispatchResult> {
  const force = options.force ?? false
  const now = options.now ?? new Date()
  const nowIso = now.toISOString()

  const { year, month, day } = getIndiaNowParts(now)

  if (!isPaymentReminderMailerConfigured()) {
    throw new Error('Email service is not configured. Set GMAIL_USER and GMAIL_APP_PASSWORD.')
  }

  const adminClient = createAdminClient()
  if (!adminClient) {
    throw new Error('Admin client unavailable')
  }

  if (!force && day < DEADLINE_DAY) {
    return {
      success: true,
      skipped: true,
      reason: `Today is before day ${DEADLINE_DAY}; no reminders sent.`,
      month,
      year,
    }
  }

  const appUrl = process.env.NEXT_PUBLIC_APP_URL || 'http://localhost:3000'
  const buildReviewPayUrl = (role: 'student' | 'parent'): string => {
    const targetPath = role === 'parent' ? '/parent/payments' : '/student/payments'
    return `${appUrl}/login?redirect=${encodeURIComponent(targetPath)}`
  }

  let duePaymentsQuery = (adminClient as any)
    .from('payments')
    .select('id, student_id, amount, month, year, due_date, status, reminder_sent_at')
    .eq('year', year)
    .eq('month', month)

  if (!force) {
    duePaymentsQuery = duePaymentsQuery.is('reminder_sent_at', null)
  }

  const { data: rawPayments, error: paymentsError } = await duePaymentsQuery

  if (paymentsError) {
    throw new Error(`Failed to fetch payment records: ${paymentsError.message || 'unknown error'}`)
  }

  const duePayments = ((rawPayments || []) as PaymentRecord[]).filter((payment) => isUnpaidStatus(payment.status))

  const getContactsForStudents = async (studentIds: string[]) => {
    const { data: rawStudents, error: studentsError } = await (adminClient as any)
      .from('profiles')
      .select('id, full_name, email, is_active')
      .in('id', studentIds)

    if (studentsError) {
      throw new Error(`Failed to fetch student profiles: ${studentsError.message || 'unknown error'}`)
    }

    const studentMap = new Map(((rawStudents || []) as ProfileRecord[]).map((student) => [student.id, student]))

    const { data: rawLinks, error: linksError } = await (adminClient as any)
      .from('parent_student')
      .select('parent_id, student_id, can_receive_notifications')
      .in('student_id', studentIds)

    if (linksError) {
      throw new Error(`Failed to fetch parent links: ${linksError.message || 'unknown error'}`)
    }

    const parentLinks = (rawLinks || []) as ParentStudentLink[]
    const parentIds = Array.from(
      new Set(
        parentLinks
          .filter((link) => link.can_receive_notifications)
          .map((link) => link.parent_id)
      )
    )

    let parentMap = new Map<string, ProfileRecord>()

    if (parentIds.length > 0) {
      const { data: rawParents, error: parentsError } = await (adminClient as any)
        .from('profiles')
        .select('id, full_name, email, is_active')
        .eq('role', 'parent')
        .in('id', parentIds)

      if (parentsError) {
        throw new Error(`Failed to fetch parent profiles: ${parentsError.message || 'unknown error'}`)
      }

      parentMap = new Map(((rawParents || []) as ProfileRecord[]).map((parent) => [parent.id, parent]))
    }

    return { studentMap, parentLinks, parentMap }
  }

  if (duePayments.length > 0) {
    const studentIds = Array.from(new Set(duePayments.map((payment) => payment.student_id)))
    const { studentMap, parentLinks, parentMap } = await getContactsForStudents(studentIds)

    const sentPaymentIds: string[] = []
    const failures: Array<{ paymentId: string; recipient: string; reason: string }> = []
    let sentEmails = 0

    for (const payment of duePayments) {
      const student = studentMap.get(payment.student_id)

      if (!student || !student.email || !student.is_active) {
        continue
      }

      const recipients = new Map<string, { name: string; studentName: string; reviewUrl: string }>()
      const studentName = getDisplayName(student.full_name, student.email)

      recipients.set(student.email.toLowerCase(), {
        name: studentName,
        studentName,
        reviewUrl: buildReviewPayUrl('student'),
      })

      for (const link of parentLinks) {
        if (link.student_id !== payment.student_id || !link.can_receive_notifications) {
          continue
        }

        const parent = parentMap.get(link.parent_id)
        if (!parent || !parent.email || !parent.is_active) {
          continue
        }

        recipients.set(parent.email.toLowerCase(), {
          name: getDisplayName(parent.full_name, parent.email),
          studentName,
          reviewUrl: buildReviewPayUrl('parent'),
        })
      }

      let paymentHadSuccessfulEmail = false

      for (const [email, recipient] of recipients.entries()) {
        try {
          await sendPaymentReminderEmail({
            to: email,
            recipientName: recipient.name,
            studentName: recipient.studentName,
            month: payment.month,
            year: payment.year,
            amountPaise: payment.amount,
            dueDate: payment.due_date,
            appUrl: recipient.reviewUrl,
          })

          sentEmails += 1
          paymentHadSuccessfulEmail = true
        } catch (error) {
          const message = error instanceof Error ? error.message : 'Unknown mail error'
          failures.push({ paymentId: payment.id, recipient: email, reason: message })
        }
      }

      if (paymentHadSuccessfulEmail) {
        sentPaymentIds.push(payment.id)
      }
    }

    if (sentPaymentIds.length > 0) {
      const { error: updateError } = await (adminClient as any)
        .from('payments')
        .update({ reminder_sent_at: nowIso })
        .in('id', sentPaymentIds)

      if (updateError) {
        throw new Error(`Failed to update reminder metadata: ${updateError.message || 'unknown error'}`)
      }
    }

    return {
      success: true,
      mode: 'payments',
      month,
      year,
      processedPayments: duePayments.length,
      remindersMarked: sentPaymentIds.length,
      sentEmails,
      failedEmails: failures.length,
      failures,
    }
  }

  const { data: rawStudents, error: studentsError } = await (adminClient as any)
    .from('profiles')
    .select('id, full_name, email, is_active, role')
    .eq('role', 'student')
    .eq('is_active', true)

  if (studentsError) {
    throw new Error(`Failed to fetch active students: ${studentsError.message || 'unknown error'}`)
  }

  const activeStudents = ((rawStudents || []) as Array<ProfileRecord & { role?: string }>).filter(
    (student) => Boolean(student.email)
  )

  if (activeStudents.length === 0) {
    return {
      success: true,
      skipped: true,
      reason: 'No active students found for reminder processing.',
      month,
      year,
    }
  }

  const { data: allMonthPayments, error: allMonthPaymentsError } = await (adminClient as any)
    .from('payments')
    .select('student_id, status')
    .eq('year', year)
    .eq('month', month)

  if (allMonthPaymentsError) {
    throw new Error(`Failed to fetch monthly payment status: ${allMonthPaymentsError.message || 'unknown error'}`)
  }

  const paidStudentIds = new Set(
    ((allMonthPayments || []) as Array<{ student_id: string; status: string | null }>)
      .filter((payment) => isPaidLikePaymentStatus(payment.status))
      .map((payment) => payment.student_id)
  )

  const unpaidStudents = activeStudents.filter((student) => !paidStudentIds.has(student.id))

  if (unpaidStudents.length === 0) {
    return {
      success: true,
      skipped: true,
      reason: 'All active students have paid payment entries for this month.',
      month,
      year,
    }
  }

  const fallbackStudentIds = unpaidStudents.map((student) => student.id)
  const { parentLinks, parentMap } = await getContactsForStudents(fallbackStudentIds)

  const failures: Array<{ paymentId: string; recipient: string; reason: string }> = []
  let sentEmails = 0
  let remindedStudents = 0

  const fallbackStudentMap = new Map(unpaidStudents.map((student) => [student.id, student]))

  for (const student of unpaidStudents) {
    const recipients = new Map<string, { name: string; studentName: string; reviewUrl: string }>()
    const studentName = getDisplayName(student.full_name, student.email)

    recipients.set(student.email.toLowerCase(), {
      name: studentName,
      studentName,
      reviewUrl: buildReviewPayUrl('student'),
    })

    for (const link of parentLinks) {
      if (link.student_id !== student.id || !link.can_receive_notifications) {
        continue
      }

      const parent = parentMap.get(link.parent_id)
      if (!parent || !parent.email || !parent.is_active) {
        continue
      }

      recipients.set(parent.email.toLowerCase(), {
        name: getDisplayName(parent.full_name, parent.email),
        studentName,
        reviewUrl: buildReviewPayUrl('parent'),
      })
    }

    let studentHadSuccessfulEmail = false

    for (const [email, recipient] of recipients.entries()) {
      try {
        await sendPaymentReminderEmail({
          to: email,
          recipientName: recipient.name,
          studentName: recipient.studentName,
          month,
          year,
          amountPaise: null,
          dueDate: null,
          appUrl: recipient.reviewUrl,
        })

        sentEmails += 1
        studentHadSuccessfulEmail = true
      } catch (error) {
        const message = error instanceof Error ? error.message : 'Unknown mail error'
        const fallbackPaymentId = `student:${fallbackStudentMap.get(student.id)?.id || student.id}`
        failures.push({ paymentId: fallbackPaymentId, recipient: email, reason: message })
      }
    }

    if (studentHadSuccessfulEmail) {
      remindedStudents += 1
    }
  }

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
  }
}
