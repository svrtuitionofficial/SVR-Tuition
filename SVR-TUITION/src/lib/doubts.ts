/**
 * Doubt Desk — pure helpers shared by the queue, the thread and the batch FAQ (port of
 * `lib/screens/shared/doubts_screen.dart` + `lib/components/doubts/batch_faq.dart` in the Flutter app).
 */

import { formatDisplayDateIST } from '@/lib/date-utils'

export type DoubtStatus = 'open' | 'resolved'

export interface Doubt {
  id: string
  student_id: string
  batch_id: string
  subject: string | null
  chapter: string | null
  question: string
  attachment_url: string | null
  attachment_name: string | null
  status: DoubtStatus
  first_response_at: string | null
  resolved_at: string | null
  resolved_by: string | null
  created_at: string
}

export interface DoubtReply {
  id: string
  doubt_id: string
  /** `null` for AI rows (`is_ai = true`, migration 20260929_doubt_ai). */
  sender_id: string | null
  text: string | null
  attachment_url: string | null
  attachment_name: string | null
  is_ai?: boolean | null
  created_at: string
}

/** One curated row of `doubt_faqs`: question + answer only, never the asker. */
export interface BatchFaq {
  id: string
  batch_id: string
  doubt_id: string | null
  subject: string | null
  chapter: string | null
  question: string
  answer: string
  created_at: string | null
}

export const FAQ_COLS = 'id, batch_id, doubt_id, subject, chapter, question, answer, created_at'

export const SLA_HOURS = 24

export type BadgeTone = 'success' | 'info' | 'warning' | 'destructive' | 'neutral'

export const hoursSince = (iso: string | null | undefined, now: number = Date.now()): number =>
  (now - (iso ? new Date(iso).getTime() || 0 : 0)) / 3600000

export function doubtStatus(d: Pick<Doubt, 'status' | 'first_response_at' | 'created_at'>, now: number = Date.now()): { label: string; tone: BadgeTone } {
  if (d.status === 'resolved') return { label: 'Resolved', tone: 'success' }
  if (d.first_response_at) return { label: 'Answered', tone: 'info' }
  const h = hoursSince(d.created_at, now)
  return h > SLA_HOURS ? { label: `Waiting ${Math.floor(h)}h`, tone: 'destructive' } : { label: 'Awaiting reply', tone: 'warning' }
}

export interface DoubtStats {
  open: number
  breached: number
  resolved: number
  avgHours: number | null
}

export function doubtStats(doubts: Pick<Doubt, 'status' | 'first_response_at' | 'created_at'>[], now: number = Date.now()): DoubtStats {
  const open = doubts.filter((d) => d.status === 'open')
  const responded = doubts.filter((d) => d.first_response_at)
  const avgHours = responded.length
    ? responded.reduce((s, d) => s + (new Date(d.first_response_at!).getTime() - new Date(d.created_at).getTime()) / 3600000, 0) / responded.length
    : null
  return {
    open: open.length,
    breached: open.filter((d) => !d.first_response_at && hoursSince(d.created_at, now) > SLA_HOURS).length,
    resolved: doubts.length - open.length,
    avgHours,
  }
}

/** "—" / "<1h" / "5h" for the "Avg reply" stat. */
export const formatAvgHours = (h: number | null): string => (h === null ? '—' : `${h < 1 ? '<1' : Math.round(h)}h`)

export const faqTopic = (f: Pick<BatchFaq, 'subject' | 'chapter'>): string => [f.subject, f.chapter].filter((s) => s && s.length > 0).join(' · ')

/** Table/column/RPC not deployed yet (migration not applied): the FAQ feature hides itself. */
const MISSING_SCHEMA_CODES = new Set(['42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'])
export function isMissingSchema(e: unknown): boolean {
  const code = e && typeof e === 'object' && 'code' in e ? String((e as { code: unknown }).code) : ''
  return MISSING_SCHEMA_CODES.has(code)
}

const STOP = new Set([
  'the', 'an', 'is', 'are', 'was', 'what', 'how', 'why', 'when', 'where', 'which', 'to', 'of', 'in', 'on', 'and', 'or', 'for', 'do', 'does', 'did', 'can', 'it', 'this', 'that',
  'my', 'me', 'with', 'be', 'we', 'you', 'not', 'dont', 'didnt', 'cant', 'understand', 'understanding', 'please', 'sir', 'mam', 'maam', 'question', 'doubt', 'from', 'get', 'got', 'its',
  'there', 'here', 'about', 'have', 'has', 'into', 'than', 'then', 'so', 'if', 'at', 'by', 'as', 'no', 'all', 'any', 'one', 'solve', 'explain', 'answer',
])

/** Lowercased content words, crude plural strip ("equations" ~ "equation"). */
export function faqTokens(s: string): Set<string> {
  const out = new Set<string>()
  for (const t of s.toLowerCase().split(/[^a-z0-9]+/)) {
    if (t.length > 1 && !STOP.has(t)) out.add(t.length > 3 && t.endsWith('s') && !t.endsWith('ss') ? t.slice(0, -1) : t)
  }
  return out
}

/**
 * Up to [limit] FAQs sharing words with [query], best overlap first (ties keep the input order, i.e. newest).
 * A hit needs 2+ shared words, or half the query's words for one/two-word queries.
 */
export function matchFaqs<T extends Pick<BatchFaq, 'question' | 'subject' | 'chapter'>>(query: string, faqs: T[], limit = 3): T[] {
  const q = faqTokens(query)
  if (q.size === 0) return []
  const scored: { faq: T; hits: number; i: number }[] = []
  faqs.forEach((f, i) => {
    let hits = 0
    for (const t of faqTokens(`${f.question} ${f.subject ?? ''} ${f.chapter ?? ''}`)) if (q.has(t)) hits++
    if (hits >= 2 || (hits > 0 && hits * 2 >= q.size)) scored.push({ faq: f, hits, i })
  })
  scored.sort((a, b) => (a.hits !== b.hits ? b.hits - a.hits : a.i - b.i))
  return scored.slice(0, limit).map((s) => s.faq)
}

/** Flutter `chatRestriction(profile)`: null when the user may post. */
export function chatRestriction(profile: { role?: string | null; is_suspended?: boolean | null; is_payment_locked?: boolean | null } | null | undefined): string | null {
  if (!profile || profile.role === 'admin') return null
  if (profile.is_suspended) return 'Your account is currently suspended'
  if (profile.is_payment_locked) return 'Chat access restricted due to pending payments'
  return null
}

/** Flutter `errorMessage(e, fallback)`. */
export function errorMessage(e: unknown, fallback = 'Something went wrong.'): string {
  if (!e) return fallback
  if (typeof e === 'object' && 'message' in e) {
    const m = (e as { message: unknown }).message
    if (typeof m === 'string' && m.length > 0) return m
  }
  const s = String(e)
  return s.length === 0 ? fallback : s.replace(/^\w+Exception: /, '')
}

/** 'd MMM y, h:mm a' in IST (Flutter `formatDateTime`). */
export const formatDateTime = (iso: string | null | undefined): string =>
  formatDisplayDateIST(iso, { day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true })

/** Just now / 5m ago / 3h ago / Yesterday / 12 Mar (Flutter `formatRelativeTime`). */
export function formatRelativeTime(iso: string | null | undefined, now: number = Date.now()): string {
  const t = iso ? new Date(iso).getTime() : NaN
  const d = Number.isNaN(t) ? new Date(0) : new Date(t)
  const m = Math.floor((now - d.getTime()) / 60000)
  if (m < 1) return 'Just now'
  if (m < 60) return `${m}m ago`
  const h = Math.floor(m / 60)
  if (h < 24) return `${h}h ago`
  const days = Math.floor(h / 24)
  if (days === 1) return 'Yesterday'
  const sameYear = d.getFullYear() === new Date(now).getFullYear()
  return formatDisplayDateIST(d, sameYear ? { day: 'numeric', month: 'short' } : { day: 'numeric', month: 'short', year: 'numeric' })
}

/** Windowed list page size (Flutter `useWindowed` reads the device tier's `listPageSize`; the web uses the mid tier). */
export const LIST_PAGE_SIZE = 40
