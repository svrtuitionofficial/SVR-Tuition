import { NextRequest, NextResponse } from 'next/server'
import { createClient as createAdminClient } from '@supabase/supabase-js'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { extractDriveFileId } from '@/lib/google-drive'
import { generateFileAccessToken } from '@/lib/secure-file-access'
import type { Database, UserRole } from '@/types/database'

type RouteContext = {
  params: Promise<{ id: string }>
}

type AccessMode = 'view' | 'download'

type SupabaseStorageReference = {
  bucket: string
  objectPath: string
}

const SUPABASE_STORAGE_MARKER = '/storage/v1/object/'
const AUTO_CREATE_BUCKETS = new Set([
  'test-papers',
  'test-submissions',
  'homework',
  'submissions',
  'chat-attachments',
  'avatars',
  'homework-attachments',
  'homework-submissions',
])

function getMode(request: NextRequest): AccessMode {
  const mode = new URL(request.url).searchParams.get('mode')
  return mode === 'download' ? 'download' : 'view'
}

function getSafeReturnToPath(request: NextRequest): string | null {
  const returnTo = new URL(request.url).searchParams.get('returnTo')
  if (!returnTo) return null

  // Prevent open redirects by only allowing app-relative paths.
  if (!returnTo.startsWith('/') || returnTo.startsWith('//')) {
    return null
  }

  return returnTo
}

function buildErrorResponse(
  request: NextRequest,
  message: string,
  status: number
): NextResponse {
  const returnToPath = getSafeReturnToPath(request)
  if (returnToPath) {
    const redirectUrl = new URL(returnToPath, request.url)
    redirectUrl.searchParams.set('downloadError', message)
    return NextResponse.redirect(redirectUrl)
  }

  return NextResponse.json({ error: message }, { status })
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

function safeDecodePathSegment(segment: string): string {
  try {
    return decodeURIComponent(segment)
  } catch {
    return segment
  }
}

function parseSupabaseStorageReference(rawUrl: string): SupabaseStorageReference | null {
  try {
    const parsed = new URL(rawUrl, 'http://localhost')
    const markerIndex = parsed.pathname.indexOf(SUPABASE_STORAGE_MARKER)

    if (markerIndex === -1) return null

    const trailingPath = parsed.pathname
      .slice(markerIndex + SUPABASE_STORAGE_MARKER.length)
      .split('/')
      .filter(Boolean)

    if (trailingPath.length < 3) return null

    // Supports:
    // /storage/v1/object/public/<bucket>/<path>
    // /storage/v1/object/sign/<bucket>/<path>
    // /storage/v1/object/render/image/public/<bucket>/<path>
    let cursor = 0
    if (trailingPath[cursor] === 'render' && trailingPath[cursor + 1] === 'image') {
      cursor += 2
    }

    const modeSegment = trailingPath[cursor]
    if (!modeSegment || !['public', 'sign', 'authenticated'].includes(modeSegment)) {
      return null
    }

    const bucket = trailingPath[cursor + 1]
    const encodedObjectPath = trailingPath.slice(cursor + 2)
    if (!bucket || encodedObjectPath.length === 0) return null

    const objectPath = encodedObjectPath.map(safeDecodePathSegment).join('/')
    if (!objectPath) return null

    return { bucket, objectPath }
  } catch {
    return null
  }
}

function getStorageAdminClient() {
  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY

  if (!supabaseUrl || !serviceRoleKey) return null

  return createAdminClient<Database>(supabaseUrl, serviceRoleKey)
}

function getErrorMessage(error: unknown): string {
  if (error instanceof Error && error.message) {
    return error.message
  }

  if (typeof error === 'object' && error !== null && 'message' in error) {
    const message = (error as { message?: unknown }).message
    if (typeof message === 'string') return message
  }

  return ''
}

function isBucketMissingError(error: unknown): boolean {
  return getErrorMessage(error).toLowerCase().includes('bucket not found')
}

function isBucketAlreadyExistsError(error: unknown): boolean {
  return getErrorMessage(error).toLowerCase().includes('already exists')
}

async function ensureBucketExists(
  bucket: string,
  adminClient: ReturnType<typeof getStorageAdminClient>
): Promise<boolean> {
  if (!adminClient || !AUTO_CREATE_BUCKETS.has(bucket)) return false

  const { error: getBucketError } = await adminClient.storage.getBucket(bucket)
  if (!getBucketError) return true

  if (!isBucketMissingError(getBucketError)) return false

  const { error: createBucketError } = await adminClient.storage.createBucket(bucket, {
    public: true,
  })

  return !createBucketError || isBucketAlreadyExistsError(createBucketError)
}

async function getSignedLegacyStorageUrl(
  reference: SupabaseStorageReference
): Promise<string | null> {
  const adminClient = getStorageAdminClient()
  if (!adminClient) return null

  const getSignedUrl = async () =>
    adminClient.storage.from(reference.bucket).createSignedUrl(reference.objectPath, 60)

  let { data, error } = await getSignedUrl()

  if (error && isBucketMissingError(error)) {
    const ensured = await ensureBucketExists(reference.bucket, adminClient)
    if (ensured) {
      ;({ data, error } = await getSignedUrl())
    }
  }

  if (error || !data?.signedUrl) {
    return null
  }

  return data.signedUrl
}

function toAbsoluteUrl(target: string, request: NextRequest): string {
  if (target.startsWith('http://') || target.startsWith('https://')) {
    return target
  }

  return new URL(target, request.url).toString()
}

export async function GET(request: NextRequest, context: RouteContext) {
  const params = await Promise.resolve(context.params)
  const paperId = params.id

  if (!paperId) {
    return buildErrorResponse(request, 'Missing test paper id', 400)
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

  // RLS protects row access based on role and assignment.
  const { data: paper } = await supabase
    .from('test_papers')
    .select('id, file_url')
    .eq('id', paperId)
    .maybeSingle()

  if (!paper?.file_url) {
    return buildErrorResponse(request, 'Test paper file not found', 404)
  }

  const storedUrl = paper.file_url.trim()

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

  const storageReference = parseSupabaseStorageReference(storedUrl)
  if (storageReference) {
    const signedUrl = await getSignedLegacyStorageUrl(storageReference)
    if (signedUrl) {
      return NextResponse.redirect(signedUrl)
    }

    return buildErrorResponse(
      request,
      'This test paper points to legacy Supabase storage and could not be fetched. Ask your tutor/admin to re-upload the paper.',
      409
    )
  }

  // Support legacy Supabase storage URLs by redirecting directly
  // New papers should use Google Drive, but this maintains backward compatibility
  return NextResponse.redirect(toAbsoluteUrl(storedUrl, request))
}
