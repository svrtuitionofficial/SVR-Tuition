import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'
import { fakeSupabase, eqOf, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))
vi.mock('@/lib/rate-limit', () => ({
  getClientIdentifier: vi.fn(() => 'c'),
  getRetryAfterSeconds: vi.fn(),
  rateLimitHeaders: vi.fn(),
  ratelimit: { api: vi.fn(async () => ({ success: true })) },
}))
vi.mock('@/lib/google-events', () => ({ logPaymentTransactionEvent: vi.fn() }))
vi.mock('@/lib/sheets-sync', () => ({ runSync: vi.fn() }))
vi.mock('@/lib/google-auth', () => ({ isGoogleConfigured: vi.fn(() => true) }))
vi.mock('@/lib/tutor-scope', () => ({ tutorManagesStudent: vi.fn(async () => true) }))
vi.mock('@/lib/payment-notify', () => ({ notifyPaymentDecision: vi.fn() }))
vi.mock('@/lib/late-alerts', () => ({ runAfterResponse: vi.fn() }))

import { POST, PATCH } from '@/app/api/payments/record/route'
import { createClient } from '@/lib/supabase/server'
import { runSync } from '@/lib/sheets-sync'
import { runAfterResponse } from '@/lib/late-alerts'
import { notifyPaymentDecision } from '@/lib/payment-notify'

const PAYMENT = { id: 'pay-1', student_id: 's1', paid_by: 's1', amount: 150000, status: 'pending', month: 3, year: 2026, reference_id: 'REF', created_at: 'x', updated_at: 'x' }

function setup(role: string, opts: { existingRef?: boolean; existingStatus?: string; updatedStatus?: string } = {}) {
  const f = fakeSupabase((c: FakeCall) => {
    if (c.table === 'profiles') return { data: { role } }
    if (c.table === 'parent_student') return { data: { id: 'l' } }
    if (c.table === 'payments' && c.op === 'select' && eqOf(c, 'reference_id'))
      return { data: opts.existingRef ? { id: 'pay-old', reference_id: eqOf(c, 'reference_id'), amount: 150000, status: 'pending' } : null }
    if (c.table === 'payments' && c.op === 'select') return { data: { status: opts.existingStatus ?? 'pending', paid_at: null, student_id: 's1' } }
    if (c.table === 'payments' && c.op === 'insert') return { data: { ...PAYMENT, reference_id: (c.payload as { reference_id: string }).reference_id } }
    if (c.table === 'payments' && c.op === 'update') return { data: { ...PAYMENT, status: opts.updatedStatus ?? 'paid' } }
    return {}
  }, { id: 's1' })
  vi.mocked(createClient).mockResolvedValue(f.client as never)
  return f.calls
}

const req = (method: string, body: unknown) =>
  new NextRequest('http://localhost/api/payments/record', { method, body: JSON.stringify(body) })

describe('POST /api/payments/record', () => {
  beforeEach(() => vi.clearAllMocks())

  it('replies without awaiting the Sheets resync', async () => {
    setup('student')
    const res = await POST(req('POST', { amount: 1500, month: 3, year: 2026 }))
    expect(res.status).toBe(200)
    expect(runSync).not.toHaveBeenCalled()
    expect(runAfterResponse).toHaveBeenCalledTimes(1)
  })

  it('returns the existing row when the clientRequestId was already recorded', async () => {
    const calls = setup('student', { existingRef: true })
    const res = await POST(req('POST', { amount: 1500, month: 3, year: 2026, clientRequestId: 'abc-12345-xyz' }))
    const json = await res.json()
    expect(json).toMatchObject({ success: true, duplicate: true, payment: { id: 'pay-old', referenceId: 'abc-12345-xyz' } })
    expect(calls.some((c) => c.table === 'payments' && c.op === 'insert')).toBe(false)
  })

  it('stores the client reference on first insert', async () => {
    const calls = setup('student')
    await POST(req('POST', { amount: 1500, referenceId: 'abc-12345-xyz' }))
    const insert = calls.find((c) => c.table === 'payments' && c.op === 'insert')!
    expect((insert.payload as { reference_id: string }).reference_id).toBe('abc-12345-xyz')
  })
})

describe('PATCH /api/payments/record', () => {
  beforeEach(() => vi.clearAllMocks())

  it('notifies the student/parents with the reason when a pending payment is rejected', async () => {
    setup('admin', { updatedStatus: 'failed' })
    const res = await PATCH(req('PATCH', { paymentId: 'pay-1', status: 'failed', reason: 'Blurry screenshot' }))
    expect(res.status).toBe(200)
    const tasks = vi.mocked(runAfterResponse).mock.calls.map((c) => c[0])
    for (const t of tasks) await t()
    expect(notifyPaymentDecision).toHaveBeenCalledWith(expect.objectContaining({ decision: 'failed', reason: 'Blurry screenshot', senderId: 's1' }))
  })

  it('does not notify on a plain edit of a settled payment', async () => {
    setup('admin', { existingStatus: 'paid', updatedStatus: 'paid' })
    await PATCH(req('PATCH', { paymentId: 'pay-1', description: 'fixed typo' }))
    for (const c of vi.mocked(runAfterResponse).mock.calls) await c[0]()
    expect(notifyPaymentDecision).not.toHaveBeenCalled()
  })
})
