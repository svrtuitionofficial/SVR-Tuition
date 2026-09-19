/**
 * Only absolute http(s) URLs may reach a WebView / the in-app browser. Anything else (null, empty, malformed,
 * relative, file:, content:, intent:, javascript:, data:) returns null so callers fail gracefully.
 */
export function safeWebUrl(value: unknown): string | null {
  if (typeof value !== 'string' || !value.trim()) return null
  try {
    const u = new URL(value.trim())
    return (u.protocol === 'https:' || u.protocol === 'http:') && u.hostname ? u.toString() : null
  } catch {
    return null
  }
}
