import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { decodeFileAccessToken } from '@/lib/secure-file-access'
import { streamDriveMediaResponse } from '@/lib/drive-media-response'

type ServerClient = NonNullable<Awaited<ReturnType<typeof createClient>>>
type Mode = 'view' | 'download'

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

/** A raw Google Drive file id (old tokens carry these). A UUID is a `files` row id, never a Drive id. */
export function isDriveFileId(id: string): boolean {
  return !UUID_RE.test(id) && /^[a-zA-Z0-9_-]{20,}$/.test(id)
}

export function driveUrl(driveId: string, mode: Mode): string {
  return mode === 'view'
    ? `https://drive.google.com/file/d/${driveId}/preview`
    : `https://drive.google.com/uc?export=download&id=${driveId}`
}

/** Real columns that store `/api/files/*?token=` links (homework material, submissions, proofs, chat ...). */
const STORED_URL_COLUMNS: Array<[table: string, column: string]> = [
  ['homework', 'file_url'],
  ['homework_submissions', 'file_url'],
  ['homework_submissions', 'corrected_file_url'],
  ['test_papers', 'file_url'],
  ['test_submissions', 'file_url'],
  ['test_submissions', 'corrected_file_url'],
  ['batch_materials', 'file_url'],
  ['payments', 'proof_url'],
  ['marks', 'marksheet_url'],
  ['messages', 'attachment_url'],
  ['doubts', 'attachment_url'],
  ['doubt_replies', 'attachment_url'],
]

/**
 * Check whether the signed-in viewer (via RLS on their own client) can read at least one row
 * whose stored file URL column contains `ref` (a signed token or a Google Drive file ID).
 */
export async function viewerCanReadStoredRef(
  supabase: ServerClient,
  ref: string,
  columns: ReadonlyArray<[table: string, column: string]> = STORED_URL_COLUMNS
): Promise<boolean> {
  const db = supabase as any
  const hits = await Promise.all(
    columns.map(async ([table, column]) => {
      try {
        const { data, error } = await db.from(table).select('id').like(column, `%${ref}%`).limit(1)
        return !error && Array.isArray(data) && data.length > 0
      } catch {
        return false
      }
    })
  )
  return hits.some(Boolean)
}

/**
 * Stored links keep the uploader's token, which is bound to the uploader and expires after 30 minutes. Such a
 * token is still honoured when a row the viewer may read (RLS on the viewer's own client decides) stores it.
 * ponytail: leading-wildcard LIKE scans; only runs for expired/foreign tokens. Index or re-mint if it ever shows up.
 */
export async function viewerCanReadStoredToken(supabase: ServerClient, token: string): Promise<boolean> {
  return viewerCanReadStoredRef(supabase, token, STORED_URL_COLUMNS)
}

type FileRecord = { id: string; drive_file_id?: string | null; url?: string | null; category?: string | null; uploaded_by?: string | null }

/** Legacy `files` table (absent on the live project): read it only if it exists. */
async function findFileRecord(supabase: ServerClient, fileId: string): Promise<FileRecord | null> {
  try {
    const { data, error } = await (supabase as any).from('files').select('*').eq('id', fileId).maybeSingle()
    return error ? null : (data as FileRecord | null)
  } catch {
    return null
  }
}

/** Best effort: `file_access_logs` does not exist on the live project. */
async function logFileAccess(supabase: ServerClient, request: NextRequest, row: Record<string, unknown>) {
  try {
    await (supabase as any).from('file_access_logs').insert({
      ...row,
      ip_address: request.headers.get('x-forwarded-for') || 'unknown',
      user_agent: request.headers.get('user-agent') || 'unknown',
    })
  } catch {
    // ignore
  }
}

const DOWNLOAD_ROLES: Record<string, string[]> = {
  test_paper: ['tutor', 'admin'],
  question_paper: ['tutor', 'admin'],
  answer_script: ['tutor', 'admin'],
  corrected_submission: ['tutor', 'admin', 'student'],
  homework: ['tutor', 'admin', 'student'],
  material: ['tutor', 'admin', 'student'],
  certificate: ['tutor', 'admin', 'student', 'parent'],
}

/**
 * `/api/files/view|download?token=`: check the signed token and the signed-in user, then redirect to the
 * Drive / Storage URL behind it.
 */
export async function handleFileTokenRequest(request: NextRequest, mode: Mode): Promise<NextResponse> {
  const token = request.nextUrl.searchParams.get('token')
  if (!token) {
    return NextResponse.json({ error: 'Missing access token' }, { status: 400 })
  }

  const claims = decodeFileAccessToken(token)
  if (!claims) {
    return NextResponse.json({ error: 'Invalid or expired token' }, { status: 401 })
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

  if (claims.type !== mode) {
    return NextResponse.json({ error: `Invalid token type for ${mode === 'view' ? 'viewing' : 'download'}` }, { status: 403 })
  }

  const ownFreshToken = !claims.expired && claims.userId === user.id
  if (!ownFreshToken && !(await viewerCanReadStoredToken(supabase, token))) {
    return claims.expired
      ? NextResponse.json({ error: 'Invalid or expired token' }, { status: 401 })
      : NextResponse.json({ error: 'Token does not match user' }, { status: 403 })
  }

  const fileRecord = UUID_RE.test(claims.fileId) ? await findFileRecord(supabase, claims.fileId) : null

  if (fileRecord) {
    if (mode === 'download') {
      const { data: profile } = await supabase.from('profiles').select('role').eq('id', user.id).single()
      const role = profile?.role || 'student'
      const category = fileRecord.category ?? ''
      const allowed = [...(DOWNLOAD_ROLES[category] || ['admin'])]
      // Students can re-download their own submissions.
      if (category === 'answer_script' && role === 'student' && fileRecord.uploaded_by === user.id) allowed.push('student')
      if (!allowed.includes(role)) {
        await logFileAccess(supabase, request, {
          file_id: fileRecord.id,
          user_id: user.id,
          action: 'download_denied',
          details: `Role ${role} not allowed for ${category}`,
        })
        return NextResponse.json({ error: 'You do not have permission to download this file' }, { status: 403 })
      }
    }

    const target = fileRecord.drive_file_id ? driveUrl(fileRecord.drive_file_id, mode) : fileRecord.url
    if (!target) return NextResponse.json({ error: 'File not found' }, { status: 404 })
    await logFileAccess(supabase, request, { file_id: fileRecord.id, user_id: user.id, action: mode })
    return NextResponse.redirect(target)
  }

  if (isDriveFileId(claims.fileId)) {
    const dest = request.headers.get('sec-fetch-dest')
    if (dest === 'image' || dest === 'audio' || dest === 'video' || request.nextUrl.searchParams.get('media') === '1') {
      return streamDriveMediaResponse(claims.fileId, request, { download: mode === 'download' })
    }
    return NextResponse.redirect(driveUrl(claims.fileId, mode))
  }

  // A `files` row id whose row is gone (the table is not on the live project): nothing left to resolve.
  return NextResponse.json(
    { error: 'This file link is no longer available. Ask your tutor to upload the file again.' },
    { status: 410 }
  )
}
