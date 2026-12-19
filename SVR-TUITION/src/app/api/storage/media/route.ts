import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { viewerCanReadStoredRef } from '@/lib/file-token-access'

const ALLOWED_PRIVATE_BUCKETS = new Set([
  'chat-attachments',
  'homework',
  'payment-proofs',
  'test-papers',
  'test-submissions',
])

const CHAT_MEDIA_COLUMNS: Array<[table: string, column: string]> = [
  ['messages', 'attachment_url'],
  ['doubts', 'attachment_url'],
  ['doubt_replies', 'attachment_url'],
]

function sanitizeObjectPath(raw: string): string | null {
  const cleaned = raw.trim().replace(/^\/+/, '')
  if (!cleaned || cleaned.includes('..') || cleaned.includes('\\') || cleaned.includes('\0')) {
    return null
  }
  return cleaned
}

/**
 * GET /api/storage/media?bucket=<bucket>&path=<objectPath>[&download=1][&name=<fileName>]
 * Safely serves files stored in private Supabase Storage buckets (including legacy
 * `public/...` URLs pointing at private buckets) after checking viewer RLS.
 */
export async function GET(request: NextRequest) {
  const params = request.nextUrl.searchParams
  const bucket = (params.get('bucket') || '').trim()
  const objectPath = sanitizeObjectPath(params.get('path') || '')

  if (!ALLOWED_PRIVATE_BUCKETS.has(bucket) || !objectPath) {
    return NextResponse.json({ error: 'Invalid storage object reference' }, { status: 400 })
  }

  const supabase = await createClient()
  if (!supabase) {
    return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()
  if (!user) {
    return NextResponse.json({ error: 'Authentication required' }, { status: 401 })
  }

  const download = params.get('download') === '1' || params.get('mode') === 'download'
  const downloadName = params.get('name')?.trim() || undefined
  const signOpts = download ? { download: downloadName || true } : undefined

  // 1. Prefer signing directly with the viewer's own session (Storage RLS decides access).
  const { data: userSigned } = await supabase.storage
    .from(bucket)
    .createSignedUrl(objectPath, 60 * 5, signOpts)
  if (userSigned?.signedUrl) {
    return NextResponse.redirect(userSigned.signedUrl, {
      headers: { 'Cache-Control': 'private, max-age=240' },
    })
  }

  // 2. For chat / Doubt Desk attachments, also authorize via table RLS (covers participants
  //    whose Storage folder prefix belongs to the other party or legacy `doubts/` paths).
  const canReadRow = await viewerCanReadStoredRef(supabase, objectPath, CHAT_MEDIA_COLUMNS)
  if (!canReadRow) {
    return NextResponse.json({ error: 'You do not have permission to access this file' }, { status: 403 })
  }

  const admin = createAdminClient()
  if (!admin) {
    return NextResponse.json({ error: 'Storage signing unavailable' }, { status: 503 })
  }

  const { data: adminSigned, error } = await admin.storage
    .from(bucket)
    .createSignedUrl(objectPath, 60 * 5, signOpts)
  if (error || !adminSigned?.signedUrl) {
    return NextResponse.json({ error: 'File not found in storage' }, { status: 404 })
  }

  return NextResponse.redirect(adminSigned.signedUrl, {
    headers: { 'Cache-Control': 'private, max-age=240' },
  })
}
