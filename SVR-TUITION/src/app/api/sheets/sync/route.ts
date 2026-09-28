import { NextRequest, NextResponse } from 'next/server'
import { runSync } from '@/lib/sheets-sync'
import { isGoogleConfigured } from '@/lib/google-auth'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit'

export const maxDuration = 60

export async function POST(request: NextRequest): Promise<NextResponse> {
  // Verify admin authentication
  const supabase = await createClient()
  if (!supabase) {
    return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  }
  const { data: { user } } = await supabase.auth.getUser()

  if (!user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profile?.role !== 'admin') {
    return NextResponse.json({ error: 'Forbidden — admin only' }, { status: 403 })
  }

  if (!isGoogleConfigured()) {
    return NextResponse.json(
      { error: 'Google credentials not configured. See /admin/sheets for setup instructions.' },
      { status: 503 }
    )
  }

  // Full exports hit the Sheets API quota: at most 20 per admin per hour across all instances (fails open).
  const limited = await dbRateLimit(createAdminClient(), `sheets-sync:${user.id}`, 20, 3600)
  if (!limited.success) return tooManyRequests(limited, 'Too many Sheets exports this hour. Please try again later.') as NextResponse

  const body = await request.json().catch(() => ({}))
  const syncType = body.type ?? 'all'

  const validTypes = ['all', 'students', 'tutors', 'batches', 'attendance', 'payments', 'marks', 'homework', 'dashboard']
  if (!validTypes.includes(syncType)) {
    return NextResponse.json({ error: `Invalid sync type. Must be one of: ${validTypes.join(', ')}` }, { status: 400 })
  }

  const results = await runSync(syncType)
  const hasErrors = results.some((r) => !r.success)

  return NextResponse.json(
    {
      success: !hasErrors,
      results,
      syncedAt: new Date().toISOString(),
    },
    { status: hasErrors ? 207 : 200 }
  )
}
