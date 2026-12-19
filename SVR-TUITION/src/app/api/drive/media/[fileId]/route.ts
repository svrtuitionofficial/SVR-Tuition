import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { viewerCanReadStoredRef } from '@/lib/file-token-access'
import { streamDriveMediaResponse } from '@/lib/drive-media-response'

const DRIVE_FILE_ID_RE = /^[a-zA-Z0-9_-]{10,}$/
const CHAT_MEDIA_COLUMNS: Array<[table: string, column: string]> = [
  ['messages', 'attachment_url'],
  ['doubts', 'attachment_url'],
  ['doubt_replies', 'attachment_url'],
]

export const maxDuration = 60

type RouteContext = {
  params: Promise<{ fileId: string }>
}

/**
 * GET /api/drive/media/[fileId]
 * Streams a Google Drive chat or Doubt Desk attachment through the app origin
 * with HTTP Range support (`206`) and RLS-based authorization — no `files` table
 * and no expiring tokens required.
 */
export async function GET(request: NextRequest, context: RouteContext) {
  const { fileId } = await context.params
  if (!fileId || !DRIVE_FILE_ID_RE.test(fileId)) {
    return NextResponse.json({ error: 'Invalid file id' }, { status: 400 })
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

  const allowed = await viewerCanReadStoredRef(supabase, fileId, CHAT_MEDIA_COLUMNS)
  if (!allowed) {
    return NextResponse.json({ error: 'You do not have permission to access this file' }, { status: 403 })
  }

  const params = request.nextUrl.searchParams
  const download = params.get('download') === '1' || params.get('mode') === 'download'
  const name = params.get('name')

  return streamDriveMediaResponse(fileId, request, { download, name })
}
