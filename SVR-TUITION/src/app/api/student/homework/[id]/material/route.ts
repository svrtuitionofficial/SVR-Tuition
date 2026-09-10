import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeUUID } from '@/lib/sanitize'

type LegacyStorageRef = {
  bucket: string
  path: string
}

function extractDriveFileId(url: string): string | null {
  const filePathMatch = url.match(/\/file\/d\/([a-zA-Z0-9_-]+)/)
  if (filePathMatch?.[1]) return filePathMatch[1]

  try {
    const parsed = new URL(url)
    const directId = parsed.searchParams.get('id')
    if (directId) return directId

    const docPathMatch = parsed.pathname.match(/\/(?:document|spreadsheets|presentation)\/d\/([a-zA-Z0-9_-]+)/)
    if (docPathMatch?.[1]) return docPathMatch[1]
  } catch {
    return null
  }

  return null
}

function extractLegacyStorageReference(fileUrl: string): LegacyStorageRef | null {
  const publicMarker = '/storage/v1/object/public/'
  const signMarker = '/storage/v1/object/sign/'

  const marker = fileUrl.includes(publicMarker)
    ? publicMarker
    : fileUrl.includes(signMarker)
      ? signMarker
      : null

  if (!marker) return null

  const markerIndex = fileUrl.indexOf(marker)
  if (markerIndex === -1) return null

  const remainder = fileUrl.slice(markerIndex + marker.length)
  if (!remainder) return null

  const slashIndex = remainder.indexOf('/')
  if (slashIndex === -1) return null

  const bucket = remainder.slice(0, slashIndex)
  const encodedPath = remainder.slice(slashIndex + 1).split('?')[0]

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

function getLegacyBucketCandidates(bucket: string): string[] {
  const candidates = [bucket]

  if (bucket === 'homework') {
    candidates.push('homework-attachments')
  }

  if (bucket === 'homework-attachments') {
    candidates.push('homework')
  }

  return [...new Set(candidates)]
}

export async function GET(
  request: NextRequest,
  { params }: { params: Promise<{ id: string }> }
) {
  const resolvedParams = await params
  const homeworkId = sanitizeUUID(resolvedParams.id)
  if (!homeworkId) {
    return NextResponse.json({ error: 'Invalid homework id' }, { status: 400 })
  }

  const supabase = await createServerClient()
  if (!supabase) {
    return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (!profile || !['student', 'admin'].includes(profile.role)) {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  }

  const { data: homework, error: homeworkError } = await supabase
    .from('homework')
    .select('id, batch_id, student_id, file_url')
    .eq('id', homeworkId)
    .single()

  if (homeworkError || !homework) {
    return NextResponse.json({ error: 'Homework not found' }, { status: 404 })
  }

  if (profile.role === 'student') {
    if (homework.student_id && homework.student_id !== user.id) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    if (!homework.student_id) {
      const { data: enrollment } = await supabase
        .from('enrollments')
        .select('id')
        .eq('student_id', user.id)
        .eq('batch_id', homework.batch_id)
        .eq('is_active', true)
        .maybeSingle()

      if (!enrollment) {
        return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
      }
    }

  }

  if (!homework.file_url) {
    return NextResponse.json({ error: 'No assignment material attached' }, { status: 404 })
  }

  const fileUrl = homework.file_url.trim()
  if (!fileUrl) {
    return NextResponse.json({ error: 'No assignment material attached' }, { status: 404 })
  }

  if (fileUrl.includes('/api/files/view?token=') || fileUrl.includes('/api/drive/view?token=')) {
    const normalizedUrl = fileUrl.startsWith('/') ? new URL(fileUrl, request.url).toString() : fileUrl
    return NextResponse.redirect(normalizedUrl)
  }

  const legacyRef = extractLegacyStorageReference(fileUrl)
  if (legacyRef) {
    const adminClient = createAdminClient()
    if (!adminClient) {
      return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
    }

    const bucketsToTry = getLegacyBucketCandidates(legacyRef.bucket)

    for (const bucket of bucketsToTry) {
      const { data: signedData, error: signedError } = await adminClient
        .storage
        .from(bucket)
        .createSignedUrl(legacyRef.path, 60 * 15)

      if (!signedError && signedData?.signedUrl) {
        return NextResponse.redirect(signedData.signedUrl)
      }

      const lowerMessage = (signedError?.message || '').toLowerCase()
      const canTryNextBucket =
        lowerMessage.includes('bucket not found') ||
        lowerMessage.includes('not found')

      if (!canTryNextBucket) {
        return NextResponse.json(
          { error: signedError?.message || 'Failed to resolve legacy file' },
          { status: 404 }
        )
      }
    }

    return NextResponse.json({ error: 'Failed to resolve legacy file' }, { status: 404 })
  }

  const driveFileId = extractDriveFileId(fileUrl)
  if (driveFileId) {
    return NextResponse.redirect(`https://drive.google.com/file/d/${driveFileId}/preview`)
  }

  return NextResponse.redirect(fileUrl)
}
