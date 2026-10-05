import { cleanText } from '@/lib/sanitize'
import type { AnyDb } from './auth'

/** Owner approval workflow (20261006_admin_control.sql). Pure validation + planners are unit-tested. */
export const APPROVAL_TYPES = ['refund', 'discount', 'fee_waiver', 'delete_student', 'payroll_payment', 'other'] as const
export type ApprovalType = (typeof APPROVAL_TYPES)[number]

export const APPROVAL_LABELS: Record<ApprovalType, string> = {
  refund: 'Refund',
  discount: 'Discount',
  fee_waiver: 'Fee waiver',
  delete_student: 'Delete student',
  payroll_payment: 'Salary payment',
  other: 'Request',
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const DATE = /^\d{4}-\d{2}-\d{2}$/
const MONTH_START = /^\d{4}-\d{2}-01$/
const METHODS = ['cash', 'upi', 'bank', 'card', 'other']
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

export interface NewApproval {
  type: ApprovalType
  summary: string
  reason: string | null
  amount: number | null
  payload: Record<string, unknown>
}

type Result<T> = { ok: true; value: T } | { ok: false; error: string }

const isInt = (v: unknown, min: number, max: number) => typeof v === 'number' && Number.isInteger(v) && v >= min && v <= max

/** What each type must carry so the server can perform it on approval. */
export function payloadError(type: ApprovalType, p: Record<string, unknown>): string | null {
  const uuid = (k: string) => typeof p[k] === 'string' && UUID.test(p[k] as string)
  switch (type) {
    case 'delete_student':
      return uuid('student_id') ? null : 'Which student?'
    case 'fee_waiver':
      if (!uuid('student_id')) return 'Which student?'
      return isInt(p.month, 1, 12) && isInt(p.year, 2020, 2100) ? null : 'Which month and year?'
    case 'refund':
      return uuid('payment_id') ? null : 'Which payment?'
    case 'discount':
      // Either a one-off cut on a pending fee entry, or a standing discount (student_fee_overrides).
      if (uuid('payment_id')) return isInt(p.discount, 1, 1_000_000_000) ? null : 'How much discount (in paise)?'
      if (!uuid('student_id')) return 'Which student or fee entry?'
      if (p.discount_type !== 'percent' && p.discount_type !== 'flat') return 'Percent or flat discount?'
      if (!isInt(p.discount_value, 1, p.discount_type === 'percent' ? 100 : 10_000_000)) return 'How much discount?'
      if (typeof p.valid_from !== 'string' || !MONTH_START.test(p.valid_from)) return 'From which month?'
      if (p.valid_to != null && (typeof p.valid_to !== 'string' || !MONTH_START.test(p.valid_to) || p.valid_to < p.valid_from)) return 'Check the last month'
      return null
    case 'payroll_payment':
      if (!uuid('line_id')) return 'Which payroll line?'
      if (typeof p.paid_on !== 'string' || !DATE.test(p.paid_on)) return 'When was it paid?'
      return typeof p.method === 'string' && METHODS.includes(p.method) ? null : 'How was it paid?'
    default:
      return null
  }
}

/** Validates a new request body from the app. */
export function parseApprovalRequest(body: unknown): Result<NewApproval> {
  if (!body || typeof body !== 'object') return { ok: false, error: 'Invalid request' }
  const b = body as Record<string, unknown>
  const type = b.type as ApprovalType
  if (!APPROVAL_TYPES.includes(type)) return { ok: false, error: 'Unknown request type' }
  const summary = cleanText(b.summary, 300)
  if (!summary) return { ok: false, error: 'Describe the request' }
  const reason = cleanText(b.reason, 1000, true) || null
  if (b.amount != null && !isInt(b.amount, 0, 2_000_000_000)) return { ok: false, error: 'Invalid amount' }
  const payload = b.payload && typeof b.payload === 'object' && !Array.isArray(b.payload) ? (b.payload as Record<string, unknown>) : {}
  if (JSON.stringify(payload).length > 4000) return { ok: false, error: 'Request details are too long' }
  const err = payloadError(type, payload)
  if (err) return { ok: false, error: err }
  return { ok: true, value: { type, summary, reason, amount: (b.amount as number | null | undefined) ?? null, payload } }
}

export interface PaymentRow {
  id: string
  student_id: string
  status: string
  amount: number
  notes?: string | null
}

const appendNote = (notes: string | null | undefined, line: string) => [notes?.trim(), line].filter(Boolean).join('\n').slice(0, 2000)

/** Refund = the existing convention: the paid entry becomes status 'refunded' (finance stops counting it). */
export function planRefund(p: PaymentRow | null, reason: string): Result<Record<string, unknown>> {
  if (!p) return { ok: false, error: 'The payment no longer exists' }
  if (p.status === 'refunded') return { ok: false, error: 'This payment is already refunded' }
  if (p.status !== 'paid' || !(p.amount > 0)) return { ok: false, error: 'Only a paid fee can be refunded' }
  return { ok: true, value: { status: 'refunded', notes: appendNote(p.notes, `Refunded (owner approved)${reason ? `: ${reason}` : ''}`), updated_at: new Date().toISOString() } }
}

/** Discount on a pending fee entry: the amount due goes down. */
export function planDiscount(p: PaymentRow | null, discount: number, reason: string): Result<Record<string, unknown>> {
  if (!p) return { ok: false, error: 'The fee entry no longer exists' }
  if (p.status !== 'pending') return { ok: false, error: 'A discount applies to a fee that is still pending' }
  if (!(discount > 0) || discount >= p.amount) return { ok: false, error: 'The discount must be less than the fee' }
  const rupees = (discount / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 })
  return {
    ok: true,
    value: { amount: p.amount - discount, notes: appendNote(p.notes, `Discount ₹${rupees} (owner approved)${reason ? `: ${reason}` : ''}`), updated_at: new Date().toISOString() },
  }
}

/** The ₹0 'paid' + waived_* row the app's "Waive / Exempt" button creates. */
export function waiverRow(studentId: string, month: number, year: number, ownerId: string, reason: string, now = new Date()) {
  const iso = now.toISOString()
  return {
    student_id: studentId,
    amount: 0,
    currency: 'INR',
    month,
    year,
    status: 'paid',
    payment_method: 'cash',
    paid_at: iso,
    waived_at: iso,
    waived_by: ownerId,
    waived_reason: reason || null,
    description: `Fee Waived / Exempted for ${MONTHS[month - 1]} ${year}`,
    notes: 'Exempted by the owner (approval request). No fee due.',
  }
}

export interface ApprovalRecord {
  id: string
  type: ApprovalType
  payload: Record<string, unknown>
  reason: string | null
}

/**
 * Performs an approved request. [owner] is the deciding owner's own client (RLS applies and the audit log records
 * them); [service] has the service key (only for deleting the auth account).
 */
export async function executeApproval(ctx: { owner: AnyDb; service: AnyDb; ownerId: string }, req: ApprovalRecord): Promise<Record<string, unknown>> {
  const p = req.payload
  const reason = cleanText(req.reason, 300)
  const fail = (msg: string): never => {
    throw new Error(msg)
  }
  // Refund, or a one-off discount on one pending fee entry.
  const changePayment = async () => {
    const { data, error } = await ctx.owner.from('payments').select('id, student_id, status, amount, notes').eq('id', p.payment_id).maybeSingle()
    if (error) fail(error.message)
    const plan = req.type === 'refund' ? planRefund(data as PaymentRow | null, reason) : planDiscount(data as PaymentRow | null, p.discount as number, reason)
    if (!plan.ok) fail(plan.error)
    const { error: updateError } = await ctx.owner.from('payments').update((plan as { value: Record<string, unknown> }).value).eq('id', p.payment_id)
    if (updateError) fail(updateError.message)
    return { payment_id: p.payment_id }
  }
  switch (req.type) {
    case 'delete_student': {
      const id = p.student_id as string
      const { data: target, error } = await ctx.service.from('profiles').select('role').eq('id', id).maybeSingle()
      if (error) fail(error.message)
      if (!target) return { deleted: id, note: 'Already deleted' }
      if ((target as { role: string }).role !== 'student') fail('Only student accounts can be deleted')
      const { error: authError } = await ctx.service.auth.admin.deleteUser(id)
      if (authError) {
        const { error: profileError } = await ctx.service.from('profiles').delete().eq('id', id)
        if (profileError) fail(authError.message)
      }
      return { deleted: id }
    }
    case 'fee_waiver': {
      const month = p.month as number
      const year = p.year as number
      const { data: rows, error } = await ctx.owner
        .from('payments')
        .select('id, status, amount, waived_at')
        .eq('student_id', p.student_id)
        .eq('month', month)
        .eq('year', year)
        .eq('status', 'paid')
      if (error) fail(error.message)
      const list = (rows ?? []) as Array<{ id: string; amount: number; waived_at: string | null }>
      if (list.some((r) => r.waived_at || r.amount === 0)) return { already: true }
      if (list.some((r) => r.amount > 0)) fail(`${MONTHS[month - 1]} ${year} is already paid; refund it instead`)
      const { data, error: insertError } = await ctx.owner.from('payments').insert(waiverRow(p.student_id as string, month, year, ctx.ownerId, reason)).select('id').single()
      if (insertError) fail(insertError.message)
      return { payment_id: (data as { id: string }).id }
    }
    case 'discount':
      if (typeof p.payment_id !== 'string') {
        const { data, error } = await ctx.owner
          .from('student_fee_overrides')
          .insert({
            student_id: p.student_id,
            discount_type: p.discount_type,
            discount_value: p.discount_value,
            valid_from: p.valid_from,
            valid_to: p.valid_to ?? null,
            label: cleanText(p.label, 40) || 'Discount',
            reason: reason || null,
          })
          .select('id')
          .single()
        if (error) fail(/42P01|PGRST205|does not exist/i.test(`${error.code ?? ''} ${error.message ?? ''}`) ? 'Fee plans are not set up yet (20261006_fee_automation.sql)' : error.message)
        return { override_id: (data as { id: string }).id }
      }
      return changePayment()
    case 'refund':
      return changePayment()
    case 'payroll_payment': {
      const { data, error } = await ctx.owner.rpc('payroll_mark_paid', {
        p_line_id: p.line_id,
        p_paid_on: p.paid_on,
        p_method: p.method,
        p_reference: typeof p.reference === 'string' && p.reference.trim() ? p.reference.trim().slice(0, 80) : null,
      })
      if (error) fail(error.message)
      return (data as Record<string, unknown>) ?? {}
    }
    default:
      return {}
  }
}
