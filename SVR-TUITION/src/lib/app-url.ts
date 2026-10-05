/**
 * The public origin of the app, for links that leave the server (WhatsApp, email, push, PDFs).
 *
 * NEXT_PUBLIC_APP_URL wins when it is a real public URL. A localhost value (copied from .env.local into the
 * Vercel dashboard) is ignored in production: it made every shared report-card / fee link open "localhost".
 * Then Vercel's own production domain, then the request's origin, then the known production domain.
 */
const FALLBACK = 'https://svr-tuition.vercel.app'

const isLocal = (url: string) => /^https?:\/\/(localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\])(:\d+)?(\/|$)/i.test(url)
const clean = (url: string) => url.trim().replace(/\/+$/, '')

export function publicAppUrl(requestOrigin?: string | null): string {
  const production = process.env.NODE_ENV === 'production'
  const configured = clean(process.env.NEXT_PUBLIC_APP_URL ?? '')
  if (/^https?:\/\//i.test(configured) && !(production && isLocal(configured))) return configured
  const vercel = clean(process.env.VERCEL_PROJECT_PRODUCTION_URL ?? '')
  if (production && vercel) return /^https?:\/\//i.test(vercel) ? vercel : `https://${vercel}`
  const origin = clean(requestOrigin ?? '')
  if (/^https?:\/\//i.test(origin) && !(production && isLocal(origin))) return origin
  return FALLBACK
}
