import { NextRequest, NextResponse } from 'next/server'
import { handleFileTokenRequest } from '@/lib/file-token-access'

/**
 * Secure file view endpoint
 * Validates token and redirects to the file in Google Drive / Storage
 * This hides the actual Drive URL from students
 */
export async function GET(request: NextRequest) {
  try {
    return await handleFileTokenRequest(request, 'view')
  } catch (error) {
    console.error('File view error:', error)
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    )
  }
}
