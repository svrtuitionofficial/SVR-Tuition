import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { dbRateLimit, getClientIdentifier, tooManyRequests } from '@/lib/rate-limit'
import { missingSchema } from '@/lib/ops/auth'
import { notifyUsers } from '@/lib/ops/deliver'
import { parseEnquiry } from '@/lib/ops/enquiry'

type Db = any

/**
 * Public admission enquiry (the /enquire page). Honeypot field `website` must stay empty; limited per IP and per
 * phone number. Creates a lead (service role) and tells every admin (in-app + push).
 */
export async function POST(request: NextRequest) {
  const raw = (await request.json().catch(() => null)) as Record<string, unknown> | null
  // Bots fill every field: pretend it worked, store nothing.
  if (raw && typeof raw.website === 'string' && raw.website.trim()) return NextResponse.json({ success: true })
  const parsed = parseEnquiry(raw)
  if ('error' in parsed) return NextResponse.json({ error: parsed.error }, { status: 400 })

  const db = createAdminClient() as Db
  if (!db) return NextResponse.json({ error: 'Enquiries are unavailable right now. Please call us instead.' }, { status: 503 })
  const ipLimit = await dbRateLimit(db, `enquire-ip:${getClientIdentifier(request)}`, 5, 3600)
  if (!ipLimit.success) return tooManyRequests(ipLimit, 'Too many enquiries from this network. Please try again in an hour.')
  const phoneLimit = await dbRateLimit(db, `enquire-phone:${parsed.phone}`, 3, 86400)
  if (!phoneLimit.success) return tooManyRequests(phoneLimit, 'We already have your enquiry. Our team will call you soon.')

  // The same family enquiring again within a month is one lead, not two.
  const since = new Date(Date.now() - 30 * 86_400_000).toISOString()
  const { data: existing, error: findError } = await db
    .from('leads')
    .select('id')
    .eq('parent_phone', parsed.phone)
    .not('status', 'in', '(joined,lost)')
    .gte('created_at', since)
    .limit(1)
    .maybeSingle()
  if (findError) {
    if (missingSchema(findError)) return NextResponse.json({ error: 'Enquiries are not open yet. Please call us instead.' }, { status: 503 })
    return NextResponse.json({ error: 'Could not save your enquiry. Please try again.' }, { status: 500 })
  }
  if (existing) {
    await db.from('lead_activities').insert({ lead_id: existing.id, kind: 'note', note: `Enquired again via the website${parsed.notes ? `: ${parsed.notes}` : ''}`.slice(0, 1000) })
    return NextResponse.json({ success: true })
  }

  const { data: lead, error } = await db
    .from('leads')
    .insert({
      name: parsed.name,
      parent_name: parsed.parentName,
      parent_phone: parsed.phone,
      standard: parsed.standard,
      board: parsed.board,
      subjects: parsed.subjects,
      area: parsed.area,
      notes: parsed.notes,
      source: parsed.referralCode ? 'referral' : 'website',
      referral_code: parsed.referralCode,
      status: 'new',
      next_follow_up_at: new Date().toISOString(),
    })
    .select('id')
    .single()
  if (error) return NextResponse.json({ error: 'Could not save your enquiry. Please try again.' }, { status: 500 })
  await db.from('lead_activities').insert({ lead_id: lead.id, kind: 'created', note: 'Enquiry from the website form', to_status: 'new' })

  const { data: admins } = await db.from('profiles').select('id').eq('role', 'admin').eq('is_active', true).limit(50)
  try {
    await notifyUsers(
      db,
      ((admins ?? []) as Array<{ id: string }>).map((a) => a.id),
      {
        title: 'New admission enquiry',
        message: `${parsed.name}${parsed.standard ? ` (${parsed.standard})` : ''} · ${parsed.parentName ?? 'Parent'} ${parsed.phone}${parsed.referralCode ? ` · referral ${parsed.referralCode}` : ''}`,
        type: 'system',
        link: '/admin/admissions',
        priority: 'high',
      }
    )
  } catch (e) {
    console.error('[enquire] admin notify failed:', e instanceof Error ? e.message : e)
  }
  return NextResponse.json({ success: true })
}
