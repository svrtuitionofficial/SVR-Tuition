import { createClient as createServerClient } from '@/lib/supabase/server'
import { NextResponse } from 'next/server'
import { runPaymentReminderDispatch } from '@/lib/payment-reminders'
import { deadlineFor } from '@/lib/cron'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

async function requireAdmin() {
  const supabase = await createServerClient()
  if (!supabase) {
    return { error: NextResponse.json({ error: 'Service unavailable' }, { status: 503 }) }
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) {
    return { error: NextResponse.json({ error: 'Unauthorized' }, { status: 401 }) }
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profile?.role !== 'admin') {
    return { error: NextResponse.json({ error: 'Forbidden' }, { status: 403 }) }
  }

  return { user }
}

export async function POST() {
  const started = Date.now()
  try {
    const adminCheck = await requireAdmin()
    if (adminCheck.error) return adminCheck.error

    const result = await runPaymentReminderDispatch({ force: true, deadlineAt: deadlineFor(started, maxDuration) })

    return NextResponse.json({
      ...result,
      triggeredManually: true,
    })
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
