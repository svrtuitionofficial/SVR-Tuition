import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { verifyFileAccessToken } from '@/lib/secure-file-access'

function isLegacyDriveId(id: string): boolean {
  return /^[a-zA-Z0-9_-]{20,}$/.test(id)
}

/**
 * Secure file view endpoint
 * Validates token and proxies file from Google Drive
 * This hides the actual Drive URL from students
 */
export async function GET(request: NextRequest) {
  try {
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
    if (tokenData.type !== 'view') {
      return NextResponse.json(
        { error: 'Invalid token type for viewing' },
        { status: 403 }
      )
    }

    // Primary path: token references a file record ID.
    const { data: fileRecord } = await supabase
      .from('files')
      .select('*')
      .eq('id', tokenData.fileId)
      .maybeSingle()

    let targetUrl: string | null = null
    let fileIdToLog: string | null = null

    if (fileRecord?.drive_file_id) {
      targetUrl = `https://drive.google.com/file/d/${fileRecord.drive_file_id}/preview`
      fileIdToLog = fileRecord.id
    } else if (fileRecord?.url) {
      // Support legacy Supabase storage for backward compatibility
      // New assessments should use Google Drive, but existing ones continue to work
      targetUrl = fileRecord.url
      fileIdToLog = fileRecord.id
    } else if (isLegacyDriveId(tokenData.fileId)) {
      // Backward compatibility for old tokens that stored raw Drive file IDs.
      targetUrl = `https://drive.google.com/file/d/${tokenData.fileId}/preview`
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
        action: 'view',
        ip_address: request.headers.get('x-forwarded-for') || 'unknown',
        user_agent: request.headers.get('user-agent') || 'unknown',
      })
    }

    return NextResponse.redirect(targetUrl)

  } catch (error) {
    console.error('File view error:', error)
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    )
  }
}
