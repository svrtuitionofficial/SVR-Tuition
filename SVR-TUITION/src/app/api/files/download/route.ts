import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { verifyFileAccessToken } from '@/lib/secure-file-access'
import { getRateLimitIdentity, getRetryAfterSeconds, ratelimit } from '@/lib/rate-limit'

function isLegacyDriveId(id: string): boolean {
  return /^[a-zA-Z0-9_-]{20,}$/.test(id)
}

/**
 * Secure file download endpoint
 * Only allows downloads for users with proper role permissions
 * Rate limited to prevent abuse
 */
export async function GET(request: NextRequest) {
  try {
    // Rate limiting for downloads
    const clientId = getRateLimitIdentity(request) // per session: a centre shares one IP
    const rateLimitResult = await ratelimit.upload(clientId) // Using upload limits for downloads too
    
    if (!rateLimitResult.success) {
      return NextResponse.json(
        { error: 'Too many download requests. Please try again later.' },
        { status: 429, headers: { 'Retry-After': String(getRetryAfterSeconds(rateLimitResult.reset)) } }
      )
    }

    const { searchParams } = new URL(request.url)
    const token = searchParams.get('token')

    if (!token) {
      return NextResponse.json(
        { error: 'Missing access token' },
        { status: 400 }
      )
    }

    // Verify the token
    const tokenData = verifyFileAccessToken(token)
    
    if (!tokenData) {
      return NextResponse.json(
        { error: 'Invalid or expired token' },
        { status: 401 }
      )
    }

    // Verify user is still authenticated
    const supabase = await createClient()
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      )
    }
    const {
      data: { user },
    } = await supabase.auth.getUser()

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      )
    }

    // Verify the token belongs to this user
    if (tokenData.userId !== user.id) {
      return NextResponse.json(
        { error: 'Token does not match user' },
        { status: 403 }
      )
    }

    // Verify token type
    if (tokenData.type !== 'download') {
      return NextResponse.json(
        { error: 'Invalid token type for download' },
        { status: 403 }
      )
    }

    // Get user's role
    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single()

    const userRole = profile?.role || 'student'

    // Primary path: token references a file record ID.
    const { data: fileRecord } = await supabase
      .from('files')
      .select('*')
      .eq('id', tokenData.fileId)
      .maybeSingle()

    let targetUrl: string | null = null
    let fileIdToLog: string | null = null

    if (fileRecord) {
      const downloadPermissions: Record<string, string[]> = {
        test_paper: ['tutor', 'admin'],
        question_paper: ['tutor', 'admin'],
        answer_script: ['tutor', 'admin'],
        homework: ['tutor', 'admin', 'student'],
        material: ['tutor', 'admin', 'student'],
        certificate: ['tutor', 'admin', 'student', 'parent'],
      }

      let allowedRoles = downloadPermissions[fileRecord.category] || ['admin']

      // Students can re-download their own submissions.
      if (
        fileRecord.category === 'answer_script' &&
        userRole === 'student' &&
        fileRecord.uploaded_by === user.id
      ) {
        allowedRoles = [...new Set([...allowedRoles, 'student'])]
      }

      if (!allowedRoles.includes(userRole)) {
        await supabase.from('file_access_logs').insert({
          file_id: fileRecord.id,
          user_id: user.id,
          action: 'download_denied',
          ip_address: request.headers.get('x-forwarded-for') || 'unknown',
          user_agent: request.headers.get('user-agent') || 'unknown',
          details: `Role ${userRole} not allowed for ${fileRecord.category}`,
        })

        return NextResponse.json(
          { error: 'You do not have permission to download this file' },
          { status: 403 }
        )
      }

      if (fileRecord.drive_file_id) {
        targetUrl = `https://drive.google.com/uc?export=download&id=${fileRecord.drive_file_id}`
      } else if (fileRecord.url) {
        // Support legacy Supabase storage for backward compatibility
        // New assessments should use Google Drive, but existing ones continue to work
        targetUrl = fileRecord.url
      }

      fileIdToLog = fileRecord.id
    } else if (isLegacyDriveId(tokenData.fileId)) {
      // Backward compatibility for old tokens that stored raw Drive file IDs.
      targetUrl = `https://drive.google.com/uc?export=download&id=${tokenData.fileId}`
    }

    if (!targetUrl) {
      return NextResponse.json(
        { error: 'File not found' },
        { status: 404 }
      )
    }

    if (fileIdToLog) {
      await supabase.from('file_access_logs').insert({
        file_id: fileIdToLog,
        user_id: user.id,
        action: 'download',
        ip_address: request.headers.get('x-forwarded-for') || 'unknown',
        user_agent: request.headers.get('user-agent') || 'unknown',
      })
    }

    return NextResponse.redirect(targetUrl)

  } catch (error) {
    console.error('File download error:', error)
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    )
  }
}
