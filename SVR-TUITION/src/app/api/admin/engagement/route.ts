import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { runFeeDunning, runWeeklyDigest } from '@/lib/engagement-jobs'
import { deadlineFor } from '@/lib/cron'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/** Admin "Run now" for the scheduled engagement jobs. Body: { job: 'dunning' | 'digest' } */
export async function POST(request: NextRequest) {
  const deadlineAt = deadlineFor(Date.now(), maxDuration)
  try {
    const supabase = await createServerClient()
    if (!supabase) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    const { data: { user } } = await supabase.auth.getUser()
    if (!user) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    const { data: profile } = await supabase.from('profiles').select('role').eq('id', user.id).single()
    if (profile?.role !== 'admin') return NextResponse.json({ error: 'Forbidden' }, { status: 403 })

    const { job } = (await request.json().catch(() => ({}))) as { job?: string }
    if (job === 'dunning') return NextResponse.json(await runFeeDunning({ manual: true, deadlineAt }))
    if (job === 'digest') return NextResponse.json(await runWeeklyDigest({ deadlineAt }))
    return NextResponse.json({ error: "job must be 'dunning' or 'digest'" }, { status: 400 })
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
