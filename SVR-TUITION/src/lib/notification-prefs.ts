/**
 * Per-user push preferences (profiles.notification_prefs, jsonb, times in IST):
 *   { "mute": { "chat": bool, "academic": bool, "fees": bool, "announcements": bool },
 *     "quiet": { "enabled": bool, "start": "21:00", "end": "07:00" } }
 * Only the push is suppressed; in-app notification rows are always written.
 * Mirrored in the Flutter app at lib/lib/notification_prefs.dart: keep the regexes identical.
 */

export type NotificationCategory = 'chat' | 'academic' | 'fees' | 'announcements'
export type PushCategory = NotificationCategory | 'critical'

const CHAT = /\b(chat|message)/
const FEES = /\bfees?\b|\b(payment|dues|invoice|receipt)/
const ACADEMIC = /\b(homework|tests?\b|quiz|class|attendance|result|mark|exam|summary|report|assignment|doubt|material|grade)/

function match(value: string): NotificationCategory | null {
  if (CHAT.test(value)) return 'chat'
  if (FEES.test(value)) return 'fees'
  if (ACADEMIC.test(value)) return 'academic'
  return null
}

/** Type (or push tag) decides first, then the deep link; anything unrecognised is an announcement. */
export function categoryFor(type?: string | null, link?: string | null, priority?: string | null): PushCategory {
  const t = (type || '').toLowerCase()
  if (/\bsecurity/.test(t) || (priority || '').toLowerCase() === 'critical') return 'critical'
  return match(t) ?? match((link || '').toLowerCase()) ?? 'announcements'
}

const minutesOf = (hhmm: unknown): number | null => {
  const m = typeof hhmm === 'string' ? /^(\d{1,2}):(\d{2})$/.exec(hhmm.trim()) : null
  if (!m) return null
  const h = Number(m[1])
  const min = Number(m[2])
  return h < 24 && min < 60 ? h * 60 + min : null
}

type Prefs = { mute?: Record<string, unknown>; quiet?: { enabled?: unknown; start?: unknown; end?: unknown } }

/** Quiet window in IST; `start > end` spans midnight (21:00 → 07:00). Equal times = no window. */
export function isQuietHours(prefs: unknown, now: Date = new Date()): boolean {
  const quiet = (prefs as Prefs | null)?.quiet
  if (!quiet || quiet.enabled !== true) return false
  const start = minutesOf(quiet.start)
  const end = minutesOf(quiet.end)
  if (start === null || end === null || start === end) return false
  const ist = (now.getUTCHours() * 60 + now.getUTCMinutes() + 330) % 1440
  return start < end ? ist >= start && ist < end : ist >= start || ist < end
}

/** `prefs` is untrusted jsonb (or null when the column is missing): anything malformed means "send". */
export function shouldPush(prefs: unknown, category: PushCategory, now: Date = new Date()): boolean {
  if (category === 'critical') return true
  const p = prefs && typeof prefs === 'object' ? (prefs as Prefs) : null
  if (!p) return true
  if (p.mute && typeof p.mute === 'object' && p.mute[category] === true) return false
  return !isQuietHours(p, now)
}

/** Email follows the same per-category mute as push (quiet hours do not apply: mail waits in the inbox). */
export function shouldEmail(prefs: unknown, category: PushCategory): boolean {
  if (category === 'critical') return true
  const p = prefs && typeof prefs === 'object' ? (prefs as Prefs) : null
  return !(p?.mute && typeof p.mute === 'object' && p.mute[category] === true)
}
