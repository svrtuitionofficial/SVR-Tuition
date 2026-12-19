/**
 * Pure helpers for the 1:1 chat thread (student ↔ tutor).
 * Ported from the Flutter app (`components/chat/chat_message.dart`, `use_chat_thread.dart`,
 * `auth/roles.dart#chatRestriction`). No React / Supabase here so it stays unit-testable.
 */

export const CHAT_PAGE_SIZE = 50

/** A `messages` row as the conversation UI sees it, plus the two optimistic flags the sender keeps locally. */
export interface ChatMessage {
  id: string
  sender_id: string
  receiver_id: string
  text: string | null
  attachment_url: string | null
  attachment_name: string | null
  is_read: boolean
  /** Stamped by the receiver's device once it has fetched the message (double grey tick). */
  edited_at?: string | null
  delivered_at?: string | null
  /** Soft "delete for everyone": content is cleared and both sides show a placeholder. */
  deleted_at?: string | null
  /** Quoted reply target (20260928_chat_reply_to.sql). */
  reply_to_id?: string | null
  created_at: string
  is_pending?: boolean
  is_failed?: boolean
}

export interface ChatRestrictionProfile {
  role?: string | null
  is_suspended?: boolean | null
  is_payment_locked?: boolean | null
}

/**
 * Mirrors the chat-discipline rules + `enforce_chat_discipline` DB trigger: suspension and payment lock
 * restrict sending chat messages (not sign-in). Admins are exempt. Returns the reason or null.
 */
export function chatRestriction(profile: ChatRestrictionProfile | null | undefined): string | null {
  if (!profile || profile.role === 'admin') return null
  if (profile.is_suspended) return 'Your account is currently suspended'
  if (profile.is_payment_locked) return 'Chat access restricted due to pending payments'
  return null
}

export function toChatMessage(row: Record<string, unknown>): ChatMessage {
  return {
    id: String(row.id ?? ''),
    sender_id: String(row.sender_id ?? ''),
    receiver_id: String(row.receiver_id ?? ''),
    text: (row.text as string | null) ?? null,
    attachment_url: (row.attachment_url as string | null) ?? null,
    attachment_name: (row.attachment_name as string | null) ?? null,
    is_read: Boolean(row.is_read),
    edited_at: (row.edited_at as string | null) ?? null,
    delivered_at: (row.delivered_at as string | null) ?? null,
    deleted_at: (row.deleted_at as string | null) ?? null,
    reply_to_id: (row.reply_to_id as string | null) ?? null,
    created_at: String(row.created_at ?? new Date().toISOString()),
    is_pending: Boolean(row.is_pending),
    is_failed: Boolean(row.is_failed),
  }
}

/** Merge a realtime UPDATE row (ticks, edits, delete-for-everyone) into a local message. */
export function applyMessageUpdate(x: ChatMessage, m: Record<string, unknown>): ChatMessage {
  const next: ChatMessage = {
    ...x,
    text: 'text' in m ? ((m.text as string | null) ?? null) : x.text,
    edited_at: 'edited_at' in m ? ((m.edited_at as string | null) ?? null) : (x.edited_at ?? null),
    is_read: typeof m.is_read === 'boolean' ? m.is_read : x.is_read,
    delivered_at: (m.delivered_at as string | null | undefined) ?? x.delivered_at ?? null,
  }
  const deletedAt = m.deleted_at as string | null | undefined
  if (!deletedAt) return next
  return { ...next, deleted_at: deletedAt, text: null, attachment_url: null, attachment_name: null }
}

export function isMessageDeleted(m: Pick<ChatMessage, 'deleted_at'>): boolean {
  return Boolean(m.deleted_at)
}

export function isMessageDelivered(m: Pick<ChatMessage, 'delivered_at' | 'is_read'>): boolean {
  return Boolean(m.delivered_at) || m.is_read
}

const IMAGE_RE = /\.(png|jpe?g|webp|gif|svg)$/i
const AUDIO_RE = /\.(webm|m4a|ogg|mp3|wav)$/i

export function isImageAttachment(name: string | null | undefined, url: string | null | undefined): boolean {
  const target = ((name && name.length > 0 ? name : url) || '').split('?')[0].toLowerCase()
  if (!target) return false
  return IMAGE_RE.test(target)
}

export function isAudioAttachment(name: string | null | undefined, url: string | null | undefined): boolean {
  const target = ((name && name.length > 0 ? name : url) || '').split('?')[0].toLowerCase()
  if (!target) return false
  return AUDIO_RE.test(target)
}

/**
 * Pure regex extractor for Google Drive file IDs (client-safe; no Node/googleapis imports).
 */
export function extractDriveIdFromUrl(url: string): string | null {
  const trimmed = url.trim()
  const mediaMatch = trimmed.match(/\/api\/drive\/media\/([a-zA-Z0-9_-]{10,})/)
  if (mediaMatch) return mediaMatch[1]
  const pathMatch = trimmed.match(/\/file\/d\/([a-zA-Z0-9_-]{10,})/)
  if (pathMatch) return pathMatch[1]
  if (trimmed.includes('drive.google.com')) {
    const idMatch = trimmed.match(/[?&]id=([a-zA-Z0-9_-]{10,})/)
    if (idMatch) return idMatch[1]
  }
  return null
}

const PRIVATE_SUPABASE_BUCKETS = new Set([
  'chat-attachments',
  'homework',
  'payment-proofs',
  'test-papers',
  'test-submissions',
])

const SUPABASE_OBJECT_RE = /\/storage\/v1\/object\/(?:public|authenticated)\/([^/?#]+)\/([^?#]+)/

/**
 * Rewrite stored Google Drive viewer URLs (`.../file/d/<id>/view`, `/preview`, `uc?id=...`,
 * `thumbnail?id=...`) to `/api/drive/media/<id>`, and rewrite private Supabase Storage URLs
 * (`public`/`authenticated` on non-avatar buckets) to `/api/storage/media?bucket=...&path=...`
 * so `<img>`, `<audio>`, and download links receive real bytes instead of HTML pages or 400s.
 * Legacy `/api/files/view?token=...`, public `avatars`, `blob:`, and `data:` URLs are left intact.
 */
export function resolveChatMediaUrl(
  url: string | null | undefined,
  options?: { download?: boolean; name?: string | null }
): string {
  if (!url) return ''
  const trimmed = url.trim()
  if (!trimmed) return ''
  if (trimmed.startsWith('blob:') || trimmed.startsWith('data:')) return trimmed

  const driveId = extractDriveIdFromUrl(trimmed)
  if (driveId) {
    const base = `/api/drive/media/${driveId}`
    if (!options?.download) return base
    const qs = new URLSearchParams({ download: '1' })
    if (options.name?.trim()) qs.set('name', options.name.trim())
    return `${base}?${qs.toString()}`
  }

  if (trimmed.startsWith('/api/storage/media?')) {
    if (!options?.download) return trimmed
    try {
      const parsed = new URL(trimmed, 'http://localhost')
      parsed.searchParams.set('download', '1')
      if (options.name?.trim()) parsed.searchParams.set('name', options.name.trim())
      return `${parsed.pathname}?${parsed.searchParams.toString()}`
    } catch {
      return trimmed
    }
  }

  const storageMatch = trimmed.match(SUPABASE_OBJECT_RE)
  if (storageMatch && PRIVATE_SUPABASE_BUCKETS.has(storageMatch[1])) {
    const bucket = storageMatch[1]
    let path = storageMatch[2]
    try {
      path = decodeURIComponent(path)
    } catch {
      // keep raw path segment
    }
    const qs = new URLSearchParams({ bucket, path })
    if (options?.download) {
      qs.set('download', '1')
      if (options.name?.trim()) qs.set('name', options.name.trim())
    }
    return `/api/storage/media?${qs.toString()}`
  }

  return trimmed
}

function sameDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate()
}

/** Today / Yesterday / "Mar 12". */
export function chatDayLabel(iso: string, now: Date = new Date()): string {
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return 'Today'
  if (sameDay(d, now)) return 'Today'
  const y = new Date(now)
  y.setDate(now.getDate() - 1)
  if (sameDay(d, y)) return 'Yesterday'
  return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric' })
}

/** `d.toDateString()` equivalent key for grouping rows by day. */
export function chatDayKey(iso: string): string {
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return 'invalid'
  return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`
}

/** "09:05 am" (en-IN, 12-hour). */
export function chatTime(iso: string): string {
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return ''
  return d.toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true }).toLowerCase()
}

export type ThreadRow =
  | { kind: 'day'; id: string; label: string }
  | { kind: 'msg'; id: string; msg: ChatMessage }

/** Oldest → newest rows with a day chip wherever the calendar day changes. */
export function buildThreadRows(messages: ChatMessage[], now: Date = new Date()): ThreadRow[] {
  const out: ThreadRow[] = []
  let lastDay = ''
  for (const m of messages) {
    const day = chatDayKey(m.created_at)
    if (day !== lastDay) {
      out.push({ kind: 'day', id: `day-${day}`, label: chatDayLabel(m.created_at, now) })
      lastDay = day
    }
    out.push({ kind: 'msg', id: m.id, msg: m })
  }
  return out
}

function ms(m: ChatMessage): number {
  const t = new Date(m.created_at).getTime()
  return Number.isNaN(t) ? 0 : t
}

/**
 * Merge a freshly fetched newest page (oldest → newest) into the current thread: older history the user
 * already paged to stays put when the page is full, unsent bubbles are kept, settled rows are replaced.
 */
export function mergeNewestPage(prev: ChatMessage[], fresh: ChatMessage[], pageSize = CHAT_PAGE_SIZE): ChatMessage[] {
  const ids = new Set(fresh.map((m) => m.id))
  const cutoff = fresh.length === 0 ? 0 : ms(fresh[0])
  const keptOlder =
    fresh.length === pageSize ? prev.filter((m) => !m.is_pending && !m.is_failed && !ids.has(m.id) && ms(m) < cutoff) : []
  const unsent = prev.filter((m) => (m.is_pending || m.is_failed) && !ids.has(m.id))
  return [...keptOlder, ...fresh, ...unsent]
}

/** Prepend an older page (oldest → newest), skipping rows already in the thread. */
export function mergeOlderPage(prev: ChatMessage[], older: ChatMessage[]): ChatMessage[] {
  const known = new Set(prev.map((m) => m.id))
  const fresh = older.filter((m) => !known.has(m.id))
  return fresh.length === 0 ? prev : [...fresh, ...prev]
}

/** Oldest settled message in the thread (cursor for paging older history). */
export function oldestSettled(messages: ChatMessage[]): ChatMessage | null {
  for (const m of messages) if (!m.is_pending && !m.is_failed) return m
  return null
}

/** Rows that will be cached: settled only, newest page at most. */
export function cacheableMessages(messages: ChatMessage[], pageSize = CHAT_PAGE_SIZE): ChatMessage[] {
  const settled = messages.filter((m) => !m.is_pending && !m.is_failed)
  return settled.length > pageSize ? settled.slice(settled.length - pageSize) : settled
}

/** Snippet used in the offline-queue label ("Chat Message: To X · “…”"). */
export function chatQueueSnippet(text: string | null | undefined, attachmentName: string | null | undefined): string {
  if (text) return `“${text.length > 40 ? `${text.slice(0, 40)}…` : text}”`
  if (attachmentName) return `attachment ${attachmentName}`
  return 'message'
}

/** Last-message preview text for a conversation list row. */
export function lastMessagePreview(m: {
  text?: string | null
  attachment_name?: string | null
  attachment_url?: string | null
  deleted_at?: string | null
}): string {
  if (m.text) return m.text
  if (m.attachment_name) return `📎 ${m.attachment_name}`
  if (m.deleted_at || (!m.text && !m.attachment_url)) return '🚫 Message deleted'
  return 'Attachment'
}

/** "hh:mm am" today, "Yesterday", else "12 Mar". */
export function listTime(iso: string, now: Date = new Date()): string {
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return ''
  if (sameDay(d, now)) return chatTime(iso)
  const y = new Date(now)
  y.setDate(now.getDate() - 1)
  if (sameDay(d, y)) return 'Yesterday'
  return d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })
}
