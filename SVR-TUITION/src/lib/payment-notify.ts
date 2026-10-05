import { createAdminClient } from '@/lib/supabase/admin'
import { sendPushBatch } from '@/lib/send-push'
import { rupees } from '@/lib/finance-math'

type PaymentLike = { id: string; student_id: string; amount: number; month?: number | null; year?: number | null }

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

/** "₹1,500 fee for March 2026 was approved." / "... was rejected: <reason>" */
export function paymentDecisionText(payment: PaymentLike, decision: 'paid' | 'failed', reason?: string | null): { title: string; message: string } {
  const period = payment.month && payment.month >= 1 && payment.month <= 12 ? ` for ${MONTHS[payment.month - 1]}${payment.year ? ` ${payment.year}` : ''}` : ''
  const what = `${rupees(payment.amount)} fee payment${period}`
  if (decision === 'paid') return { title: 'Payment approved', message: `The ${what} was approved.` }
  const why = reason?.trim() ? `: ${reason.trim().slice(0, 300)}` : '.'
  return { title: 'Payment rejected', message: `The ${what} was rejected${why}` }
}

/**
 * Tell the student and their linked parents that a payment was approved or rejected (in-app notification +
 * push). Best effort: failures are logged, never thrown, so callers can run it after the response.
 */
export async function notifyPaymentDecision(input: {
  payment: PaymentLike
  decision: 'paid' | 'failed'
  reason?: string | null
  senderId: string
}): Promise<number> {
  const db = createAdminClient() as any
  if (!db) return 0
  try {
    const { data: links } = await db.from('parent_student').select('parent_id').eq('student_id', input.payment.student_id)
    const { title, message } = paymentDecisionText(input.payment, input.decision, input.reason)
    const recipients = [
      { userId: input.payment.student_id, link: '/student/payments' },
      ...((links || []) as { parent_id: string }[]).map((l) => ({ userId: l.parent_id, link: '/parent/payments' })),
    ]
    const createdAt = new Date().toISOString()
    const { error } = await db.from('notifications').insert(
      recipients.map((r) => ({
        user_id: r.userId,
        sender_id: input.senderId,
        sender_name: 'SVR Tuition',
        title,
        message,
        type: 'payment',
        priority: input.decision === 'failed' ? 'high' : 'normal',
        related_id: input.payment.id,
        link: r.link,
        read: false,
        created_at: createdAt,
      }))
    )
    if (error) {
      console.error('[payment-notify] notification insert failed:', error.message)
      return 0
    }
    await sendPushBatch(recipients.map((r) => ({ userId: r.userId, payload: { title, body: message, url: r.link, tag: 'payment' } })))
    return recipients.length
  } catch (error) {
    console.error('[payment-notify] failed:', error)
    return 0
  }
}
