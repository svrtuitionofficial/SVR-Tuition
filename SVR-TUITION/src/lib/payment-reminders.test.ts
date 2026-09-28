import { beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('@/lib/supabase/admin', () => ({ createAdminClient: vi.fn() }))
vi.mock('@/lib/gmail-reminders', async (orig) => ({
  ...(await orig<typeof import('@/lib/gmail-reminders')>()),
  isPaymentReminderMailerConfigured: () => true,
  sendPaymentReminderEmail: vi.fn(async () => {}),
}))

import { runPaymentReminderDispatch } from './payment-reminders'
import { createAdminClient } from '@/lib/supabase/admin'
import { sendPaymentReminderEmail } from '@/lib/gmail-reminders'

type Row = Record<string, unknown>
let db: Record<string, Row[]>

/** Tiny PostgREST stand-in: eq / is / not-null / gt / in filters, order+limit, update().eq(). */
function from(table: string) {
  const filters: Array<(r: Row) => boolean> = []
  let limit = Infinity
  const q: Record<string, unknown> = {}
  q.select = () => q
  q.eq = (c: string, v: unknown) => (filters.push((r) => r[c] === v), q)
  q.is = (c: string, v: unknown) => (filters.push((r) => (r[c] ?? null) === v), q)
  q.not = (c: string) => (filters.push((r) => r[c] != null), q)
  q.gt = (c: string, v: string) => (filters.push((r) => String(r[c]) > v), q)
  q.in = (c: string, vs: unknown[]) => (filters.push((r) => vs.includes(r[c])), q)
  q.order = () => q
  q.limit = (n: number) => ((limit = n), q)
  q.then = (res: (v: unknown) => unknown) =>
    Promise.resolve({ data: (db[table] ?? []).filter((r) => filters.every((f) => f(r))).sort((a, b) => String(a.id).localeCompare(String(b.id))).slice(0, limit), error: null }).then(res)
  q.update = (patch: Row) => ({
    eq: async (c: string, v: unknown) => {
      for (const r of db[table] ?? []) if (r[c] === v) Object.assign(r, patch)
      return { error: null }
    },
  })
  return q
}

const now = new Date('2026-09-10T04:00:00Z') // 09:30 IST on the 10th

describe('runPaymentReminderDispatch', () => {
  beforeEach(() => {
    vi.mocked(sendPaymentReminderEmail).mockClear()
    db = {
      payments: [
        { id: 'p1', student_id: 's1', amount: 150000, month: 9, year: 2026, due_date: null, status: 'pending', reminder_sent_at: null },
        { id: 'p2', student_id: 's2', amount: 150000, month: 9, year: 2026, due_date: null, status: 'paid', reminder_sent_at: null },
      ],
      profiles: [
        { id: 's1', full_name: 'Arun', email: 'arun@gmail.com', is_active: true, role: 'student' },
        { id: 's2', full_name: 'Bala', email: 'bala@gmail.com', is_active: true, role: 'student' },
      ],
      parent_student: [],
    }
    vi.mocked(createAdminClient).mockReturnValue({ from } as never)
  })

  it('stamps each reminded payment so a retry or the next day never mails it again', async () => {
    const first = await runPaymentReminderDispatch({ now })
    expect(first).toMatchObject({ mode: 'payments', remindersMarked: 1, sentEmails: 1, remaining: 0 })
    expect(db.payments[0].reminder_sent_at).toEqual(expect.any(String))

    const retry = await runPaymentReminderDispatch({ now })
    expect(retry).toMatchObject({ skipped: true, reason: 'Reminders for this month were already sent.' })
    expect(sendPaymentReminderEmail).toHaveBeenCalledTimes(1)
  })

  it('stops starting new sends after the deadline and reports what is left', async () => {
    const res = await runPaymentReminderDispatch({ now, deadlineAt: Date.now() - 1 })
    expect(res).toMatchObject({ mode: 'payments', remindersMarked: 0, remaining: 1 })
    expect(sendPaymentReminderEmail).not.toHaveBeenCalled()
  })
})
