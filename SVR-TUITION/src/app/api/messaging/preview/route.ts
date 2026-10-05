import { NextRequest, NextResponse } from 'next/server'
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit'
import { cleanText } from '@/lib/sanitize'
import { requireStaff } from '@/lib/ops/auth'
import { buildRecipients, parseAudience, resolveTargets } from '@/lib/ops/audience'
import { SEND_TO, type SendTo } from '@/lib/ops/template'

/**
 * POST { audience, sendTo, title, body } → how many people a message reaches and the placeholder values of one
 * real sample recipient (the app renders the preview with them while the text is edited).
 */
export async function POST(request: NextRequest) {
  const staff = await requireStaff({ tutors: true })
  if (staff instanceof NextResponse) return staff
  const limit = await dbRateLimit(staff.db, `msg-preview:${staff.userId}`, 240, 3600)
  if (!limit.success) return tooManyRequests(limit)
  const b = ((await request.json().catch(() => null)) ?? {}) as Record<string, unknown>
  const sendTo: SendTo = (SEND_TO as readonly unknown[]).includes(b.sendTo) ? (b.sendTo as SendTo) : 'parents'
  const targets = await resolveTargets(staff.db, parseAudience(b.audience), { role: staff.role, userId: staff.userId })
  if ('error' in targets) return NextResponse.json({ error: targets.error }, { status: 403 })
  // Lookups follow the placeholders the texts use (the app asks again when that set changes).
  const texts = [cleanText(b.title, 100), cleanText(b.body, 1000, true)]
  const recipients = await buildRecipients(staff.db, targets, sendTo, { texts, senderName: staff.name, senderRole: staff.role })
  const sample = recipients.find((r) => r.role === (sendTo === 'students' ? 'student' : 'parent')) ?? recipients[0] ?? null
  return NextResponse.json({
    students: new Set(targets.map((t) => t.studentId)).size,
    recipients: recipients.length,
    withApp: recipients.filter((r) => r.userId).length,
    phoneOnly: recipients.filter((r) => !r.userId).length,
    withPhone: recipients.filter((r) => r.phone).length,
    sample: sample ? { name: sample.name, role: sample.role, vars: sample.vars } : null,
  })
}
