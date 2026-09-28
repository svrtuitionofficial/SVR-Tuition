import type { NextRequest } from 'next/server'

/** Vercel cron (Bearer CRON_SECRET) or a manual call with x-cron-secret; open locally when no secret is set. */
export function isAuthorizedCronRequest(request: NextRequest): boolean {
  const secret = process.env.CRON_SECRET
  if (!secret) return process.env.NODE_ENV !== 'production'
  const authorizationHeader = request.headers.get('authorization')
  const bearerToken = authorizationHeader?.startsWith('Bearer ') ? authorizationHeader.slice('Bearer '.length) : null
  return bearerToken === secret || request.headers.get('x-cron-secret') === secret
}
