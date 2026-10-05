import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { isAuthorizedCronRequest } from '@/lib/cron-auth'
import { acquireCronLock } from '@/lib/cron'
import { istDate, runDriveBackup } from '@/lib/admin-control/backup'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * Daily backup cron, 3:00 AM IST (21:30 UTC, vercel.json "30 21 * * *"): key tables → Google Drive
 * "SVR Backups/YYYY-MM-DD" (private), keeping the last 14 days. One run per IST day (cron lock).
 */
export async function GET(request: NextRequest) {
  if (!isAuthorizedCronRequest(request)) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  const db = createAdminClient()
  if (!db) return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  const day = istDate()
  const lock = await acquireCronLock(db, 'daily-backup', day, maxDuration + 30)
  if (!lock) return NextResponse.json({ success: true, skipped: 'Another backup run is in progress' })
  try {
    const r = await runDriveBackup(db, { trigger: 'cron', deadline: Date.now() + (maxDuration - 15) * 1000 })
    const summary = { success: true, day, rows: r.rows, sizeBytes: r.sizeBytes, truncated: r.truncated, pruned: r.pruned, folderUrl: r.folderUrl }
    await lock.release(summary)
    return NextResponse.json(summary)
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Backup failed'
    console.error('[cron:daily-backup] failed:', message)
    await lock.release({ success: false, error: message })
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
