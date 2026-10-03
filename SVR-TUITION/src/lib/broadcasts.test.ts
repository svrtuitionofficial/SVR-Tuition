import { describe, expect, it } from 'vitest'
import { broadcastBody, broadcastReadCount, broadcastTitle, groupBroadcasts } from './broadcasts'

const row = (to: string, text: string, at: string, read = false) => ({ receiver_id: to, text, created_at: at, is_read: read })

describe('groupBroadcasts (mirrors test/broadcast_grouping_test.dart)', () => {
  it('groups identical text within 2 minutes, drops 1:1 messages, newest first', () => {
    const out = groupBroadcasts([
      row('a', 'Test tomorrow\n\nRevise ch 3', '2026-10-01T10:00:00Z', true),
      row('b', 'Test tomorrow\n\nRevise ch 3', '2026-10-01T10:00:00.5Z'),
      row('c', 'Test tomorrow\n\nRevise ch 3', '2026-10-01T10:01:30Z'),
      row('a', 'ok', '2026-10-01T11:00:00Z'), // single recipient: chat reply
      row('a', 'Holiday\n\nNo class', '2026-10-02T09:00:00Z'),
      row('b', 'Holiday\n\nNo class', '2026-10-02T09:00:00Z', true),
    ])
    expect(out).toHaveLength(2)
    expect(broadcastTitle(out[0])).toBe('Holiday')
    expect(broadcastBody(out[0])).toBe('No class')
    expect(out[1].recipients).toHaveLength(3)
    expect(broadcastReadCount(out[1])).toBe(1)
  })

  it('same text resent later is a separate broadcast; duplicate student counts once', () => {
    const out = groupBroadcasts([
      row('a', 'Fee reminder\n\nPay', '2026-10-01T10:00:00Z'),
      row('b', 'Fee reminder\n\nPay', '2026-10-01T10:00:00Z'),
      row('b', 'Fee reminder\n\nPay', '2026-10-01T10:00:10Z', true), // b in two batches
      row('a', 'Fee reminder\n\nPay', '2026-10-01T12:00:00Z'),
      row('b', 'Fee reminder\n\nPay', '2026-10-01T12:00:00Z'),
    ])
    expect(out).toHaveLength(2)
    expect(out[0].sentAt).toBe('2026-10-01T12:00:00Z')
    expect(out[1].recipients).toHaveLength(2)
    expect(broadcastReadCount(out[1])).toBe(1) // newest copy for b wins
  })

  it('skips rows with no text, no recipient or an unparsable date', () => {
    const out = groupBroadcasts([
      row('a', '', '2026-10-01T10:00:00Z'),
      row('', 'x', '2026-10-01T10:00:00Z'),
      row('b', 'x', 'not-a-date'),
      row('a', 'x', '2026-10-01T10:00:00Z'),
      row('c', 'x', '2026-10-01T10:00:01Z'),
    ])
    expect(out).toHaveLength(1)
    expect(out[0].recipients.map((r) => r.id)).toEqual(['c', 'a'])
  })
})
