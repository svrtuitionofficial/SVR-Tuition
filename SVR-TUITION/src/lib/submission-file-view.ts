import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { extractDriveFileId } from '@/lib/google-drive'
import { generateFileAccessToken } from '@/lib/secure-file-access'
import type { UserRole } from '@/types/database'

export type FileAccessMode = 'view' | 'download'

const SUPABASE_STORAGE_MARKER = '/storage/v1/object/'
const STORAGE_OBJECT_RE = /\/storage\/v1\/object\/(?:public|authenticated|sign)\/([^/?]+)\/([^?]+)/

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
  const tokenObject = value as { f?: unknown; fileId?: unknown; payload?: unknown }
  return (
    getStringValue(tokenObject.f) ||
    getStringValue(tokenObject.fileId) ||
    getFileIdFromDecodedToken(tokenObject.payload)
  )
}

function extractFileIdFromLegacyToken(token: string): string | null {
  const tokenCandidates = [token]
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

export function extractLegacyStorageReference(fileUrl: string): { bucket: string; path: string } | null {
  const match = fileUrl.match(STORAGE_OBJECT_RE)
  if (!match?.[1] || !match[2]) return null
  try {
    return { bucket: match[1], path: decodeURIComponent(match[2]) }
  } catch {
    return { bucket: match[1], path: match[2] }
  }
}

function toAbsoluteUrl(target: string, request: NextRequest): string {
  if (target.startsWith('http://') || target.startsWith('https://')) {
    return target
  }
  return new URL(target, request.url).toString()
}

export function getAccessMode(request: NextRequest): FileAccessMode {
  return new URL(request.url).searchParams.get('mode') === 'download' ? 'download' : 'view'
}

export function isCorrectedKind(request: NextRequest): boolean {
  return new URL(request.url).searchParams.get('kind') === 'corrected'
}

/**
 * Resolve a stored submission or corrected file URL (Drive, `/api/files/*` token, or
 * Supabase Storage object) into an authorized redirect response for view/download.
 */
export async function resolveSubmissionFileResponse(
  request: NextRequest,
  opts: {
    storedUrl: string
    mode: FileAccessMode
    userId: string
    userRole: UserRole
    downloadName?: string | null
  }
): Promise<NextResponse> {
  const { storedUrl, mode, userId, userRole, downloadName } = opts
  const trimmed = storedUrl.trim()

  const legacyToken = getTokenFromStoredUrl(trimmed)
  if (legacyToken) {
    const fileId = extractFileIdFromLegacyToken(legacyToken)
    if (fileId) {
      const refreshedToken = generateFileAccessToken(fileId, userId, userRole, mode)
      return NextResponse.redirect(
        new URL(`/api/files/${mode}?token=${encodeURIComponent(refreshedToken)}`, request.url)
      )
    }
    return NextResponse.redirect(toAbsoluteUrl(trimmed, request))
  }

  const driveFileId = extractDriveFileId(trimmed)
  if (driveFileId) {
    const target =
      mode === 'download'
        ? `https://drive.google.com/uc?export=download&id=${driveFileId}`
        : `https://drive.google.com/file/d/${driveFileId}/preview`
    return NextResponse.redirect(target)
  }

  if (trimmed.includes(SUPABASE_STORAGE_MARKER)) {
    const storageRef = extractLegacyStorageReference(trimmed)
    if (!storageRef) {
      return NextResponse.json({ error: 'Invalid storage URL' }, { status: 404 })
    }

    const adminClient = createAdminClient()
    if (!adminClient) {
      return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
    }

    const signOpts = mode === 'download' ? { download: downloadName || true } : undefined
    const { data: signedData, error: signedError } = await adminClient.storage
      .from(storageRef.bucket)
      .createSignedUrl(storageRef.path, 60 * 15, signOpts)

    if (signedError || !signedData?.signedUrl) {
      return NextResponse.json(
        { error: signedError?.message || 'Failed to resolve submission file' },
        { status: 404 }
      )
    }

    return NextResponse.redirect(signedData.signedUrl)
  }

  return NextResponse.redirect(toAbsoluteUrl(trimmed, request))
}
