import { NextRequest, NextResponse } from 'next/server'

/**
 * Backward-compatible redirect for old secure URLs.
 * New uploads should use /api/files/download.
 */
export async function GET(request: NextRequest) {
  const { searchParams } = new URL(request.url)
  const token = searchParams.get('token')

  if (!token) {
    return NextResponse.json({ error: 'Missing access token' }, { status: 400 })
  }

  return NextResponse.redirect(new URL(`/api/files/download?token=${encodeURIComponent(token)}`, request.url))
}
