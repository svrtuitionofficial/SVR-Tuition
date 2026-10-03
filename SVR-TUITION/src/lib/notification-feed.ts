/**
 * Notification inbox model shared by the notifications page and the header drawer.
 * Port of the Flutter `screens/shared/notifications/notification_feed.dart` (all roles): newest chat
 * messages + stored `notifications` rows + (students) homework/test reminders derived from the schedule.
 */

export type NotificationKind = 'message' | 'homework-due' | 'test-due' | 'result' | 'announcement' | 'general'

/** Which table owns a row's read state: `messages.is_read`, `notifications.read`, or none (schedule reminders). */
export type NotificationSource = 'message' | 'stored' | 'reminder'

export const MESSAGE_PAGE = 20
export const STORED_PAGE = 30
export const DISMISSED_CAP = 400

export interface NotificationItem {
  id: string
  title: string
  message: string
  created_at: string
  link?: string | null
  kind: NotificationKind
  is_read: boolean
  sender_name?: string | null
}

export type AppRole = 'admin' | 'tutor' | 'student' | 'parent'

export function sourceOf(item: Pick<NotificationItem, 'id'>): NotificationSource {
  if (item.id.startsWith('msg-')) return 'message'
  if (item.id.startsWith('notif-')) return 'stored'
  return 'reminder'
}

/** Primary key of the backing row (`msg-<uuid>` → `<uuid>`). */
export function rowIdOf(item: Pick<NotificationItem, 'id'>): string {
  return item.id.slice(item.id.indexOf('-') + 1)
}

/**
 * Homework-due / upcoming-test items are derived from the schedule on every load and have no stored
 * read state, so counting them as unread meant "Mark all read" never reached "All caught up".
 */
export function isReminder(item: Pick<NotificationItem, 'kind'>): boolean {
  return item.kind === 'homework-due' || item.kind === 'test-due'
}

export function isUnread(item: Pick<NotificationItem, 'kind' | 'is_read'>): boolean {
  return !item.is_read && !isReminder(item)
}

export function fallbackSender(role: AppRole): string {
  return role === 'tutor' || role === 'admin' ? 'Student' : 'Tutor'
}

/** `messages` row → feed item. Also used for realtime INSERT payloads. */
export function messageItem(m: Record<string, any>, role: AppRole, senderName?: string | null): NotificationItem {
  const name = senderName && senderName.length > 0 ? senderName : fallbackSender(role)
  const text = m.text as string | null
  const attachment = m.attachment_name as string | null
  return {
    id: `msg-${m.id}`,
    title: `Message from ${name}`,
    message: text && text.length > 0 ? text : attachment ? `Attached file: ${attachment}` : 'New message received',
    created_at: String(m.created_at),
    link: m.sender_id ? `/${role}/chat/${m.sender_id}` : `/${role}/chat`,
    kind: 'message',
    is_read: m.is_read === true,
    sender_name: name,
  }
}

/** `notifications` row → feed item. Also used for realtime INSERT payloads. */
export function storedItem(n: Record<string, any>): NotificationItem {
  const title = n.title as string | null
  const message = n.message as string | null
  return {
    id: `notif-${n.id}`,
    title: title && title.length > 0 ? title : 'Tuition Update',
    message: message && message.length > 0 ? message : 'You have an update.',
    created_at: String(n.created_at),
    link: (n.link as string | null) ?? null,
    kind: 'announcement',
    is_read: n.read === true,
    sender_name: (n.sender_name as string | null) ?? null,
  }
}

export function homeworkReminderItem(h: { id: string; title: string | null; due_date: string }, today: string, now: string): NotificationItem {
  const dueToday = String(h.due_date).slice(0, 10) === today
  return {
    id: `hw-${h.id}`,
    title: dueToday ? '⏰ Homework Due Today' : '📅 Homework Due Tomorrow',
    message: `"${h.title}" is due ${dueToday ? 'today' : 'tomorrow'}. Click to upload submission.`,
    created_at: now,
    link: '/student/homework',
    kind: 'homework-due',
    is_read: false,
  }
}

export function testReminderItem(t: { id: string; title: string | null; test_date: string }, now: string): NotificationItem {
  return {
    id: `test-${t.id}`,
    title: '📝 Upcoming Test Paper',
    message: `"${t.title}" is scheduled on ${t.test_date}. Prepare well!`,
    created_at: now,
    link: '/student/test-papers',
    kind: 'test-due',
    is_read: false,
  }
}

function at(item: NotificationItem): number {
  const t = new Date(item.created_at).getTime()
  return Number.isNaN(t) ? 0 : t
}

export function sortFeed(items: Iterable<NotificationItem>): NotificationItem[] {
  return Array.from(items).sort((a, b) => at(b) - at(a))
}

/** Merge by id (incoming wins) and re-sort; returns `prev` itself when nothing changed so callers can skip a render. */
export function mergeFeed(prev: NotificationItem[], incoming: NotificationItem[]): NotificationItem[] {
  if (incoming.length === 0) return prev
  const byId = new Map(prev.map((i) => [i.id, i]))
  for (const i of incoming) byId.set(i.id, i)
  return sortFeed(byId.values())
}

/** Apply one flag change to a feed; returns `list` itself when nothing changed. */
export function patchRead(list: NotificationItem[], ids: Set<string>, read: boolean): NotificationItem[] {
  let changed = false
  const next = list.map((i) => {
    if (ids.has(i.id) && i.is_read !== read) {
      changed = true
      return { ...i, is_read: read }
    }
    return i
  })
  return changed ? next : list
}

export type NotificationTab = 'all' | 'unread' | 'messages' | 'academic' | 'announcements'

const ACADEMIC: NotificationKind[] = ['homework-due', 'test-due', 'result']
const ANNOUNCEMENTS: NotificationKind[] = ['announcement', 'general']

export function inTab(item: NotificationItem, tab: NotificationTab): boolean {
  switch (tab) {
    case 'all':
      return true
    case 'unread':
      return isUnread(item)
    case 'messages':
      return item.kind === 'message'
    case 'academic':
      return ACADEMIC.includes(item.kind)
    case 'announcements':
      return ANNOUNCEMENTS.includes(item.kind)
  }
}

export function feedStats(items: NotificationItem[]): { unread: number; messages: number; academic: number; announcements: number } {
  let unread = 0
  let messages = 0
  let academic = 0
  let announcements = 0
  for (const i of items) {
    if (isUnread(i)) unread++
    if (i.kind === 'message') messages++
    else if (ACADEMIC.includes(i.kind)) academic++
    else if (ANNOUNCEMENTS.includes(i.kind)) announcements++
  }
  return { unread, messages, academic, announcements }
}

export type NotificationGroup = 'dueSoon' | 'today' | 'yesterday' | 'thisWeek' | 'earlier'

export const GROUP_ORDER: NotificationGroup[] = ['dueSoon', 'today', 'yesterday', 'thisWeek', 'earlier']

export const GROUP_LABEL: Record<NotificationGroup, string> = {
  dueSoon: 'Due soon',
  today: 'Today',
  yesterday: 'Yesterday',
  thisWeek: 'Earlier this week',
  earlier: 'Earlier',
}

const DAY_MS = 86400000
const WEEK_MS = 6 * DAY_MS

/** Schedule reminders pin to the top; everything else buckets by the device's calendar day. */
export function groupOf(item: NotificationItem, startOfTodayMs: number): NotificationGroup {
  if (isReminder(item)) return 'dueSoon'
  const diff = startOfTodayMs - at(item)
  if (diff <= 0) return 'today'
  if (diff <= DAY_MS) return 'yesterday'
  if (diff <= WEEK_MS) return 'thisWeek'
  return 'earlier'
}

export function groupFeed(
  items: NotificationItem[],
  tab: NotificationTab,
  search: string,
  startOfTodayMs: number
): Array<{ group: NotificationGroup; items: NotificationItem[] }> {
  const q = search.trim().toLowerCase()
  const out = new Map<NotificationGroup, NotificationItem[]>()
  for (const i of items) {
    if (!inTab(i, tab)) continue
    if (q && !i.title.toLowerCase().includes(q) && !i.message.toLowerCase().includes(q) && !(i.sender_name || '').toLowerCase().includes(q)) continue
    const g = groupOf(i, startOfTodayMs)
    const list = out.get(g)
    if (list) list.push(i)
    else out.set(g, [i])
  }
  return GROUP_ORDER.filter((g) => out.has(g)).map((g) => ({ group: g, items: out.get(g)! }))
}

/** Call-to-action label per kind (Flutter `kindVisual`). */
export function kindCta(kind: NotificationKind): string {
  switch (kind) {
    case 'message':
      return 'Reply'
    case 'homework-due':
      return 'Submit'
    case 'test-due':
      return 'View'
    case 'result':
      return 'Results'
    default:
      return 'Open'
  }
}

/** Swiped-away rows live only on this device (`notifications` has no DELETE policy). Capped. */
export function dismissedKey(uid: string): string {
  return `svr:notif-dismissed:${uid}`
}

export function readDismissed(uid: string): Set<string> {
  try {
    const raw = typeof localStorage !== 'undefined' ? localStorage.getItem(dismissedKey(uid)) : null
    const parsed = raw ? JSON.parse(raw) : []
    return new Set(Array.isArray(parsed) ? parsed.filter((x) => typeof x === 'string') : [])
  } catch {
    return new Set()
  }
}

export function writeDismissed(uid: string, ids: Set<string>): void {
  try {
    if (typeof localStorage === 'undefined') return
    const list = Array.from(ids)
    localStorage.setItem(dismissedKey(uid), JSON.stringify(list.slice(Math.max(0, list.length - DISMISSED_CAP))))
  } catch {
    /* storage unavailable */
  }
}

/** Keep the newest `cap` ids (the Flutter cap keeps the tail of the insertion-ordered set). */
export function capDismissed(ids: string[], cap = DISMISSED_CAP): string[] {
  return ids.slice(Math.max(0, ids.length - cap))
}

export function formatRelativeTime(dateStr: string | null | undefined, now: Date = new Date()): string {
  if (!dateStr) return 'Just now'
  const date = new Date(dateStr)
  if (Number.isNaN(date.getTime())) return 'Just now'
  const diffSec = Math.floor((now.getTime() - date.getTime()) / 1000)
  if (diffSec < 60) return 'Just now'
  if (diffSec < 3600) return `${Math.floor(diffSec / 60)}m ago`
  if (diffSec < 86400) return `${Math.floor(diffSec / 3600)}h ago`
  if (diffSec < 172800) return 'Yesterday'
  return date.toLocaleDateString('en-US', {
    month: 'short',
    day: 'numeric',
    year: date.getFullYear() !== now.getFullYear() ? 'numeric' : undefined,
  })
}
