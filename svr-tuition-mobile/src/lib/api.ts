import { ENV } from './env'
import { getAccessToken } from './supabase'

export class ApiError extends Error {
  status: number
  body: unknown
  constructor(status: number, message: string, body?: unknown) {
    super(message)
    this.status = status
    this.body = body
  }
}

export function isNetworkError(err: unknown): boolean {
  if (err instanceof ApiError) return false
  const msg = err instanceof Error ? err.message : String(err)
  return /network request failed|failed to fetch|timeout|abort/i.test(msg)
}

type Options = {
  method?: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE'
  body?: unknown
  formData?: FormData
  headers?: Record<string, string>
  timeoutMs?: number
}

/**
 * Calls the existing Next.js API routes on the deployed backend with the
 * Supabase access token as a Bearer header (replaces browser cookie auth).
 */
export async function api<T = unknown>(path: string, opts: Options = {}): Promise<T> {
  const token = await getAccessToken()
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), opts.timeoutMs ?? 30000)
  const headers: Record<string, string> = { Accept: 'application/json', ...(opts.headers ?? {}) }
  if (token) headers.Authorization = `Bearer ${token}`
  let body: BodyInit | undefined
  if (opts.formData) body = opts.formData
  else if (opts.body !== undefined) {
    headers['Content-Type'] = 'application/json'
    body = JSON.stringify(opts.body)
  }
  try {
    const res = await fetch(`${ENV.apiUrl}${path}`, {
      method: opts.method ?? (body ? 'POST' : 'GET'),
      headers,
      body,
      signal: controller.signal,
    })
    const contentType = res.headers.get('content-type') || ''
    const text = await res.text()

    if (contentType.includes('text/html') || text.trim().startsWith('<!DOCTYPE') || text.trim().startsWith('<html')) {
      throw new ApiError(res.status || 500, 'Received HTML response instead of JSON from API', { htmlPreview: text.slice(0, 120) })
    }

    let json: any = null
    try { json = text ? JSON.parse(text) : null } catch { json = text }
    if (!res.ok) {
      const message = (json && typeof json === 'object' && (json.error || json.message)) || `Request failed (${res.status})`
      throw new ApiError(res.status, String(message), json)
    }
    return json as T
  } finally {
    clearTimeout(timer)
  }
}

/** Check if a URL has the exact same origin as the configured API URL to prevent token leakage */
export function isApiOrigin(targetUrl: string): boolean {
  try {
    const target = new URL(targetUrl).origin.toLowerCase()
    const expected = new URL(ENV.apiUrl).origin.toLowerCase()
    return target === expected
  } catch {
    return false
  }
}

/** Resolve a signed `/api/files/view?token=` style URL to an absolute URL on the backend. */
export function absoluteApiUrl(pathOrUrl: string): string {
  if (/^https?:\/\//i.test(pathOrUrl)) return pathOrUrl
  return `${ENV.apiUrl}${pathOrUrl.startsWith('/') ? '' : '/'}${pathOrUrl}`
}

/**
 * Backend file routes redirect (302) to the real Drive/Storage URL after checking auth.
 * Follow the redirect with our Bearer token and return the final URL to open natively.
 */
export async function resolveFileUrl(pathOrUrl: string): Promise<string> {
  const url = absoluteApiUrl(pathOrUrl)
  if (!isApiOrigin(url)) return url
  const token = await getAccessToken()
  const res = await fetch(url, { method: 'GET', headers: token ? { Authorization: `Bearer ${token}` } : {}, redirect: 'manual' as any })
  const location = res.headers.get('location') || res.headers.get('Location')
  if (location) return location
  // Some runtimes follow redirects automatically; res.url is then the final URL.
  if (res.url && res.url !== url) return res.url
  if (res.ok) return url
  const text = await res.text().catch(() => '')
  let msg = `Unable to open file (${res.status})`
  try { const j = JSON.parse(text); if (j?.error) msg = j.error } catch {}
  throw new ApiError(res.status, msg)
}
