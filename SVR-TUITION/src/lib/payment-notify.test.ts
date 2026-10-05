import { beforeEach, describe, expect, it, vi } from 'vitest'
import { fakeSupabase, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/admin', () => ({ createAdminClient: vi.fn() }))
vi.mock('@/lib/send-push', () => ({ sendPushBatch: vi.fn(async () => []) }))

import { notifyPaymentDecision, paymentDecisionText } from '@/lib/payment-notify'
import { createAdminClient } from '@/lib/supabase/admin'
import { sendPushBatch } from '@/lib/send-push'

const PAYMENT = { id: 'pay-1', student_id: 's1', amount: 150000, month: 3, year: 2026 }

describe('paymentDecisionText', () => {
  it('describes approval and rejection with reason', () => {
    expect(paymentDecisionText(PAYMENT, 'paid').message).toBe('The ₹1,500 fee payment for March 2026 was approved.')
    expect(paymentDecisionText(PAYMENT, 'failed', ' Blurry ').message).toBe('The ₹1,500 fee payment for March 2026 was rejected: Blurry')
    expect(paymentDecisionText({ ...PAYMENT, month: null }, 'failed').message).toBe('The ₹1,500 fee payment was rejected.')
  })
})

describe('notifyPaymentDecision', () => {
  beforeEach(() => vi.clearAllMocks())

  it('notifies the student and every linked parent', async () => {
    const f = fakeSupabase((c: FakeCall) => (c.table === 'parent_student' ? { data: [{ parent_id: 'p1' }, { parent_id: 'p2' }] } : {}))
    vi.mocked(createAdminClient).mockReturnValue(f.client as never)
    expect(await notifyPaymentDecision({ payment: PAYMENT, decision: 'paid', senderId: 'admin-1' })).toBe(3)
    const insert = f.calls.find((c) => c.table === 'notifications')!
    const rows = insert.payload as { user_id: string; type: string; link: string; related_id: string }[]
    expect(rows.map((r) => [r.user_id, r.link])).toEqual([['s1', '/student/payments'], ['p1', '/parent/payments'], ['p2', '/parent/payments']])
    expect(rows.every((r) => r.type === 'payment' && r.related_id === 'pay-1')).toBe(true)
    expect(sendPushBatch).toHaveBeenCalledTimes(1)
  })
})
