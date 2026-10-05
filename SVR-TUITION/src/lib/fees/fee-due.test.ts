import { describe, expect, it, vi } from 'vitest'

vi.mock('@/lib/send-push', () => ({ sendPushBatch: vi.fn(async () => []) }))

import { feeDueKind, feeDueLinks, feeDueText, runFeeDueReminders, studentsToRemind, DEFAULT_FEE_RULES } from './fee-due'
import { sendPushBatch } from '@/lib/send-push'

describe('feeDueKind', () => {
  it('sends on the due day, and on the last grace day only when a late fee exists', () => {
    expect(feeDueKind(10, DEFAULT_FEE_RULES)).toBe('due')
    expect(feeDueKind(15, DEFAULT_FEE_RULES)).toBeNull()
    const late = { ...DEFAULT_FEE_RULES, late_fee_type: 'flat', late_fee_value: 5000 }
    expect(feeDueKind(15, late)).toBe('grace_end')
    expect(feeDueKind(16, late)).toBeNull()
    expect(feeDueKind(30, { ...late, due_day: 28, grace_days: 2 }, 28)).toBeNull() // past month end
  })
})

describe('studentsToRemind', () => {
  it('skips paid, waived and submitted months; keeps unpaid and failed', () => {
    const rows = [
      { student_id: 'paid', status: 'paid', amount: 1, transaction_id: null, proof_url: null, waived_at: null },
      { student_id: 'waived', status: 'paid', amount: 0, transaction_id: null, proof_url: null, waived_at: '2026-10-01' },
      { student_id: 'submitted', status: 'pending', amount: 1, transaction_id: '612345678901', proof_url: null, waived_at: null },
      { student_id: 'bill', status: 'pending', amount: 1, transaction_id: null, proof_url: null, waived_at: null },
      { student_id: 'failed', status: 'failed', amount: 1, transaction_id: '1', proof_url: null, waived_at: null },
    ]
    expect(studentsToRemind(['paid', 'waived', 'submitted', 'bill', 'failed', 'none'], rows)).toEqual(['bill', 'failed', 'none'])
  })
})

describe('texts and links', () => {
  it('builds the deep links the app understands', () => {
    expect(feeDueLinks('s1', 9, 2026)).toEqual({ student: '/student/payments?pay=2026-09', parent: '/parent/payments?pay=2026-09:s1' })
    expect(feeDueText('due', 10, 2026).message).toContain('October 2026')
  })
})

/** Tiny chainable fake of the Supabase client: every query resolves to the rows registered for its table. */
function fakeDb(tables: Record<string, unknown[]>, inserted: unknown[][]) {
  const query = (table: string) => {
    const q: any = {
      select: () => q,
      eq: () => q,
      gt: () => q,
      in: () => q,
      order: () => q,
      limit: () => q,
      maybeSingle: async () => ({ data: (tables[table] ?? [])[0] ?? null, error: null }),
      upsert: (rows: Array<{ item_key: string }>) => ({ select: async () => ({ data: rows, error: null }) }),
      insert: async (rows: unknown[]) => {
        inserted.push(rows)
        return { error: null }
      },
      then: (resolve: (v: unknown) => unknown) => resolve({ data: tables[table] ?? [], error: null }),
    }
    return q
  }
  return { from: query }
}

describe('runFeeDueReminders', () => {
  it('notifies unpaid enrolled students and their parents with pay links on the due day', async () => {
    const inserted: unknown[][] = []
    const db = fakeDb(
      {
        fee_rules: [{ due_day: 6, grace_days: 5, late_fee_type: 'none', late_fee_value: 0 }],
        profiles: [{ id: 'a' }, { id: 'b' }, { id: 'c' }],
        enrollments: [{ id: 'e1', student_id: 'a' }, { id: 'e2', student_id: 'b' }],
        payments: [{ id: 'p1', student_id: 'b', status: 'paid', amount: 1, transaction_id: null, proof_url: null, waived_at: null }],
        parent_student: [{ parent_id: 'pa', student_id: 'a', can_receive_notifications: true }],
      },
      inserted
    )
    const r = await runFeeDueReminders(db, { now: new Date('2026-10-06T04:00:00Z') })
    expect(r).toMatchObject({ success: true, kind: 'due', month: 10, year: 2026, students: 1, notified: 2 })
    const rows = inserted[0] as Array<{ user_id: string; link: string }>
    expect(rows.map((x) => [x.user_id, x.link])).toEqual([
      ['a', '/student/payments?pay=2026-10'],
      ['pa', '/parent/payments?pay=2026-10:a'],
    ])
    expect(sendPushBatch).toHaveBeenCalledTimes(1)
  })

  it('does nothing on other days', async () => {
    const r = await runFeeDueReminders(fakeDb({ fee_rules: [] }, []), { now: new Date('2026-10-06T04:00:00Z') })
    expect(r.skipped).toBe(true)
  })
})
