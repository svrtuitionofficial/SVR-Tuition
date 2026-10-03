/**
 * Signed, time-limited links to one student's report card PDF (`/api/report-cards/pdf?...&token=`), so a
 * parent who received the link on WhatsApp can open it without an account. HMAC over the student + month +
 * expiry; nothing is stored. Same secret as the file-access tokens (FILE_ACCESS_SECRET).
 */
import { createHmac, randomBytes, timingSafeEqual } from 'crypto'

export const REPORT_CARD_LINK_DAYS = 30

let devFallbackSecret: string | null = null

function secret(): string | null {
  const configured = process.env.FILE_ACCESS_SECRET?.trim()
  if (configured) return configured
  if (process.env.NODE_ENV === 'production') return null
  devFallbackSecret ??= randomBytes(32).toString('hex')
  return devFallbackSecret
}

export interface ReportCardLinkClaims {
  studentId: string
  month: number
  year: number
  /** ms epoch */
  expiresAt: number
}

const sign = (key: string, parts: string) => createHmac('sha256', key).update(parts).digest('base64url')

/** `studentId.month.year.expiresAt.signature`, or null when no secret is configured (then no public link). */
export function signReportCardLink(c: Omit<ReportCardLinkClaims, 'expiresAt'>, opts: { now?: number; days?: number } = {}): string | null {
  const key = secret()
  if (!key) return null
  const expiresAt = (opts.now ?? Date.now()) + (opts.days ?? REPORT_CARD_LINK_DAYS) * 24 * 60 * 60 * 1000
  const parts = `${c.studentId}.${c.month}.${c.year}.${expiresAt}`
  return `${parts}.${sign(key, parts)}`
}

export function verifyReportCardLink(token: string | null | undefined, now = Date.now()): ReportCardLinkClaims | null {
  const key = secret()
  if (!key || !token) return null
  const bits = token.split('.')
  if (bits.length !== 5) return null
  const [studentId, m, y, e, sig] = bits
  const month = Number(m)
  const year = Number(y)
  const expiresAt = Number(e)
  if (!studentId || !Number.isInteger(month) || !Number.isInteger(year) || !Number.isFinite(expiresAt)) return null
  if (now > expiresAt) return null
  const expected = Buffer.from(sign(key, `${studentId}.${m}.${y}.${e}`))
  const given = Buffer.from(sig)
  if (expected.length !== given.length || !timingSafeEqual(expected, given)) return null
  return { studentId, month, year, expiresAt }
}
