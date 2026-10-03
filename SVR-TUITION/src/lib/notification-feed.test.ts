import { describe, expect, it } from 'vitest'
import {
  capDismissed,
  feedStats,
  groupFeed,
  groupOf,
  homeworkReminderItem,
  inTab,
  isUnread,
  mergeFeed,
  messageItem,
  patchRead,
  rowIdOf,
  sourceOf,
  storedItem,
  type NotificationItem,
} from './notification-feed'

function item(id: string, created_at: string, extra: Partial<NotificationItem> = {}): NotificationItem {
  return { id, title: 't', message: 'm', created_at, kind: 'announcement', is_read: false, ...extra }
}

describe('row builders', () => {
  it('builds message items with a sender fallback per role and a per-peer deep link', () => {
    const m = messageItem({ id: '1', sender_id: 's1', text: null, attachment_name: 'a.pdf', is_read: false, created_at: 'x' }, 'student')
    expect(m.id).toBe('msg-1')
    expect(m.title).toBe('Message from Tutor')
    expect(m.message).toBe('Attached file: a.pdf')
    expect(m.link).toBe('/student/chat/s1')
    expect(messageItem({ id: '2', sender_id: 's2', text: 'hi', created_at: 'x' }, 'tutor', 'Asha').title).toBe('Message from Asha')
    expect(messageItem({ id: '3', sender_id: 's2', text: 'hi', created_at: 'x' }, 'tutor').title).toBe('Message from Student')
  })
  it('builds stored items with defaults', () => {
    const n = storedItem({ id: '9', title: '', message: null, read: true, created_at: 'x', sender_name: 'Admin' })
    expect(n).toMatchObject({ id: 'notif-9', title: 'Tuition Update', message: 'You have an update.', is_read: true, sender_name: 'Admin' })
  })
  it('homework reminders say today vs tomorrow', () => {
    expect(homeworkReminderItem({ id: 'h', title: 'Algebra', due_date: '2026-03-14' }, '2026-03-14', 'now').title).toBe('⏰ Homework Due Today')
    expect(homeworkReminderItem({ id: 'h', title: 'Algebra', due_date: '2026-03-15' }, '2026-03-14', 'now').message).toContain('due tomorrow')
  })
  it('derives source and row id from the prefixed id', () => {
    expect(sourceOf({ id: 'msg-abc' })).toBe('message')
    expect(sourceOf({ id: 'notif-abc' })).toBe('stored')
    expect(sourceOf({ id: 'hw-abc' })).toBe('reminder')
    expect(rowIdOf({ id: 'notif-abc-def' })).toBe('abc-def')
  })
})

describe('unread + tabs', () => {
  it('reminders never count as unread', () => {
    expect(isUnread({ kind: 'homework-due', is_read: false })).toBe(false)
    expect(isUnread({ kind: 'message', is_read: false })).toBe(true)
    const stats = feedStats([item('a', 'x', { kind: 'message' }), item('b', 'x', { kind: 'test-due' }), item('c', 'x', { kind: 'general', is_read: true })])
    expect(stats).toEqual({ unread: 1, messages: 1, academic: 1, announcements: 1 })
  })
  it('filters by tab', () => {
    expect(inTab(item('a', 'x', { kind: 'test-due' }), 'academic')).toBe(true)
    expect(inTab(item('a', 'x', { kind: 'test-due' }), 'unread')).toBe(false)
    expect(inTab(item('a', 'x', { kind: 'general' }), 'announcements')).toBe(true)
  })
})

describe('merge / patch', () => {
  it('mergeFeed keeps identity when nothing is incoming and sorts newest first', () => {
    const prev = [item('a', '2026-01-02T00:00:00Z')]
    expect(mergeFeed(prev, [])).toBe(prev)
    const merged = mergeFeed(prev, [item('b', '2026-01-03T00:00:00Z'), item('a', '2026-01-02T00:00:00Z', { is_read: true })])
    expect(merged.map((i) => i.id)).toEqual(['b', 'a'])
    expect(merged[1].is_read).toBe(true)
  })
  it('patchRead returns the same list when nothing changes', () => {
    const list = [item('a', 'x', { is_read: true })]
    expect(patchRead(list, new Set(['a']), true)).toBe(list)
    expect(patchRead(list, new Set(['a']), false)[0].is_read).toBe(false)
  })
})

describe('grouping', () => {
  const startOfToday = new Date(2026, 2, 14).getTime()
  it('buckets by day with reminders pinned to Due soon', () => {
    expect(groupOf(item('r', 'x', { kind: 'homework-due' }), startOfToday)).toBe('dueSoon')
    expect(groupOf(item('a', new Date(2026, 2, 14, 9).toISOString()), startOfToday)).toBe('today')
    expect(groupOf(item('b', new Date(2026, 2, 13, 9).toISOString()), startOfToday)).toBe('yesterday')
    expect(groupOf(item('c', new Date(2026, 2, 10, 9).toISOString()), startOfToday)).toBe('thisWeek')
    expect(groupOf(item('d', new Date(2026, 1, 10, 9).toISOString()), startOfToday)).toBe('earlier')
  })
  it('groupFeed respects tab + search and group order', () => {
    const items = [
      item('old', new Date(2026, 1, 1).toISOString(), { title: 'Fees' }),
      item('r', 'x', { kind: 'test-due', title: 'Test' }),
      item('t', new Date(2026, 2, 14, 8).toISOString(), { title: 'Fees due' }),
    ]
    expect(groupFeed(items, 'all', '', startOfToday).map((g) => g.group)).toEqual(['dueSoon', 'today', 'earlier'])
    expect(groupFeed(items, 'all', 'fees', startOfToday).flatMap((g) => g.items.map((i) => i.id))).toEqual(['t', 'old'])
  })
  it('caps the dismissed list keeping the newest ids', () => {
    expect(capDismissed(['a', 'b', 'c'], 2)).toEqual(['b', 'c'])
  })
})
