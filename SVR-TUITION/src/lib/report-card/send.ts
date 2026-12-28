import nodemailer from 'nodemailer'
import { buildReportCardPdf } from './pdf'
import { loadReportCardData, type Db, type ReportCardData } from './data'
import { dedupeRecipients, isDailyLimitError, isDeliverableEmail } from '@/lib/gmail-reminders'
import { isStagingEmailBlocked } from '@/lib/staging-guard'

/** Same Gmail SMTP account as the fee reminders (src/lib/gmail-reminders.ts). */
const mailUser = () => process.env.GMAIL_USER || ''
const mailPass = () => process.env.GMAIL_APP_PASSWORD || ''
export const isReportCardMailerConfigured = () => !isStagingEmailBlocked() && Boolean(mailUser() && mailPass())

let transporter: ReturnType<typeof nodemailer.createTransport> | null = null
function getTransporter() {
  if (isStagingEmailBlocked()) {
    throw new Error('Outbound report card email is blocked in staging sandbox')
  }
  transporter ??= nodemailer.createTransport({ service: 'gmail', auth: { user: mailUser(), pass: mailPass() } })
  return transporter
}

/** Thrown when report_card_sends does not exist yet: without it a run could not be resumed or kept idempotent. */
export class ReportCardsUnavailableError extends Error {
  constructor() {
    super('Report cards need the latest database update (20260929_report_cards.sql).')
  }
}

export { dedupeRecipients, isDailyLimitError, isDeliverableEmail }

/** Student + linked parents (who accept notifications), active accounts only. */
export async function loadStudentRecipients(db: Db, studentId: string, studentEmail: string | null): Promise<string[]> {
  const { data: links } = await db.from('parent_student').select('parent_id, can_receive_notifications').eq('student_id', studentId)
  const parentIds = ((links ?? []) as Array<{ parent_id: string; can_receive_notifications: boolean | null }>)
    .filter((l) => l.can_receive_notifications !== false)
    .map((l) => l.parent_id)
  let parentEmails: string[] = []
  if (parentIds.length) {
    const { data: parents } = await db.from('profiles').select('email, is_active').in('id', parentIds)
    parentEmails = ((parents ?? []) as Array<{ email: string | null; is_active: boolean | null }>).filter((p) => p.is_active !== false).map((p) => p.email ?? '')
  }
  return dedupeRecipients([studentEmail, ...parentEmails])
}

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!)

export function reportCardFileName(d: Pick<ReportCardData, 'studentName' | 'monthLabel'>): string {
  const base = `Report-Card-${d.studentName}-${d.monthLabel}`.replace(/[^a-zA-Z0-9 _-]/g, '').trim().replace(/\s+/g, '-')
  return `${base || 'Report-Card'}.pdf`
}

export async function sendReportCardEmail(to: string[], d: ReportCardData, pdf: Uint8Array): Promise<void> {
  if (isStagingEmailBlocked()) {
    console.info(`[STAGING SANDBOX] Blocked report card email for ${d.studentName} (${d.monthLabel})`)
    return
  }
  const from = mailUser()
  const text = [
    'Dear Parent / Student,',
    '',
    `Please find attached the monthly report card of ${d.studentName} for ${d.monthLabel}.`,
    '',
    d.summary,
    '',
    'Thank you,',
    'SVR Tuition Team',
  ].join('\n')
  const kpi = (label: string, value: string) =>
    `<td style="padding:12px 10px;background:#f9fafb;border:1px solid #e5e7eb;border-radius:8px;text-align:center;width:25%;">
      <div style="font-size:18px;font-weight:700;color:#111827;">${esc(value)}</div>
      <div style="font-size:11px;color:#6b7280;text-transform:uppercase;letter-spacing:.5px;">${esc(label)}</div></td>`
  const pct = (v: number | null) => (v == null ? '-' : `${v}%`)
  const html = `
  <div style="background:#f3f4f6;padding:24px 12px;font-family:Arial,Helvetica,sans-serif;">
    <div style="max-width:600px;margin:0 auto;background:#ffffff;border-radius:12px;overflow:hidden;border:1px solid #e5e7eb;">
      <div style="background:#0b0b0f;padding:22px 24px;border-bottom:3px solid #c9a227;">
        <div style="color:#ffffff;font-size:20px;font-weight:700;letter-spacing:.5px;">SVR TUITION</div>
        <div style="color:#c9a227;font-size:13px;margin-top:2px;">Monthly Progress Report · ${esc(d.monthLabel)}</div>
      </div>
      <div style="padding:22px 24px;color:#374151;font-size:14px;line-height:1.6;">
        <p style="margin:0 0 12px;">Dear Parent / Student,</p>
        <p style="margin:0 0 16px;">The monthly report card of <strong style="color:#111827;">${esc(d.studentName)}</strong> for <strong>${esc(d.monthLabel)}</strong> is attached as a PDF.</p>
        <table role="presentation" cellspacing="6" cellpadding="0" style="width:100%;border-collapse:separate;margin:0 0 16px;"><tr>
          ${kpi('Attendance', pct(d.attendance?.percent ?? null))}${kpi('Average', pct(d.overallPercent ?? null))}${kpi('Grade', d.grade ?? '-')}${kpi('Fee', d.fee?.label ?? '-')}
        </tr></table>
        <div style="background:#fbf6e6;border-left:4px solid #c9a227;padding:12px 14px;border-radius:6px;margin:0 0 16px;">${esc(d.summary)}</div>
        <p style="margin:0;">Thank you,<br /><strong>SVR Tuition Team</strong></p>
      </div>
      <div style="padding:12px 24px;background:#f9fafb;color:#9ca3af;font-size:11px;border-top:1px solid #e5e7eb;">This is an automated message from SVR Tuition. Please reply to this email if anything looks wrong.</div>
    </div>
  </div>`
  await getTransporter().sendMail({
    from: `SVR Tuition <${from}>`,
    to,
    subject: `Monthly Report Card - ${d.studentName} - ${d.monthLabel}`,
    text,
    html,
    attachments: [{ filename: reportCardFileName(d), content: Buffer.from(pdf), contentType: 'application/pdf' }],
  })
}

export interface EmailRunResult {
  sent: number
  skipped: number
  failed: number
  /** Students consumed from the front of the list (sent, skipped or failed). */
  processed: number
  stoppedForLimit: boolean
  failures: Array<{ studentId: string; name: string; reason: string }>
}

const MISSING_TABLE = /42P01|PGRST205|report_card_sends/

/**
 * Student ids that already have an emailed report card for the month (whole month, no id filter: a long
 * `in.(…)` list would blow the URL). [statuses] adds 'skipped' (no valid email) for the cron, so its daily
 * resume runs do not re-check the same students. Throws [ReportCardsUnavailableError] when the table is missing.
 */
export async function alreadyEmailed(db: Db, month: number, year: number, statuses: string[] = ['sent']): Promise<Set<string>> {
  const PAGE = 1000
  const ids = new Set<string>()
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await db
      .from('report_card_sends')
      .select('student_id')
      .eq('channel', 'email')
      .in('status', statuses)
      .eq('month', month)
      .eq('year', year)
      .order('id')
      .range(from, from + PAGE - 1)
    if (error) {
      if (MISSING_TABLE.test(`${error.code ?? ''} ${error.message ?? ''}`)) throw new ReportCardsUnavailableError()
      throw new Error(error.message || 'Could not read report card history')
    }
    const page = (data ?? []) as Array<{ student_id: string }>
    for (const r of page) ids.add(r.student_id)
    if (page.length < PAGE) return ids
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

/**
 * Emails report cards to [studentIds] in order until [deadlineAt] (ms epoch), ~1 message/second.
 * Students already emailed for the month are skipped (idempotent: the cron never mails a month twice).
 * A Gmail daily-limit error stops the run without consuming that student, so the next run resumes there.
 */
export async function runReportCardEmails(
  db: Db,
  opts: { studentIds: string[]; month: number; year: number; sentBy: string | null; deadlineAt: number; minGapMs?: number; skipNoEmail?: boolean; force?: boolean }
): Promise<EmailRunResult> {
  if (!isReportCardMailerConfigured()) throw new Error('Email service is not configured. Set GMAIL_USER and GMAIL_APP_PASSWORD.')
  // [force]: an explicit resend picked by staff (a corrected mark, a parent who lost the mail). Still checks the table
  // exists so every send is recorded.
  const emailed = await alreadyEmailed(db, opts.month, opts.year, opts.skipNoEmail ? ['sent', 'skipped'] : ['sent'])
  const done = opts.force ? new Set<string>() : emailed
  const result: EmailRunResult = { sent: 0, skipped: 0, failed: 0, processed: 0, stoppedForLimit: false, failures: [] }
  const gap = opts.minGapMs ?? 1000
  let lastSend = 0

  const record = async (studentId: string, status: 'sent' | 'failed' | 'skipped', recipient: string | null, error: string | null) => {
    const { error: e } = await db.from('report_card_sends').insert({
      student_id: studentId,
      month: opts.month,
      year: opts.year,
      channel: 'email',
      status,
      recipient,
      error,
      sent_by: opts.sentBy,
    })
    if (e) console.error('[report-cards] history insert failed:', e)
  }

  for (const studentId of opts.studentIds) {
    if (Date.now() >= opts.deadlineAt) break
    if (done.has(studentId)) {
      result.skipped++
      result.processed++
      continue
    }

    let name = 'Student'
    try {
      const data = await loadReportCardData(db, studentId, opts.month, opts.year)
      if (!data) {
        result.skipped++
        result.processed++
        continue
      }
      name = data.studentName
      const to = await loadStudentRecipients(db, studentId, data.studentEmail)
      if (!to.length) {
        result.skipped++
        result.processed++
        result.failures.push({ studentId, name, reason: 'No valid email for the student or linked parents' })
        await record(studentId, 'skipped', null, 'No valid email')
        continue
      }
      const pdf = await buildReportCardPdf(data)
      await sleep(Math.max(0, lastSend + gap - Date.now()))
      lastSend = Date.now()
      await sendReportCardEmail(to, data, pdf)
      result.sent++
      result.processed++
      await record(studentId, 'sent', to.join(', '), null)
    } catch (error) {
      if (isDailyLimitError(error)) {
        result.stoppedForLimit = true
        break
      }
      const reason = error instanceof Error ? error.message : 'Unknown error'
      console.error('[report-cards] send failed:', studentId, error)
      result.failed++
      result.processed++
      result.failures.push({ studentId, name, reason })
      await record(studentId, 'failed', null, reason.slice(0, 500))
    }
  }
  return result
}
