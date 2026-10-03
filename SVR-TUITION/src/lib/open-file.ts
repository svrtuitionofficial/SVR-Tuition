/**
 * Web counterpart of the Flutter app's `lib/lib/files.dart` (`openFile`) + `lib/lib/safe_url.dart`.
 *
 * Stored file URLs come from tutor uploads (Drive preview links, signed Supabase URLs, or token-gated
 * `/api/files/view?token=...` paths on our own origin). Our own `/api/...` paths are opened as-is: the
 * browser carries the session cookie and the route handler follows the 302 chain, which is exactly what the
 * Flutter client does with a Bearer token. Anything that is not http(s) or an app-relative path
 * (file:, content:, intent:, javascript:, data:) is rejected so it never reaches `window.open`.
 */

/** Absolute http(s) URL or `null`. Mirrors Flutter `safeWebUrl`. */
export function safeWebUrl(value: unknown): string | null {
  if (typeof value !== 'string' || !value.trim()) return null
  let u: URL
  try {
    u = new URL(value.trim())
  } catch {
    return null
  }
  if ((u.protocol !== 'https:' && u.protocol !== 'http:') || !u.host) return null
  return u.toString()
}

/** App-relative API path (`/api/...`) or `null`. */
export function safeApiPath(value: unknown): string | null {
  if (typeof value !== 'string') return null
  const v = value.trim()
  return /^\/api\/[^\s]*$/.test(v) ? v : null
}

/** Resolve a stored file URL/path to something the browser may open, or `null` if it is unsafe. */
export function resolveOpenableUrl(pathOrUrl: unknown): string | null {
  return safeApiPath(pathOrUrl) ?? safeWebUrl(pathOrUrl)
}

/**
 * Open a stored file in a new tab. Throws when the link is invalid or the popup was blocked so callers can
 * surface a toast (Flutter: `toast.error('Could not open file')`).
 */
export function openFileUrl(pathOrUrl: unknown): void {
  const url = resolveOpenableUrl(pathOrUrl)
  if (!url) throw new Error('This link is invalid or unsupported.')
  if (typeof window === 'undefined') return
  const win = window.open(url, '_blank', 'noopener,noreferrer')
  if (!win) {
    // Popup blocked: fall back to a same-tab navigation so the file still opens.
    window.location.assign(url)
  }
}
