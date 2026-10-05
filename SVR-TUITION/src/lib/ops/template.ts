/**
 * Pure helpers shared by the messaging hub, admissions and live classes (no DB, unit tested).
 * The Flutter app mirrors renderTemplate / placeholder fallbacks in lib/screens/ops/ops_logic.dart: keep them identical.
 */

export const PLACEHOLDERS = ['student', 'parent', 'batch', 'date', 'amount', 'month', 'tutor'] as const
export type Placeholder = (typeof PLACEHOLDERS)[number]
export type TemplateVars = Partial<Record<Placeholder, string | null | undefined>>

export const CHANNELS = ['inapp', 'push', 'email', 'whatsapp_queue'] as const
export type Channel = (typeof CHANNELS)[number]

export const SEND_TO = ['students', 'parents', 'both'] as const
export type SendTo = (typeof SEND_TO)[number]

export const REPEATS = ['none', 'daily', 'weekly'] as const
export type Repeat = (typeof REPEATS)[number]

export const TEMPLATE_CATEGORIES = ['attendance', 'fees', 'academic', 'events', 'greetings', 'general'] as const

/** What a placeholder becomes when the recipient has no value for it (never leave "{amount}" in a message). */
export const PLACEHOLDER_FALLBACK: Record<Placeholder, string> = {
  student: 'your child',
  parent: 'Parent',
  batch: 'class',
  date: 'today',
  amount: 'the fee',
  month: 'this month',
  tutor: 'SVR Tuition',
}

/** Replaces {student} … {tutor}; unknown {words} are left as typed. */
export function renderTemplate(text: string, vars: TemplateVars): string {
  return text.replace(/\{(\w+)\}/g, (whole, key: string) => {
    const k = key.toLowerCase() as Placeholder
    if (!(PLACEHOLDERS as readonly string[]).includes(k)) return whole
    const v = vars[k]
    return typeof v === 'string' && v.trim() ? v.trim() : PLACEHOLDER_FALLBACK[k]
  })
}

/** Placeholders a text actually uses (to skip lookups nobody needs). */
export function usedPlaceholders(...texts: string[]): Set<Placeholder> {
  const out = new Set<Placeholder>()
  for (const t of texts) {
    for (const m of t.matchAll(/\{(\w+)\}/g)) {
      const k = m[1].toLowerCase()
      if ((PLACEHOLDERS as readonly string[]).includes(k)) out.add(k as Placeholder)
    }
  }
  return out
}

/** Push/in-app category: decides notification type (and with it the user's mute setting). */
export function notificationTypeFor(category: string | null | undefined): 'payment' | 'class' | 'announcement' {
  if (category === 'fees') return 'payment'
  if (category === 'attendance' || category === 'academic') return 'class'
  return 'announcement'
}

/** Next send time of a repeating message strictly after [now] (keeps the time of day). null = no repeat. */
export function nextRunAt(sendAt: Date, repeat: Repeat, now: Date = new Date()): Date | null {
  if (repeat === 'none') return null
  const step = (repeat === 'daily' ? 1 : 7) * 86_400_000
  let t = sendAt.getTime() + step
  if (t <= now.getTime()) t += Math.ceil((now.getTime() - t + 1) / step) * step
  return new Date(t)
}

/** 10-digit Indian mobile (optionally +91 / 91 / 0 prefixed, spaces or dashes) → "9876543210"; else null. */
export function normalizeIndianMobile(raw: unknown): string | null {
  if (typeof raw !== 'string') return null
  let d = raw.replace(/[\s\-().]/g, '')
  if (d.startsWith('+91')) d = d.slice(3)
  else if (d.length === 12 && d.startsWith('91')) d = d.slice(2)
  else if (d.length === 11 && d.startsWith('0')) d = d.slice(1)
  return /^[6-9]\d{9}$/.test(d) ? d : null
}

/** Meeting links must be absolute https URLs with a host (Meet, Zoom, Jitsi, …). Returns the trimmed URL or null. */
export function cleanMeetingUrl(raw: unknown): string | null {
  if (typeof raw !== 'string') return null
  const s = raw.trim()
  if (s.length > 500 || /\s/.test(s)) return null
  try {
    const u = new URL(s)
    return u.protocol === 'https:' && u.hostname.includes('.') ? u.toString() : null
  } catch {
    return null
  }
}

const IST_MS = 330 * 60_000

/** IST calendar parts of [d]. */
export function istParts(d: Date): { year: number; month: number; day: number; hour: number; minute: number; date: string } {
  const t = new Date(d.getTime() + IST_MS)
  const year = t.getUTCFullYear()
  const month = t.getUTCMonth() + 1
  const day = t.getUTCDate()
  return { year, month, day, hour: t.getUTCHours(), minute: t.getUTCMinutes(), date: `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}` }
}

/** UTC instant of 00:00 IST on [date] (YYYY-MM-DD). */
export function istMidnight(date: string): Date {
  return new Date(Date.parse(`${date}T00:00:00Z`) - IST_MS)
}

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

/** "6 Oct 2026" for a YYYY-MM-DD date. */
export function displayDate(date: string): string {
  const [y, m, d] = date.split('-').map(Number)
  if (!y || !m || !d) return date
  return `${d} ${MONTHS[m - 1].slice(0, 3)} ${y}`
}

/** "October 2026". */
export function monthLabel(year: number, month: number): string {
  return `${MONTHS[month - 1]} ${year}`
}

/** "₹1,500" from paise (Indian grouping). */
export function rupees(paise: number): string {
  return `₹${Math.round(paise / 100).toLocaleString('en-IN')}`
}

/** "5:30 pm" in IST. */
export function istTime(d: Date): string {
  const { hour, minute } = istParts(d)
  return `${hour % 12 || 12}:${String(minute).padStart(2, '0')} ${hour < 12 ? 'am' : 'pm'}`
}
