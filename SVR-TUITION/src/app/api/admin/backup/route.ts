import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit'
import { requireFullAdmin, type AnyDb } from '@/lib/admin-control/auth'
import { buildDownload, runDriveBackup } from '@/lib/admin-control/backup'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

const deadline = () => Date.now() + (maxDuration - 15) * 1000

/**
 * POST /api/admin/backup — owner only: exports the key tables (one JSON per table, zipped) to Google Drive
 * "SVR Backups/YYYY-MM-DD" (private), prunes folders older than 14 days, returns the Drive links.
 * GET /api/admin/backup?download=1 — owner only: the same zip streamed back as a download (nothing uploaded).
 */
export async function POST() {
  const viewer = await requireFullAdmin()
  if (viewer instanceof NextResponse) return viewer
  const db = createAdminClient() as AnyDb
  if (!db) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  const limit = await dbRateLimit(db, `backup:${viewer.userId}`, 6, 3600)
  if (!limit.success) return tooManyRequests(limit, 'Too many backups this hour. Please try again later.')
  try {
    const r = await runDriveBackup(db, { trigger: 'manual', userId: viewer.userId, deadline: deadline() })
    return NextResponse.json(
      { success: true, folderUrl: r.folderUrl, fileUrl: r.fileUrl, sizeBytes: r.sizeBytes, rows: r.rows, counts: r.counts, truncated: r.truncated, pruned: r.pruned },
      { headers: { 'Cache-Control': 'private, no-store' } }
    )
  } catch (error) {
    console.error('[backup] manual backup failed:', error)
    return NextResponse.json({ error: error instanceof Error ? error.message : 'Backup failed' }, { status: 500 })
  }
}

export async function GET(request: NextRequest) {
  if (request.nextUrl.searchParams.get('download') !== '1') return NextResponse.json({ error: 'Add ?download=1' }, { status: 400 })
  const viewer = await requireFullAdmin()
  if (viewer instanceof NextResponse) return viewer
  const db = createAdminClient() as AnyDb
  if (!db) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  const limit = await dbRateLimit(db, `backup-download:${viewer.userId}`, 10, 3600)
  if (!limit.success) return tooManyRequests(limit, 'Too many downloads this hour. Please try again later.')
  try {
    const { zip, name } = await buildDownload(db, viewer.userId, deadline())
    const body = new Uint8Array(zip.buffer, zip.byteOffset, zip.byteLength) as unknown as BodyInit
    return new NextResponse(body, {
      headers: {
        'Content-Type': 'application/zip',
        'Content-Disposition': `attachment; filename="${name}"`,
        'Content-Length': String(zip.length),
        'Cache-Control': 'private, no-store',
      },
    })
  } catch (error) {
    console.error('[backup] download failed:', error)
    return NextResponse.json({ error: error instanceof Error ? error.message : 'Export failed' }, { status: 500 })
  }
}
