import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { extractDriveFileId } from '@/lib/google-drive'
import { generateFileAccessToken } from '@/lib/secure-file-access'
import type { UserRole } from '@/types/database'

type RouteContext = {
  params: Promise<{ id: string }>
}

type AccessMode = 'view' | 'download'

const SUPABASE_STORAGE_MARKER = '/storage/v1/object/'

type LegacyStorageRef = {
  bucket: string
  path: string
}

function getMode(request: NextRequest): AccessMode {
  const mode = new URL(request.url).searchParams.get('mode')
  return mode === 'download' ? 'download' : 'view'
}

function getTokenFromStoredUrl(storedUrl: string): string | null {
  try {
    const parsed = new URL(storedUrl, 'http://localhost')
    const isLegacySecurePath =
      parsed.pathname.startsWith('/api/files/view') ||
      parsed.pathname.startsWith('/api/files/download') ||
      parsed.pathname.startsWith('/api/drive/view') ||
      parsed.pathname.startsWith('/api/drive/download')

    if (!isLegacySecurePath) return null

    return parsed.searchParams.get('token')
  } catch {
    return null
  }
}

function getStringValue(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null
}

function getFileIdFromDecodedToken(value: unknown): string | null {
  if (!value || typeof value !== 'object') return null

  const tokenObject = value as {
    f?: unknown
    fileId?: unknown
    payload?: unknown
  }

  return (
    getStringValue(tokenObject.f) ||
    getStringValue(tokenObject.fileId) ||
    getFileIdFromDecodedToken(tokenObject.payload)
  )
}

function extractFileIdFromLegacyToken(token: string): string | null {
  const tokenCandidates = [token]

  // Some very old records may have JWT-style payloads.
  const jwtParts = token.split('.')
  if (jwtParts.length === 3 && jwtParts[1]) {
    tokenCandidates.push(jwtParts[1])
  }

  for (const candidate of tokenCandidates) {
    for (const encoding of ['base64url', 'base64'] as const) {
      try {
        const decoded = JSON.parse(Buffer.from(candidate, encoding).toString('utf-8'))
        const fileId = getFileIdFromDecodedToken(decoded)
        if (fileId) return fileId
      } catch {
        continue
      }
    }
  }

  return null
}

function buildDriveRedirect(url: string, mode: AccessMode): string | null {
  const fileId = extractDriveFileId(url)
  if (!fileId) return null

  if (mode === 'download') {
    return `https://drive.google.com/uc?export=download&id=${fileId}`
  }

  return `https://drive.google.com/file/d/${fileId}/preview`
}

function extractLegacyStorageReference(fileUrl: string): LegacyStorageRef | null {
  const marker = '/storage/v1/object/public/'
  const markerIndex = fileUrl.indexOf(marker)
  if (markerIndex === -1) return null

  const remainder = fileUrl.slice(markerIndex + marker.length)
  if (!remainder) return null

  const slashIndex = remainder.indexOf('/')
  if (slashIndex === -1) return null

  const bucket = remainder.slice(0, slashIndex)
  const encodedPath = remainder.slice(slashIndex + 1)

  if (!bucket || !encodedPath) return null

  try {
    return {
      bucket,
      path: decodeURIComponent(encodedPath),
    }
  } catch {
    return {
      bucket,
      path: encodedPath,
    }
  }
}

function toAbsoluteUrl(target: string, request: NextRequest): string {
  if (target.startsWith('http://') || target.startsWith('https://')) {
    return target
  }

  return new URL(target, request.url).toString()
}

export async function GET(request: NextRequest, context: RouteContext) {
  const params = await context.params
  const submissionId = params.id

  if (!submissionId) {
    return NextResponse.json({ error: 'Missing test submission id' }, { status: 400 })
  }

  const mode = getMode(request)

  const supabase = await createServerClient()
  if (!supabase) {
    return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) {
    return NextResponse.json({ error: 'Authentication required' }, { status: 401 })
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  const userRole = (profile?.role || 'student') as UserRole

  // RLS protects row access for own submissions/tutor batch/admin paths.
  const { data: submission } = await supabase
    .from('test_submissions')
    .select('id, file_url')
    .eq('id', submissionId)
    .maybeSingle()

  if (!submission?.file_url) {
    return NextResponse.json({ error: 'Test submission file not found' }, { status: 404 })
  }

  const storedUrl = submission.file_url.trim()

  const legacyToken = getTokenFromStoredUrl(storedUrl)
  if (legacyToken) {
    const fileId = extractFileIdFromLegacyToken(legacyToken)
    if (fileId) {
      const refreshedToken = generateFileAccessToken(fileId, user.id, userRole, mode)
      return NextResponse.redirect(
        new URL(`/api/files/${mode}?token=${encodeURIComponent(refreshedToken)}`, request.url)
      )
    }
  }

  const driveRedirect = buildDriveRedirect(storedUrl, mode)
  if (driveRedirect) {
    return NextResponse.redirect(driveRedirect)
  }

  if (storedUrl.includes(SUPABASE_STORAGE_MARKER)) {
    const storageRef = extractLegacyStorageReference(storedUrl)
    if (!storageRef) {
      return NextResponse.json({ error: 'Invalid legacy storage URL' }, { status: 404 })
    }

    const adminClient = createAdminClient()
    if (!adminClient) {
      return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
    }

    const { data: signedData, error: signedError } = await adminClient
      .storage
      .from(storageRef.bucket)
      .createSignedUrl(storageRef.path, 60 * 15)

    if (signedError || !signedData?.signedUrl) {
      return NextResponse.json(
        { error: signedError?.message || 'Failed to resolve legacy test submission file' },
        { status: 404 }
      )
    }

    return NextResponse.redirect(signedData.signedUrl)
  }

  return NextResponse.redirect(toAbsoluteUrl(storedUrl, request))
}
