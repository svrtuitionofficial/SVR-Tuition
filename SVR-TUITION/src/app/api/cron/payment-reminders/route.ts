import { NextRequest, NextResponse } from 'next/server'
import { runPaymentReminderDispatch } from '@/lib/payment-reminders'

export const dynamic = 'force-dynamic'

function isAuthorizedCronRequest(request: NextRequest): boolean {
  const secret = process.env.CRON_SECRET

  if (!secret) {
    // Allow local manual testing when CRON_SECRET is not configured.
    return process.env.NODE_ENV !== 'production'
  }

  const authorizationHeader = request.headers.get('authorization')
  const bearerToken = authorizationHeader?.startsWith('Bearer ')
    ? authorizationHeader.slice('Bearer '.length)
    : null

  const alternateSecret = request.headers.get('x-cron-secret')

  return bearerToken === secret || alternateSecret === secret
}

export async function GET(request: NextRequest) {
  try {
    if (!isAuthorizedCronRequest(request)) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const result = await runPaymentReminderDispatch({ force: false })
    return NextResponse.json(result)
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
