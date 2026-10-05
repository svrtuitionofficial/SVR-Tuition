import { NextRequest, NextResponse } from 'next/server'
import { handleFileTokenRequest } from '@/lib/file-token-access'
import { getRateLimitIdentity, getRetryAfterSeconds, ratelimit } from '@/lib/rate-limit'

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

    return await handleFileTokenRequest(request, 'download')
  } catch (error) {
    console.error('File download error:', error)
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    )
  }
}
