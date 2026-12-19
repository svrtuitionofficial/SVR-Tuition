import nodemailer from 'nodemailer'
import { isStagingEmailBlocked } from '@/lib/staging-guard'

interface PaymentReminderEmailInput {
  to: string
  recipientName: string
  studentName: string
  month: number | null
  year: number | null
  amountPaise?: number | null
  dueDate: string | null
  appUrl: string
}

let cachedTransporter: ReturnType<typeof nodemailer.createTransport> | null = null

function getMonthLabel(month: number | null, year: number | null): string {
  if (!month || !year) return 'this month'

  return new Date(year, month - 1, 1).toLocaleString('en-IN', {
    month: 'long',
    year: 'numeric',
    timeZone: 'Asia/Kolkata',
  })
}

function formatAmountInr(amountPaise: number): string {
  return `₹${(amountPaise / 100).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
}

function getMailerUser(): string {
  return process.env.GMAIL_USER || ''
}

function getMailerPassword(): string {
  return process.env.GMAIL_APP_PASSWORD || ''
}

export function isPaymentReminderMailerConfigured(): boolean {
  if (isStagingEmailBlocked()) return false
  return Boolean(getMailerUser() && getMailerPassword())
}

function getTransporter(): ReturnType<typeof nodemailer.createTransport> {
  if (isStagingEmailBlocked()) {
    throw new Error('Outbound email is blocked in staging sandbox')
  }

  if (cachedTransporter) {
    return cachedTransporter
  }

  const user = getMailerUser()
  const pass = getMailerPassword()

  if (!user || !pass) {
    throw new Error('Gmail reminder configuration missing. Set GMAIL_USER and GMAIL_APP_PASSWORD.')
  }

  cachedTransporter = nodemailer.createTransport({
    service: 'gmail',
    auth: {
      user,
      pass,
    },
  })

  return cachedTransporter
}

export async function sendPaymentReminderEmail(input: PaymentReminderEmailInput): Promise<void> {
  if (isStagingEmailBlocked()) {
    console.info(`[STAGING SANDBOX] Blocked payment reminder email for ${input.studentName}`)
    return
  }
  const transporter = getTransporter()
  const from = getMailerUser()

  const monthLabel = getMonthLabel(input.month, input.year)
  const amountPaise = input.amountPaise
  const hasAmount = typeof amountPaise === 'number' && amountPaise > 0
  const amountLabel = hasAmount ? formatAmountInr(amountPaise) : null
  const dueLabel = input.dueDate
    ? new Date(input.dueDate).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })
    : '10th of this month'

  const subject = `Friendly Reminder: Tuition Fee Pending for ${monthLabel}`
  const text = [
    `Dear ${input.recipientName},`,
    '',
    `This is a gentle reminder that the tuition fee for ${input.studentName} (${monthLabel}) appears to be pending.`,
    ...(amountLabel ? [`Amount due: ${amountLabel}`] : []),
    `Due date: ${dueLabel}`,
    '',
    `Please complete the payment at your convenience to avoid any interruption in services.`,
    `You can review and pay from: ${input.appUrl}`,
    '',
    'If you have already made the payment, please ignore this reminder.',
    '',
    'Thank you,',
    'SVR Tuition Team',
  ].join('\n')

  const html = `
    <div style="font-family: Arial, sans-serif; line-height: 1.6; color: #1f2937;">
      <p>Dear ${input.recipientName},</p>
      <p>
        This is a gentle reminder that the tuition fee for
        <strong>${input.studentName}</strong> (<strong>${monthLabel}</strong>) appears to be pending.
      </p>
      <p>
        ${amountLabel ? `<strong>Amount due:</strong> ${amountLabel}<br />` : ''}
        <strong>Due date:</strong> ${dueLabel}
      </p>
      <p>
        Please complete the payment at your convenience to avoid any interruption in services.
      </p>
      <p>
        <a href="${input.appUrl}" style="display:inline-block;padding:10px 14px;background:#2563eb;color:#ffffff;text-decoration:none;border-radius:6px;">
          Review And Pay
        </a>
      </p>
      <p style="color:#6b7280;">If you have already made the payment, please ignore this reminder.</p>
      <p>Thank you,<br />SVR Tuition Team</p>
    </div>
  `

  const info = await transporter.sendMail({
    from: `SVR Tuition <${from}>`,
    to: input.to,
    subject,
    text,
    html,
  })

  const normalizedTarget = input.to.trim().toLowerCase()
  const acceptedRecipients = ((info.accepted || []) as any[])
    .map((recipient) => (typeof recipient === 'string' ? recipient : recipient?.address || ''))
    .map((recipient) => String(recipient).trim().toLowerCase())
  const rejectedRecipients = ((info.rejected || []) as any[])
    .map((recipient) => (typeof recipient === 'string' ? recipient : recipient?.address || ''))
    .map((recipient) => String(recipient).trim().toLowerCase())

  if (!acceptedRecipients.includes(normalizedTarget)) {
    const rejectedLabel = rejectedRecipients.length > 0 ? rejectedRecipients.join(', ') : 'none reported'
    throw new Error(`Mail server did not accept recipient ${input.to}. Rejected: ${rejectedLabel}.`)
  }
}

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[a-z]{2,}$/i
const PLACEHOLDER_DOMAINS = /(^|\.)(example\.(com|org|net)|invalid|test|local|localhost|placeholder\.[a-z]+)$/i
const PLACEHOLDER_USERS = /^(no-?email|noreply|no-reply|none|na|test|dummy|placeholder)\d*$/i

/** Real, mailable addresses only: skips blanks, typos and placeholder accounts created without an email. */
export function isDeliverableEmail(email: string | null | undefined): boolean {
  const e = (email ?? '').trim()
  if (!EMAIL_RE.test(e)) return false
  const [user, domain] = e.toLowerCase().split('@')
  return !PLACEHOLDER_DOMAINS.test(domain) && !PLACEHOLDER_USERS.test(user)
}

/** Trimmed, lower-cased, deliverable, first occurrence wins. */
export function dedupeRecipients(emails: Array<string | null | undefined>): string[] {
  const out: string[] = []
  for (const raw of emails) {
    const e = (raw ?? '').trim().toLowerCase()
    if (isDeliverableEmail(e) && !out.includes(e)) out.push(e)
  }
  return out
}

const escapeHtml = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!)

/** Plain notice (announcements, late-arrival alerts) from the same Gmail account; the body is escaped. */
export async function sendNoticeEmail(input: { to: string; subject: string; text: string; appUrl?: string | null }): Promise<void> {
  if (isStagingEmailBlocked()) {
    console.info(`[STAGING SANDBOX] Blocked notice email (${input.subject.slice(0, 80)})`)
    return
  }
  const from = getMailerUser()
  const paragraphs = input.text.split(/\n{2,}/).map((p) => `<p>${escapeHtml(p).replace(/\n/g, '<br />')}</p>`).join('')
  const button = input.appUrl
    ? `<p><a href="${escapeHtml(input.appUrl)}" style="display:inline-block;padding:10px 14px;background:#2563eb;color:#ffffff;text-decoration:none;border-radius:6px;">Open SVR Tuition</a></p>`
    : ''
  await getTransporter().sendMail({
    from: `SVR Tuition <${from}>`,
    to: input.to,
    subject: input.subject.slice(0, 150),
    text: [input.text, '', input.appUrl ? `Open the app: ${input.appUrl}` : null, 'SVR Tuition Team'].filter((l) => l !== null).join('\n'),
    html: `<div style="font-family: Arial, sans-serif; line-height: 1.6; color: #1f2937;">${paragraphs}${button}<p>Thank you,<br />SVR Tuition Team</p></div>`,
  })
}

/** Gmail's "Daily user sending limit exceeded" (550 5.4.5) and friends: stop the run, retry tomorrow. */
export function isDailyLimitError(error: unknown): boolean {
  const e = error as { responseCode?: number; response?: string; message?: string } | null
  const text = `${e?.response ?? ''} ${e?.message ?? ''}`.toLowerCase()
  return /5\.4\.5|daily user sending limit|sending limit exceeded|quota exceeded|too many messages/.test(text) || (e?.responseCode === 421 && /limit|quota/.test(text))
}
