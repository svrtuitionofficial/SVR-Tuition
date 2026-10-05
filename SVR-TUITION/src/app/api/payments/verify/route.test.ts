import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'
import { fakeSupabase, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))
vi.mock('@/lib/rate-limit', () => ({
  getClientIdentifier: vi.fn(() => 'c'),
  getRetryAfterSeconds: vi.fn(),
  rateLimitHeaders: vi.fn(),
  ratelimit: { api: vi.fn(async () => ({ success: true })) },
}))
vi.mock('@/lib/google-events', () => ({ logPaymentTransactionEvent: vi.fn() }))
vi.mock('@/lib/sheets-sync', () => ({ runSync: vi.fn() }))
vi.mock('@/lib/google-auth', () => ({ isGoogleConfigured: vi.fn(() => false) }))
vi.mock('@/lib/tutor-scope', () => ({ tutorManagesStudent: vi.fn(async () => true) }))
vi.mock('@/lib/payment-notify', () => ({ notifyPaymentDecision: vi.fn() }))
vi.mock('@/lib/late-alerts', () => ({ runAfterResponse: vi.fn() }))

import { POST } from '@/app/api/payments/verify/route'
import { createClient } from '@/lib/supabase/server'
import { runAfterResponse } from '@/lib/late-alerts'
import { notifyPaymentDecision } from '@/lib/payment-notify'

describe('POST /api/payments/verify', () => {
  beforeEach(() => vi.clearAllMocks())

  it('updates the payment, writes no phantom tables and notifies after the response', async () => {
    const f = fakeSupabase((c: FakeCall) => {
      if (c.table === 'profiles') return { data: { role: 'admin' } }
      if (c.table === 'payments' && c.op === 'select') return { data: { id: 'pay-1', student_id: 's1', status: 'pending', amount: 50000, month: 4, year: 2026 } }
      return {}
    }, { id: 'admin-1' })
    vi.mocked(createClient).mockResolvedValue(f.client as never)

    const res = await POST(new NextRequest('http://localhost/api/payments/verify', { method: 'POST', body: JSON.stringify({ paymentId: 'pay-1', status: 'rejected', notes: 'Wrong amount' }) }))
    expect(res.status).toBe(200)
    expect(f.calls.map((c) => c.table)).not.toContain('fee_status')
    expect(f.calls.map((c) => c.table)).not.toContain('admin_actions')
    expect(notifyPaymentDecision).not.toHaveBeenCalled() // deferred
    for (const c of vi.mocked(runAfterResponse).mock.calls) await c[0]()
    expect(notifyPaymentDecision).toHaveBeenCalledWith(expect.objectContaining({ decision: 'failed', reason: 'Wrong amount', senderId: 'admin-1' }))
  })
})
