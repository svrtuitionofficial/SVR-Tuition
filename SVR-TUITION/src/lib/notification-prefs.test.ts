import { describe, expect, it } from 'vitest'
import { categoryFor, isQuietHours, shouldPush } from '@/lib/notification-prefs'

// 22:30 IST = 17:00 UTC, 12:00 IST = 06:30 UTC, 06:59 IST = 01:29 UTC
const at = (utc: string) => new Date(`2026-09-27T${utc}:00Z`)
const quiet = { quiet: { enabled: true, start: '21:00', end: '07:00' } }

describe('categoryFor', () => {
  it('maps the tags and types every sender uses today', () => {
    expect(categoryFor('chat-9b2c', '/student/chat')).toBe('chat')
    expect(categoryFor('message', '/student/chat')).toBe('chat')
    expect(categoryFor('batch-message', '/student/chat')).toBe('chat')
    expect(categoryFor('homework-submission', '/tutor/homework')).toBe('academic')
    expect(categoryFor('test', '/student/exams')).toBe('academic')
    expect(categoryFor('summary', '/parent')).toBe('academic')
    expect(categoryFor('payment', '/student/payments')).toBe('fees')
    expect(categoryFor('payment-3f2a', '/parent/payments')).toBe('fees')
    expect(categoryFor('announcement', '/student/notifications')).toBe('announcements')
    expect(categoryFor(undefined, undefined)).toBe('announcements')
  })

  it('falls back to the link when the type says nothing', () => {
    expect(categoryFor('daily-reminder-2026-09-27', '/student/homework')).toBe('academic')
    expect(categoryFor('announcement-1', '/parent/payments')).toBe('fees')
  })

  it('does not match substrings inside other words', () => {
    expect(categoryFor('feedback', '/student/latest')).toBe('announcements')
  })

  it('flags security and critical-priority pushes', () => {
    expect(categoryFor('security', '/student')).toBe('critical')
    expect(categoryFor('chat', '/student/chat', 'critical')).toBe('critical')
  })
})

describe('shouldPush', () => {
  it('sends when prefs are missing or malformed', () => {
    expect(shouldPush(null, 'chat', at('17:00'))).toBe(true)
    expect(shouldPush({}, 'chat', at('17:00'))).toBe(true)
    expect(shouldPush('nope', 'fees', at('17:00'))).toBe(true)
    expect(shouldPush({ quiet: { enabled: true, start: 'late', end: '07:00' } }, 'fees', at('17:00'))).toBe(true)
  })

  it('suppresses muted categories only', () => {
    const prefs = { mute: { chat: true, fees: false } }
    expect(shouldPush(prefs, 'chat', at('06:30'))).toBe(false)
    expect(shouldPush(prefs, 'fees', at('06:30'))).toBe(true)
    expect(shouldPush(prefs, 'academic', at('06:30'))).toBe(true)
  })

  it('handles quiet hours spanning midnight in IST', () => {
    expect(isQuietHours(quiet, at('17:00'))).toBe(true) // 22:30 IST
    expect(isQuietHours(quiet, at('01:29'))).toBe(true) // 06:59 IST
    expect(isQuietHours(quiet, at('01:30'))).toBe(false) // 07:00 IST
    expect(isQuietHours(quiet, at('06:30'))).toBe(false) // 12:00 IST
    expect(isQuietHours(quiet, at('15:30'))).toBe(true) // 21:00 IST
    expect(shouldPush(quiet, 'announcements', at('17:00'))).toBe(false)
  })

  it('handles same-day windows and disabled quiet hours', () => {
    const lunch = { quiet: { enabled: true, start: '12:00', end: '14:00' } }
    expect(isQuietHours(lunch, at('06:30'))).toBe(true) // 12:00 IST
    expect(isQuietHours(lunch, at('08:30'))).toBe(false) // 14:00 IST
    expect(isQuietHours({ quiet: { ...quiet.quiet, enabled: false } }, at('17:00'))).toBe(false)
  })

  it('always sends critical pushes', () => {
    expect(shouldPush({ ...quiet, mute: { announcements: true } }, 'critical', at('17:00'))).toBe(true)
  })
})
