import { describe, expect, it, vi } from 'vitest'

vi.mock('@/lib/send-push', () => ({ sendPushToUsers: vi.fn() }))
vi.mock('@/lib/report-card/auth', () => ({ getViewer: vi.fn() }))

import { executeApproval, parseApprovalRequest, planDiscount, planRefund, waiverRow } from './approvals'

const S = '11111111-2222-3333-4444-555555555555'

describe('parseApprovalRequest', () => {
  it('accepts a complete fee waiver and trims the text', () => {
    const r = parseApprovalRequest({ type: 'fee_waiver', summary: '  Waive Sep for Ravi  ', amount: 150000, payload: { student_id: S, month: 9, year: 2026 } })
    expect(r).toEqual({ ok: true, value: { type: 'fee_waiver', summary: 'Waive Sep for Ravi', reason: null, amount: 150000, payload: { student_id: S, month: 9, year: 2026 } } })
  })

  it('rejects unknown types, missing payload fields and bad amounts', () => {
    expect(parseApprovalRequest({ type: 'bribe', summary: 'x' })).toMatchObject({ ok: false })
    expect(parseApprovalRequest({ type: 'refund', summary: 'x', payload: {} })).toEqual({ ok: false, error: 'Which payment?' })
    expect(parseApprovalRequest({ type: 'fee_waiver', summary: 'x', payload: { student_id: S, month: 13, year: 2026 } })).toEqual({ ok: false, error: 'Which month and year?' })
    expect(parseApprovalRequest({ type: 'discount', summary: 'x', payload: { payment_id: S, discount: 0 } })).toMatchObject({ ok: false })
    expect(parseApprovalRequest({ type: 'payroll_payment', summary: 'x', payload: { line_id: S, paid_on: '2026-10-05', method: 'crypto' } })).toEqual({ ok: false, error: 'How was it paid?' })
    expect(parseApprovalRequest({ type: 'other', summary: '   ' })).toEqual({ ok: false, error: 'Describe the request' })
    expect(parseApprovalRequest({ type: 'other', summary: 'x', amount: -5 })).toEqual({ ok: false, error: 'Invalid amount' })
    expect(parseApprovalRequest({ type: 'other', summary: 'Buy a projector' })).toMatchObject({ ok: true })
    // standing discount (fee override)
    expect(parseApprovalRequest({ type: 'discount', summary: 'x', payload: { student_id: S, discount_type: 'percent', discount_value: 20, valid_from: '2026-11-01' } })).toMatchObject({ ok: true })
    expect(parseApprovalRequest({ type: 'discount', summary: 'x', payload: { student_id: S, discount_type: 'percent', discount_value: 120, valid_from: '2026-11-01' } })).toMatchObject({ ok: false })
    expect(parseApprovalRequest({ type: 'discount', summary: 'x', payload: { student_id: S, discount_type: 'flat', discount_value: 5000, valid_from: '2026-11-05' } })).toEqual({ ok: false, error: 'From which month?' })
  })
})

describe('planners', () => {
  it('refund: only a paid, non-zero fee becomes refunded with a note', () => {
    expect(planRefund(null, '')).toMatchObject({ ok: false })
    expect(planRefund({ id: 'p', student_id: S, status: 'pending', amount: 100 }, '')).toMatchObject({ ok: false })
    expect(planRefund({ id: 'p', student_id: S, status: 'refunded', amount: 100 }, '')).toEqual({ ok: false, error: 'This payment is already refunded' })
    const r = planRefund({ id: 'p', student_id: S, status: 'paid', amount: 100, notes: 'UPI' }, 'Left the centre')
    expect(r.ok && r.value.status).toBe('refunded')
    expect(r.ok && r.value.notes).toBe('UPI\nRefunded (owner approved): Left the centre')
  })

  it('discount: lowers a pending fee, never to zero or below', () => {
    const p = { id: 'p', student_id: S, status: 'pending', amount: 150000 }
    const r = planDiscount(p, 50000, 'Sibling')
    expect(r.ok && r.value.amount).toBe(100000)
    expect(r.ok && String(r.value.notes)).toContain('Discount ₹500')
    expect(planDiscount(p, 150000, '')).toMatchObject({ ok: false })
    expect(planDiscount({ ...p, status: 'paid' }, 100, '')).toMatchObject({ ok: false })
  })

  it('waiver row matches the app\'s Waive / Exempt record', () => {
    const row = waiverRow(S, 9, 2026, 'owner', 'Hardship', new Date('2026-10-06T00:00:00Z'))
    expect(row).toMatchObject({ amount: 0, status: 'paid', month: 9, year: 2026, waived_by: 'owner', waived_reason: 'Hardship', description: 'Fee Waived / Exempted for September 2026' })
    expect(row.waived_at).toBe('2026-10-06T00:00:00.000Z')
  })
})

/** Minimal chainable fake of the supabase-js query builder: every call returns itself; awaiting resolves [result]. */
function fakeDb(results: Record<string, unknown>) {
  const calls: Array<{ table: string; op: string; arg?: unknown }> = []
  const db = {
    calls,
    from(table: string) {
      let op = 'select'
      let arg: unknown
      const q: Record<string, unknown> = {}
      for (const m of ['select', 'eq', 'order', 'range', 'limit', 'in']) q[m] = () => q
      q.insert = (a: unknown) => ((op = 'insert'), (arg = a), q)
      q.update = (a: unknown) => ((op = 'update'), (arg = a), q)
      q.delete = () => ((op = 'delete'), q)
      const done = () => {
        calls.push({ table, op, arg })
        return results[`${table}.${op}`] ?? { data: null, error: null }
      }
      q.single = async () => done()
      q.maybeSingle = async () => done()
      q.then = (resolve: (v: unknown) => void) => resolve(done())
      return q
    },
    rpc: vi.fn(async () => ({ data: { expense_id: 'e1' }, error: null })),
    auth: { admin: { deleteUser: vi.fn(async () => ({ error: null })) } },
  }
  return db
}

describe('executeApproval', () => {
  it('waives a month that is not paid yet', async () => {
    const owner = fakeDb({ 'payments.select': { data: [], error: null }, 'payments.insert': { data: { id: 'pay1' }, error: null } })
    const r = await executeApproval({ owner, service: fakeDb({}), ownerId: 'o' }, { id: 'a', type: 'fee_waiver', payload: { student_id: S, month: 9, year: 2026 }, reason: 'x' })
    expect(r).toEqual({ payment_id: 'pay1' })
    expect(owner.calls.find((c) => c.op === 'insert')?.arg).toMatchObject({ amount: 0, waived_by: 'o' })
  })

  it('refuses to waive a month that is already paid', async () => {
    const owner = fakeDb({ 'payments.select': { data: [{ id: 'p', amount: 150000, waived_at: null }], error: null } })
    await expect(executeApproval({ owner, service: fakeDb({}), ownerId: 'o' }, { id: 'a', type: 'fee_waiver', payload: { student_id: S, month: 9, year: 2026 }, reason: null })).rejects.toThrow(/already paid/)
  })

  it('deletes only students, through the auth admin API', async () => {
    const service = fakeDb({ 'profiles.select': { data: { role: 'student' }, error: null } })
    await executeApproval({ owner: fakeDb({}), service, ownerId: 'o' }, { id: 'a', type: 'delete_student', payload: { student_id: S }, reason: null })
    expect(service.auth.admin.deleteUser).toHaveBeenCalledWith(S)
    const tutor = fakeDb({ 'profiles.select': { data: { role: 'tutor' }, error: null } })
    await expect(executeApproval({ owner: fakeDb({}), service: tutor, ownerId: 'o' }, { id: 'a', type: 'delete_student', payload: { student_id: S }, reason: null })).rejects.toThrow(/Only student/)
  })

  it('a standing discount becomes a fee override; a one-off one lowers the pending entry', async () => {
    const owner = fakeDb({ 'student_fee_overrides.insert': { data: { id: 'ov1' }, error: null } })
    const r = await executeApproval(
      { owner, service: fakeDb({}), ownerId: 'o' },
      { id: 'a', type: 'discount', payload: { student_id: S, discount_type: 'percent', discount_value: 20, valid_from: '2026-11-01' }, reason: 'Sibling' }
    )
    expect(r).toEqual({ override_id: 'ov1' })
    expect(owner.calls[0].arg).toMatchObject({ discount_type: 'percent', discount_value: 20, label: 'Discount', reason: 'Sibling' })
    const pending = fakeDb({ 'payments.select': { data: { id: 'p', student_id: S, status: 'pending', amount: 150000 }, error: null } })
    await executeApproval({ owner: pending, service: fakeDb({}), ownerId: 'o' }, { id: 'a', type: 'discount', payload: { payment_id: S, discount: 50000 }, reason: null })
    expect(pending.calls.find((c) => c.op === 'update')?.arg).toMatchObject({ amount: 100000 })
  })

  it('refunds a paid fee', async () => {
    const owner = fakeDb({ 'payments.select': { data: { id: 'p', student_id: S, status: 'paid', amount: 150000 }, error: null } })
    expect(await executeApproval({ owner, service: fakeDb({}), ownerId: 'o' }, { id: 'a', type: 'refund', payload: { payment_id: S }, reason: 'Left' })).toEqual({ payment_id: S })
    expect(owner.calls.find((c) => c.op === 'update')?.arg).toMatchObject({ status: 'refunded' })
  })

  it('pays a salary with the owner\'s own client', async () => {
    const owner = fakeDb({})
    const r = await executeApproval({ owner, service: fakeDb({}), ownerId: 'o' }, { id: 'a', type: 'payroll_payment', payload: { line_id: S, paid_on: '2026-10-05', method: 'upi', reference: ' UTR1 ' }, reason: null })
    expect(owner.rpc).toHaveBeenCalledWith('payroll_mark_paid', { p_line_id: S, p_paid_on: '2026-10-05', p_method: 'upi', p_reference: 'UTR1' })
    expect(r).toEqual({ expense_id: 'e1' })
  })
})
