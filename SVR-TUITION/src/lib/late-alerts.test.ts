import { beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('@/lib/send-push', () => ({ sendPushBatch: vi.fn(async (m: unknown[]) => m.map(() => ({ success: true }))) }))
vi.mock('@/lib/gmail-reminders', async (orig) => ({
  ...(await orig<typeof import('@/lib/gmail-reminders')>()),
  isPaymentReminderMailerConfigured: () => true,
  sendNoticeEmail: vi.fn(async () => {}),
}))

import { lateAlertText, lateAlertsFor, sendLateAlerts } from './late-alerts'
import { sendNoticeEmail } from '@/lib/gmail-reminders'
import { sendPushBatch } from '@/lib/send-push'

describe('lateAlertsFor', () => {
  it('picks students who newly turn late or whose minutes change', () => {
    const existing = new Map([
      ['same', { status: 'late', late_minutes: 10 }],
      ['changed', { status: 'late', late_minutes: 10 }],
      ['was-present', { status: 'present', late_minutes: null }],
    ])
    const alerts = lateAlertsFor(
      [
        { studentId: 'same', status: 'late', lateMinutes: 10 },
        { studentId: 'changed', status: 'late', lateMinutes: 25 },
        { studentId: 'was-present', status: 'late', lateMinutes: null },
        { studentId: 'new', status: 'late', lateMinutes: 5 },
        { studentId: 'absent', status: 'absent', lateMinutes: null },
      ],
      existing
    )
    expect(alerts).toEqual([
      { studentId: 'changed', lateMinutes: 25 },
      { studentId: 'was-present', lateMinutes: null },
      { studentId: 'new', lateMinutes: 5 },
    ])
  })

  it('writes the family message', () => {
    expect(lateAlertText('Arun', 'Maths - Batch A', 30, '2026-09-28')).toBe('Arun reached Maths - Batch A 30 min late on 28 Sep 2026.')
    expect(lateAlertText('Arun', 'Maths', null, '2026-01-05')).toBe('Arun reached Maths late on 5 Jan 2026.')
  })
})

describe('sendLateAlerts', () => {
  let claimed: Set<string>
  let inserted: Array<Record<string, unknown>>

  function db() {
    const tables: Record<string, unknown[]> = {
      profiles: [
        { id: 's1', full_name: 'Arun', email: 'arun@gmail.com', is_active: true, notification_prefs: null },
        { id: 'p1', full_name: 'Parent', email: 'parent@gmail.com', is_active: true, notification_prefs: { mute: { academic: true } } },
      ],
      parent_student: [{ parent_id: 'p1', student_id: 's1' }],
    }
    const q = (table: string) => {
      const query: Record<string, unknown> = {}
      for (const m of ['select', 'eq', 'in']) query[m] = () => query
      query.then = (res: (v: unknown) => unknown) => Promise.resolve({ data: tables[table] ?? [], error: null }).then(res)
      query.upsert = (rows: Array<{ item_key: string }>) => ({
        select: async () => {
          const fresh = rows.filter((r) => !claimed.has(r.item_key))
          fresh.forEach((r) => claimed.add(r.item_key))
          return { data: fresh, error: null }
        },
      })
      query.insert = async (rows: Array<Record<string, unknown>>) => {
        inserted.push(...rows)
        return { error: null }
      }
      return query
    }
    return { from: q }
  }

  beforeEach(() => {
    claimed = new Set()
    inserted = []
    vi.mocked(sendNoticeEmail).mockClear()
    vi.mocked(sendPushBatch).mockClear()
  })

  it('notifies the student and parents once (in-app, push, email) and respects email opt-outs', async () => {
    const input = { batchId: 'b1', batchName: 'Maths', date: '2026-09-28', alerts: [{ studentId: 's1', lateMinutes: 30 }], senderId: 't1' }
    const first = await sendLateAlerts(db(), input)
    expect(first).toMatchObject({ alerted: 1, notifications: 2, pushSent: 2, emailed: 1 })
    expect(inserted.map((r) => [r.user_id, r.link])).toEqual([
      ['s1', '/student/attendance'],
      ['p1', '/parent/attendance'],
    ])
    expect(inserted[1].message).toBe('Arun reached Maths 30 min late on 28 Sep 2026.')
    // The parent muted academic notifications: no email for them.
    expect(vi.mocked(sendNoticeEmail).mock.calls.map((c) => c[0].to)).toEqual(['arun@gmail.com'])

    // Re-saving the same sheet (or an offline replay) never alerts twice.
    const again = await sendLateAlerts(db(), input)
    expect(again.alerted).toBe(0)
    expect(inserted).toHaveLength(2)

    // A corrected minute count alerts again.
    expect((await sendLateAlerts(db(), { ...input, alerts: [{ studentId: 's1', lateMinutes: 45 }] })).alerted).toBe(1)
  })
})
