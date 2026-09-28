import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { isAuthorizedCronRequest } from '@/lib/cron-auth'
import { runDailyReminders } from '@/lib/daily-reminders'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * Daily Reminders Cron Job, 7:00 PM IST (13:30 UTC, vercel.json "30 13 * * *"): homework due tomorrow that the
 * student has not submitted yet, and tomorrow's tests. The 8:00 AM "due today" run is /api/cron/homework-due-today.
 */
export async function GET(request: NextRequest) {
  if (!isAuthorizedCronRequest(request)) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  const adminClient = createAdminClient()
  if (!adminClient) return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  try {
    return NextResponse.json(await runDailyReminders(adminClient, 'evening', maxDuration))
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    console.error('Daily reminders cron error:', message)
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
