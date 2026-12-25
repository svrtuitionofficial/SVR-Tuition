import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { isAuthorizedCronRequest } from '@/lib/cron-auth'
import { runDailyReminders } from '@/lib/daily-reminders'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * Homework Due Today Cron Job, 8:00 AM IST (02:30 UTC, vercel.json "30 2 * * *"):
 * reminds students who have not yet submitted homework due today.
 */
export async function GET(request: NextRequest) {
  if (!isAuthorizedCronRequest(request)) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  const adminClient = createAdminClient()
  if (!adminClient) return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  try {
    return NextResponse.json(await runDailyReminders(adminClient, 'morning', maxDuration))
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    console.error('Homework due today cron error:', message)
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
