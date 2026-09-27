import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'

vi.mock('@/lib/supabase/server', () => ({
  createClient: vi.fn(),
}))

vi.mock('@/lib/supabase/admin', () => ({
  createAdminClient: vi.fn(),
}))

vi.mock('@/lib/rate-limit', () => ({
  getClientIdentifier: vi.fn(),
  getRetryAfterSeconds: vi.fn(),
  rateLimitHeaders: vi.fn(),
  ratelimit: {
    api: vi.fn(),
  },
}))

vi.mock('@/lib/sanitize', () => ({
  sanitizeInput: vi.fn(),
}))

vi.mock('@/lib/google-events', () => ({
  logPaymentTransactionEvent: vi.fn(),
}))

vi.mock('@/lib/sheets-sync', () => ({
  runSync: vi.fn(),
}))

vi.mock('@/lib/google-auth', () => ({
  isGoogleConfigured: vi.fn(),
}))

import { POST } from '@/app/api/payments/attempt/route'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { getClientIdentifier, getRetryAfterSeconds, ratelimit, rateLimitHeaders } from '@/lib/rate-limit'
import { sanitizeInput } from '@/lib/sanitize'
import { logPaymentTransactionEvent } from '@/lib/google-events'
import { runSync } from '@/lib/sheets-sync'
import { isGoogleConfigured } from '@/lib/google-auth'

function makeRequest(body: Record<string, unknown>) {
  return new NextRequest('http://localhost/api/payments/attempt', {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
    },
    body: JSON.stringify(body),
  })
}

interface SetupOptions {
  user?: { id: string } | null
  role?: 'student' | 'parent' | 'admin'
  payment?: Record<string, unknown> | null
  paymentError?: Record<string, unknown> | null
  relationshipExists?: boolean
  adminUnavailable?: boolean
  updateError?: Record<string, unknown> | null
}

function setupRouteMocks(options: SetupOptions = {}) {
  const user = options.user ?? { id: 'student-1' }
  const role = options.role ?? 'student'
  const payment = options.payment ?? {
    id: 'payment-1',
    student_id: 'student-1',
    status: 'pending',
    amount: 5000,
    month: 3,
    year: 2026,
    reference_id: 'REF-001',
  }

  const profileQueryBuilder = {
    eq: vi.fn(),
    single: vi.fn(),
  }
  profileQueryBuilder.eq.mockReturnValue(profileQueryBuilder)
  profileQueryBuilder.single.mockResolvedValue({ data: { role }, error: null })

  const paymentsQueryBuilder = {
    eq: vi.fn(),
    single: vi.fn(),
  }
  paymentsQueryBuilder.eq.mockReturnValue(paymentsQueryBuilder)
  paymentsQueryBuilder.single.mockResolvedValue({
    data: options.payment === null ? null : payment,
    error: options.paymentError || null,
  })

  const relationshipQueryBuilder = {
    eq: vi.fn(),
    single: vi.fn(),
  }
  relationshipQueryBuilder.eq.mockReturnValue(relationshipQueryBuilder)
  relationshipQueryBuilder.single.mockResolvedValue(
    options.relationshipExists === false
      ? { data: null, error: { message: 'not found' } }
      : { data: { id: 'rel-1' }, error: null }
  )

  const fromSpy = vi.fn((table: string) => {
    if (table === 'profiles') {
      return {
        select: vi.fn().mockReturnValue(profileQueryBuilder),
      }
    }

    if (table === 'payments') {
      return {
        select: vi.fn().mockReturnValue(paymentsQueryBuilder),
      }
    }

    if (table === 'parent_student') {
      return {
        select: vi.fn().mockReturnValue(relationshipQueryBuilder),
      }
    }

    throw new Error(`Unexpected table for createClient.from: ${table}`)
  })

  vi.mocked(createClient).mockResolvedValue({
    auth: {
      getUser: vi.fn().mockResolvedValue({ data: { user } }),
    },
    from: fromSpy,
  } as any)

  const paymentUpdateBuilder = {
    eq: vi.fn(),
    select: vi.fn(),
    single: vi.fn(),
  }
  paymentUpdateBuilder.eq.mockReturnValue(paymentUpdateBuilder)
  paymentUpdateBuilder.select.mockReturnValue(paymentUpdateBuilder)
  paymentUpdateBuilder.single.mockResolvedValue({
    data: {
      id: 'payment-1',
      student_id: (payment as any).student_id,
      amount: 5000,
      status: 'paid',
      transaction_id: 'UTR-001',
      payment_method: 'upi',
      paid_at: '2026-03-29T09:10:11.000Z',
      reference_id: (payment as any).reference_id,
      month: (payment as any).month,
      year: (payment as any).year,
      paid_by: user?.id,
      updated_at: '2026-03-29T09:10:11.000Z',
    },
    error: options.updateError || null,
  })

  const updateSpy = vi.fn().mockReturnValue(paymentUpdateBuilder)
  const feeStatusUpsertSpy = vi.fn().mockResolvedValue({ error: null })
  const paymentEventsInsertSpy = vi.fn().mockResolvedValue({ error: null })

  const adminFromSpy = vi.fn((table: string) => {
    if (table === 'payments') {
      return {
        update: updateSpy,
      }
    }

    if (table === 'fee_status') {
      return {
        upsert: feeStatusUpsertSpy,
      }
    }

    if (table === 'payment_events') {
      return {
        insert: paymentEventsInsertSpy,
      }
    }

    throw new Error(`Unexpected table for createAdminClient.from: ${table}`)
  })

  vi.mocked(createAdminClient).mockReturnValue(
    options.adminUnavailable
      ? null
      : ({ from: adminFromSpy } as any)
  )

  return {
    updateSpy,
    feeStatusUpsertSpy,
    paymentEventsInsertSpy,
  }
}

describe('POST /api/payments/attempt', () => {
  beforeEach(() => {
    vi.clearAllMocks()

    vi.mocked(getClientIdentifier).mockReturnValue('client-1')
    vi.mocked(ratelimit.api).mockResolvedValue({
      success: true,
      reset: Date.now() + 10000,
    } as any)
    vi.mocked(getRetryAfterSeconds).mockReturnValue(30)
    vi.mocked(rateLimitHeaders).mockReturnValue({})

    vi.mocked(sanitizeInput).mockImplementation((value: string | null | undefined) => value || '')
    vi.mocked(logPaymentTransactionEvent).mockResolvedValue(undefined)
    vi.mocked(runSync).mockResolvedValue([])
    vi.mocked(isGoogleConfigured).mockReturnValue(false)
  })

  it('returns 429 when rate limited', async () => {
    vi.mocked(ratelimit.api).mockResolvedValueOnce({
      success: false,
      reset: Date.now() + 60000,
    } as any)
    vi.mocked(getRetryAfterSeconds).mockReturnValue(60)
    vi.mocked(rateLimitHeaders).mockReturnValue({ 'X-RateLimit-Remaining': '0' })

    const response = await POST(makeRequest({ paymentId: 'payment-1', transactionId: 'UTR-1' }))
    const payload = await response.json()

    expect(response.status).toBe(429)
    expect(payload.error).toBe('Too many requests')
    expect(payload.retryAfter).toBe(60)
    expect(createClient).not.toHaveBeenCalled()
  })

  it('returns 403 for parent not linked to the student payment', async () => {
    setupRouteMocks({
      role: 'parent',
      user: { id: 'parent-1' },
      relationshipExists: false,
    })

    const response = await POST(makeRequest({
      paymentId: 'payment-1',
      transactionId: 'UTR-1',
      amountPaid: 5000,
      paidAt: '2026-03-29T09:10:11.000Z',
    }))

    const payload = await response.json()
    expect(response.status).toBe(403)
    expect(payload.error).toBe('Forbidden')
    expect(createAdminClient).not.toHaveBeenCalled()
  })

  it('returns 400 for invalid paidAt timestamp', async () => {
    const { updateSpy } = setupRouteMocks()

    const response = await POST(makeRequest({
      paymentId: 'payment-1',
      transactionId: 'UTR-1',
      amountPaid: 5000,
      paidAt: 'invalid-date-time',
    }))

    const payload = await response.json()
    expect(response.status).toBe(400)
    expect(payload.error).toBe('Invalid paidAt timestamp')
    expect(updateSpy).not.toHaveBeenCalled()
  })

  it('records the submission as pending (admin verifies later), logs the event and syncs sheets', async () => {
    const { updateSpy, feeStatusUpsertSpy, paymentEventsInsertSpy } = setupRouteMocks()

    vi.mocked(sanitizeInput).mockReturnValue('UTR-SANITIZED')
    vi.mocked(isGoogleConfigured).mockReturnValue(true)

    const response = await POST(makeRequest({
      paymentId: 'payment-1',
      transactionId: ' UTR-SANITIZED ',
      amountPaid: 5500,
      paidAt: '2026-03-29T09:10:11.000Z',
    }))

    const payload = await response.json()

    expect(response.status).toBe(200)
    expect(payload.success).toBe(true)
    expect(payload.attempt.status).toBe('pending')
    expect(payload.attempt.transactionId).toBe('UTR-SANITIZED')
    expect(payload.attempt.amountPaid).toBe(5500)
    expect(payload.attempt.paidAt).toBe('2026-03-29T09:10:11.000Z')

    expect(updateSpy).toHaveBeenCalledWith(expect.objectContaining({
      amount: 5500,
      status: 'pending',
      transaction_id: 'UTR-SANITIZED',
      payment_method: 'upi',
      paid_at: '2026-03-29T09:10:11.000Z',
      paid_by: 'student-1',
    }))
    expect(updateSpy.mock.calls[0][0]).not.toHaveProperty('verified_by')
    expect(updateSpy.mock.calls[0][0]).not.toHaveProperty('verified_at')

    // fee_status only flips to paid on admin verification (/api/payments/verify).
    expect(feeStatusUpsertSpy).not.toHaveBeenCalled()

    expect(paymentEventsInsertSpy).toHaveBeenCalledWith(expect.objectContaining({
      payment_id: 'payment-1',
      event_type: 'payment_attempt',
      new_status: 'pending',
      amount_change: 5500,
      created_by: 'student-1',
    }))

    expect(logPaymentTransactionEvent).toHaveBeenCalledWith(expect.objectContaining({
      event: 'payment_attempt',
      paymentId: 'payment-1',
      amountPaise: 5500,
      status: 'pending',
      transactionId: 'UTR-SANITIZED',
    }))

    expect(runSync).toHaveBeenCalledTimes(2)
    expect(runSync).toHaveBeenCalledWith('payments')
    expect(runSync).toHaveBeenCalledWith('dashboard')
  })

  it('persists the uploaded proof and leaves proof_url untouched when none is sent', async () => {
    const withProof = setupRouteMocks()
    await POST(makeRequest({
      paymentId: 'payment-1',
      transactionId: 'UTR-1',
      amountPaid: 5000,
      proofUrl: 'https://example.test/proof.jpg',
    }))
    expect(withProof.updateSpy).toHaveBeenCalledWith(expect.objectContaining({
      proof_url: 'https://example.test/proof.jpg',
    }))

    vi.clearAllMocks()
    vi.mocked(sanitizeInput).mockImplementation((value: string | null | undefined) => value || '')
    const withoutProof = setupRouteMocks()
    await POST(makeRequest({
      paymentId: 'payment-1',
      transactionId: 'UTR-1',
      amountPaid: 5000,
    }))
    expect(withoutProof.updateSpy.mock.calls[0][0]).not.toHaveProperty('proof_url')
  })
})
