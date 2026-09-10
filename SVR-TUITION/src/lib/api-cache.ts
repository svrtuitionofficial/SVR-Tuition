import { NextResponse } from 'next/server'

/**
 * Adds stale-while-revalidate cache headers for **public** data only.
 * Public data can be served from shared CDN caches and service worker caches.
 *
 * For user-specific (authenticated) responses, use `addPrivateCacheHeaders`
 * instead so that intermediate caches never serve another user's data.
 */
export function addSwrCacheHeaders<T>(response: NextResponse<T>, swrSeconds = 60): NextResponse<T> {
  response.headers.set('Cache-Control', `public, max-age=0, stale-while-revalidate=${swrSeconds}`)
  response.headers.set('x-sw-cache', 'public-swr')
  return response
}

/**
 * Adds cache headers appropriate for **user-specific** (authenticated) data.
 *
 * - `private`  → prevents shared/CDN caches from storing the response.
 * - `no-store` → prevents the browser HTTP cache from persisting the response.
 * - The `x-sw-cache: private-no-store` tag tells the service worker to always
 *   fetch from the network rather than serving a potentially stale cached copy.
 *
 * This prevents stale-data loops where an old cached response is returned
 * after a mutation (e.g. marking a notification as read) and the UI never
 * reflects the change.
 */
export function addPrivateCacheHeaders<T>(response: NextResponse<T>): NextResponse<T> {
  response.headers.set('Cache-Control', 'private, no-store, max-age=0')
  response.headers.set('x-sw-cache', 'private-no-store')
  return response
}
