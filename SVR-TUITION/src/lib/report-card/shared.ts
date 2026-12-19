/**
 * Browser-safe report card helpers shared by the tutor / admin workspace (no Node imports: the server-only
 * pieces live in ./data, ./pdf, ./send, ./scope, ./link). Mirrors the Flutter `report_cards_screen.dart` logic.
 */
import { getISTDateParts } from '@/lib/date-utils'

export const MONTH_NAMES = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

export interface ReportMonth {
  month: number
  year: number
}

/** The current IST month and the [count]-1 before it, newest first, so a future month can never be picked. */
export function recentReportMonths(now: Date = new Date(), count = 12): ReportMonth[] {
  const p = getISTDateParts(now)
  const out: ReportMonth[] = []
  for (let i = 0; i < count; i++) {
    const idx = p.month - 1 - i
    out.push({ month: ((idx % 12) + 12) % 12 + 1, year: p.year + Math.floor(idx / 12) })
  }
  return out
}

export const reportMonthLabel = (m: ReportMonth): string => `${MONTH_NAMES[m.month - 1]} ${m.year}`
export const reportMonthKey = (m: ReportMonth): string => `${m.year}-${m.month}`

/** `/api/report-cards/pdf?format=json`: the headline numbers and a 30-day signed PDF link. */
export interface ReportCardSummary {
  link: string
  studentName: string
  monthLabel: string
  feeStatus: string
  grade: string
  summary: string
  attendancePercent: number | null
  averagePercent: number | null
  lateCount: number | null
  lateMinutes: number | null
}

const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null)
const str = (v: unknown, fallback = ''): string => (typeof v === 'string' ? v : v == null ? fallback : String(v))

export function parseReportCardSummary(j: Record<string, unknown>): ReportCardSummary {
  return {
    link: str(j.link),
    studentName: typeof j.studentName === 'string' ? j.studentName : 'Student',
    monthLabel: str(j.monthLabel),
    feeStatus: typeof j.feeStatus === 'string' ? j.feeStatus : '-',
    grade: typeof j.grade === 'string' ? j.grade : '-',
    summary: str(j.summary),
    attendancePercent: num(j.attendancePercent),
    averagePercent: num(j.averagePercent),
    lateCount: num(j.lateCount) == null ? null : Math.trunc(num(j.lateCount)!),
    lateMinutes: num(j.lateMinutes),
  }
}

/** 87 -> "87", 81.5 -> "81.5". */
export const fmtNum = (v: number): string => (Number.isInteger(v) ? String(v) : v.toFixed(1))

/** Prefilled WhatsApp text plus the teacher's optional one-line [note], which lives only in this message. */
export function reportCardWhatsAppMessage(opts: { relation: string; contactName: string; s: ReportCardSummary; note?: string; noteLabel?: string }): string {
  const { relation, contactName, s } = opts
  const noteLabel = opts.noteLabel ?? "Tutor's note"
  const line = (opts.note ?? '').replace(/\s+/g, ' ').trim()
  const late = s.lateCount ?? 0
  const lines: string[] = [
    `${relation === 'Student' ? 'Hi' : 'Dear'} ${contactName},`,
    '',
    `Monthly report card of ${s.studentName} for ${s.monthLabel}:`,
    `• Attendance: ${s.attendancePercent == null ? '-' : `${fmtNum(s.attendancePercent)}%`}`,
  ]
  if (late > 0) lines.push(`• Late arrivals: ${late}${s.lateMinutes == null ? '' : ` (${fmtNum(s.lateMinutes)} min total)`}`)
  lines.push(`• Average score: ${s.averagePercent == null ? '-' : `${fmtNum(s.averagePercent)}% (Grade ${s.grade})`}`, `• Fee: ${s.feeStatus}`)
  if (line) lines.push('', `${noteLabel}: ${line}`)
  lines.push('', `Report card (PDF): ${s.link}`, '', '- SVR Tuition')
  return lines.join('\n')
}

/** Normalise an Indian mobile number to E.164 digits (no plus). Returns null if unusable. */
export function toWhatsAppNumber(raw: string | null | undefined): string | null {
  const digits = (raw ?? '').replace(/\D/g, '')
  if (digits.length === 10) return `91${digits}`
  if (digits.length === 12 && digits.startsWith('91')) return digits
  if (digits.length === 11 && digits.startsWith('0')) return `91${digits.slice(1)}`
  return digits.length >= 11 ? digits : null
}

import { isStagingWhatsAppBlocked } from '@/lib/staging-guard'

/** `https://wa.me/<number>?text=…`, or null when the number is unusable or blocked in staging. */
export function whatsAppLink(phone: string | null | undefined, text: string): string | null {
  if (isStagingWhatsAppBlocked()) return null
  const n = toWhatsAppNumber(phone)
  return n ? `https://wa.me/${n}?text=${encodeURIComponent(text)}` : null
}

/** A failed `/api/...` call: the HTTP status and the decoded JSON body (when any). */
export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
    public body: unknown = null
  ) {
    super(message)
    this.name = 'ApiError'
  }
}

/** Roster / send / pdf answer 404 or `code: 'unavailable'` until the report-card migration is deployed. */
export function isUnavailableError(e: unknown): boolean {
  if (!(e instanceof ApiError)) return false
  if (e.status === 404) return true
  const b = e.body
  return typeof b === 'object' && b !== null && (b as { code?: unknown }).code === 'unavailable'
}

export interface EmailRun {
  total: number
  sent: number
  skipped: number
  failed: number
  remaining: number
  stoppedForLimit: boolean
  failures: string[]
}

export const emptyEmailRun = (): EmailRun => ({ total: 0, sent: 0, skipped: 0, failed: 0, remaining: 0, stoppedForLimit: false, failures: [] })
export const emailRunDone = (r: EmailRun): number => r.total - r.remaining

/**
 * Calls [chunk] with the previous cursor until nothing remains. Stops early on Gmail's daily limit, when a call
 * makes no progress, or when [cancelled] turns true. A 429 (another sender holds the month's lock) waits
 * `retryAfter` seconds (cancelable each second), then retries the same cursor.
 */
export async function runEmailChunks(
  chunk: (cursor: string | null) => Promise<Record<string, unknown>>,
  opts: {
    onProgress?: (run: EmailRun) => void
    onWait?: (seconds: number) => void
    cancelled?: () => boolean
    wait?: (ms: number) => Promise<void>
  } = {}
): Promise<EmailRun> {
  let run = emptyEmailRun()
  let cursor: string | null = null
  let retries = 0
  const stop = () => opts.cancelled?.() ?? false
  const wait = opts.wait ?? ((ms: number) => new Promise<void>((r) => setTimeout(r, ms)))
  for (;;) {
    let c: Record<string, unknown>
    try {
      c = await chunk(cursor)
    } catch (e) {
      if (!(e instanceof ApiError) || e.status !== 429 || ++retries > 10) throw e
      const b = e.body as { retryAfter?: unknown } | null
      const raw = typeof b?.retryAfter === 'number' ? b.retryAfter : 30
      const secs = Math.min(120, Math.max(1, Math.trunc(raw)))
      opts.onWait?.(secs)
      for (let i = 0; i < secs; i++) {
        if (stop()) return run
        await wait(1000)
      }
      if (stop()) return run
      continue
    }
    retries = 0
    const n = (k: string) => (typeof c[k] === 'number' ? Math.trunc(c[k] as number) : 0)
    const failures = Array.isArray(c.failures) ? c.failures : []
    run = {
      total: n('total'),
      sent: run.sent + n('sent'),
      skipped: run.skipped + n('skipped'),
      failed: run.failed + n('failed'),
      remaining: n('remaining'),
      stoppedForLimit: c.stoppedForLimit === true,
      failures: [
        ...run.failures,
        ...failures
          .filter((f): f is Record<string, unknown> => typeof f === 'object' && f !== null)
          .map((f) => `${f.name ?? 'Student'}: ${f.reason ?? 'failed'}`),
      ],
    }
    opts.onProgress?.(run)
    const rawCursor = typeof c.cursor === 'string' ? c.cursor : ''
    const next = rawCursor || null
    if (run.remaining <= 0 || run.stoppedForLimit || next === cursor || stop()) return run
    cursor = next
  }
}

export interface RosterStudent {
  id: string
  name: string
}

export interface RosterTarget {
  studentId: string
  phone: string
  contactName: string
  relation: string
  sent: boolean
  /** `studentId|phone`: the key the optimistic "sent here" set uses. */
  key: string
}

export interface Roster {
  students: RosterStudent[]
  targets: Record<string, RosterTarget[]>
  /** Every WhatsApp number in the roster. */
  queue: number
  emailed: number
  tracking: boolean
}

export function parseRoster(j: Record<string, unknown>): Roster {
  const students: RosterStudent[] = []
  for (const s of Array.isArray(j.students) ? j.students : []) {
    if (typeof s !== 'object' || s === null) continue
    const row = s as Record<string, unknown>
    const name = typeof row.name === 'string' && row.name.trim() ? row.name : 'Student'
    students.push({ id: str(row.id), name })
  }
  const targets: Record<string, RosterTarget[]> = {}
  let queue = 0
  for (const w of Array.isArray(j.whatsapp) ? j.whatsapp : []) {
    if (typeof w !== 'object' || w === null) continue
    const row = w as Record<string, unknown>
    const studentId = str(row.studentId)
    const phone = str(row.phone)
    const contactName =
      typeof row.contactName === 'string' && row.contactName.trim() ? row.contactName : typeof row.studentName === 'string' ? row.studentName : 'Student'
    const relation = typeof row.relation === 'string' && row.relation ? row.relation : 'Parent'
    const t: RosterTarget = { studentId, phone, contactName, relation, sent: row.sent === true, key: `${studentId}|${phone}` }
    ;(targets[studentId] ??= []).push(t)
    queue++
  }
  return { students, targets, queue, emailed: typeof j.emailed === 'number' ? Math.trunc(j.emailed) : 0, tracking: j.tracking !== false }
}
