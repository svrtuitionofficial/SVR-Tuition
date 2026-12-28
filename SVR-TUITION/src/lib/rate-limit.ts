/**
 * Rate limiting for SVR Tuition (no Redis).
 *
 * - In-memory fixed windows per serverless instance: `ratelimit.*` presets and `apiPolicyFor()`, enforced centrally
 *   for every /api/* request in src/proxy.ts (per signed-in session when a token/cookie is present, else per IP,
 *   plus a generous per-IP ceiling for shared centre Wi-Fi).
 * - `dbRateLimit()`: a cross-instance counter in Postgres (20260930_api_rate_limits.sql) for the few expensive
 *   endpoints. Fails OPEN whenever the table/RPC is missing or the DB errors: a limiter must never take a route down.
 */

interface RateLimitEntry {
  count: number
  resetTime: number
}

export interface RateLimitResult {
  success: boolean
  limit: number
  remaining: number
  reset: number
}

export class RateLimiter {
  private cache: Map<string, RateLimitEntry> = new Map()

  constructor(private readonly maxSize = 20000) {
    if (typeof setInterval !== 'undefined') {
      const timer = setInterval(() => this.cleanup(), 60000)
      ;(timer as { unref?: () => void }).unref?.()
    }
  }

  private cleanup() {
    const now = Date.now()
    for (const [key, entry] of this.cache) {
      if (entry.resetTime < now) this.cache.delete(key)
    }
  }

  limit(key: string, maxRequests: number, windowMs: number, now = Date.now()): RateLimitResult {
    const entry = this.cache.get(key)

    if (!entry || entry.resetTime < now) {
      if (this.cache.size >= this.maxSize) {
        this.cleanup()
        // Still full of live windows: drop the oldest insert (Map keeps insertion order).
        if (this.cache.size >= this.maxSize) {
          const oldest = this.cache.keys().next().value
          if (oldest) this.cache.delete(oldest)
        }
      }
      this.cache.delete(key)
      this.cache.set(key, { count: 1, resetTime: now + windowMs })
      return { success: true, limit: maxRequests, remaining: maxRequests - 1, reset: now + windowMs }
    }

    if (entry.count >= maxRequests) {
      return { success: false, limit: maxRequests, remaining: 0, reset: entry.resetTime }
    }

    entry.count++
    return { success: true, limit: maxRequests, remaining: maxRequests - entry.count, reset: entry.resetTime }
  }
}

export function stableHash(input: string): string {
  let hash = 5381
  for (let i = 0; i < input.length; i++) {
    hash = ((hash << 5) + hash) ^ input.charCodeAt(i)
  }
  return (hash >>> 0).toString(36)
}

const rateLimiter = new RateLimiter()

function readBooleanEnv(value: string | undefined): boolean | null {
  if (!value) return null
  const normalized = value.trim().toLowerCase()
  if (['true', '1', 'yes', 'on'].includes(normalized)) return true
  if (['false', '0', 'no', 'off'].includes(normalized)) return false
  return null
}

/** Enabled by default in production. Override via RATE_LIMIT_ENABLED=true/false. */
export function isRateLimitEnabled(): boolean {
  return readBooleanEnv(process.env.RATE_LIMIT_ENABLED) ?? process.env.NODE_ENV === 'production'
}

export function applyRateLimit(key: string, maxRequests: number, windowMs: number): Promise<RateLimitResult> {
  if (!isRateLimitEnabled()) {
    return Promise.resolve({ success: true, limit: Number.MAX_SAFE_INTEGER, remaining: Number.MAX_SAFE_INTEGER, reset: Date.now() + windowMs })
  }
  return Promise.resolve(rateLimiter.limit(key, maxRequests, windowMs))
}

const MINUTE = 60 * 1000
const HOUR = 60 * MINUTE

/**
 * Presets still used directly by a few routes. Some of those key by IP, so they stay generous: they are a second
 * line behind the per-session limits enforced in src/proxy.ts.
 */
export const ratelimit = {
  /** Per-IP secondary cap on the payment routes: "Approve all" fires 100–300 PATCHes a minute per tutor. */
  api: (identifier: string) => applyRateLimit(`api:${identifier}`, 3000, MINUTE),
  /** Sign-in / sign-up pages per IP (page loads + prefetches from a whole centre). */
  auth: (identifier: string) => applyRateLimit(`auth:${identifier}`, 300, MINUTE),
  /** Drive uploads / file downloads per session. */
  upload: (identifier: string) => applyRateLimit(`upload:${identifier}`, 600, HOUR),
  message: (identifier: string) => applyRateLimit(`message:${identifier}`, 300, MINUTE),
  passwordReset: (identifier: string) => applyRateLimit(`pwreset:${identifier}`, 30, HOUR),
  signup: (identifier: string) => applyRateLimit(`signup:${identifier}`, 60, HOUR),
}

// ---------------------------------------------------------------------------
// Central /api policy (src/proxy.ts)
// ---------------------------------------------------------------------------

export type ApiRouteClass = 'auth' | 'password' | 'ai' | 'notify' | 'report' | 'export' | 'upload' | 'file' | 'metrics' | 'write' | 'read'

export interface ApiPolicy {
  cls: ApiRouteClass
  limit: number
  windowMs: number
  /** 'ip' = anonymous endpoints (sign-up, metrics); everything else is per session when one is present. */
  by: 'identity' | 'ip'
}

/** Requests per window per identity, sized so legitimate bursts pass (see comments). */
export const API_LIMITS: Record<ApiRouteClass, Omit<ApiPolicy, 'cls'>> = {
  // New accounts from one IP: a centre registering a class at once stays well under.
  auth: { limit: 30, windowMs: 10 * MINUTE, by: 'ip' },
  password: { limit: 30, windowMs: 10 * MINUTE, by: 'identity' },
  // Also capped per doubt/day in the DB (doubt_ai_claim).
  ai: { limit: 10, windowMs: MINUTE, by: 'identity' },
  // Bulk sends: absentee alerts fire one family:{id} call per absentee.
  notify: { limit: 60, windowMs: MINUTE, by: 'identity' },
  // Roster, per-student PDF/JSON while preparing a batch's WhatsApp links, send loop with cursor.
  report: { limit: 120, windowMs: MINUTE, by: 'identity' },
  export: { limit: 10, windowMs: MINUTE, by: 'identity' },
  upload: { limit: 60, windowMs: MINUTE, by: 'identity' },
  file: { limit: 300, windowMs: MINUTE, by: 'identity' },
  metrics: { limit: 120, windowMs: MINUTE, by: 'ip' },
  // "Approve all" = runPool(4) PATCH /api/payments/record per pending payment (100–300 a minute) and the
  // offline queue replaying save-sheet calls on reconnect.
  write: { limit: 900, windowMs: MINUTE, by: 'identity' },
  read: { limit: 600, windowMs: MINUTE, by: 'identity' },
}

/** Every /api request from one IP (a centre's shared Wi-Fi carries a whole class). */
export const API_IP_CEILING = { limit: 6000, windowMs: MINUTE }

export function apiRouteClass(pathname: string, method: string): ApiRouteClass {
  const p = pathname.replace(/\/+$/, '')
  const m = method.toUpperCase()
  const write = m !== 'GET' && m !== 'HEAD'
  if (p.startsWith('/api/auth/')) return 'auth'
  if (p === '/api/metrics') return 'metrics'
  if (p === '/api/admin/users/reset-password') return 'password'
  if (/^\/api\/doubts\/[^/]+\/ai$/.test(p)) return 'ai'
  if (p.startsWith('/api/report-cards/')) return 'report'
  if (p.startsWith('/api/sheets/') || p.endsWith('/download-all')) return 'export'
  if (
    write &&
    (p === '/api/notifications/send' ||
      /^\/api\/tutor\/batches\/[^/]+\/message$/.test(p) ||
      /^\/api\/leave-requests\/[^/]+\/notify$/.test(p) ||
      p === '/api/test-submissions/notify' ||
      p === '/api/admin/payments/reminders' ||
      p === '/api/admin/engagement')
  ) {
    return 'notify'
  }
  if (
    write &&
    (p === '/api/drive/upload' || p === '/api/student/homework/submit' || p === '/api/student/test-submissions/submit' || p === '/api/tutor/homework')
  ) {
    return 'upload'
  }
  if (
    !write &&
    (p.startsWith('/api/files/') || p.startsWith('/api/drive/') || /\/(view|material)$/.test(p) || p.startsWith('/api/student/question-papers/download'))
  ) {
    return 'file'
  }
  return write ? 'write' : 'read'
}

export function apiPolicyFor(pathname: string, method: string): ApiPolicy {
  const cls = apiRouteClass(pathname, method)
  return { cls, ...API_LIMITS[cls] }
}

// ---------------------------------------------------------------------------
// Identity
// ---------------------------------------------------------------------------

/** Client IP for rate limiting. Falls back gracefully if headers are not available. */
export function getClientIdentifier(request: Request): string {
  const forwarded = request.headers.get('x-forwarded-for')
  const realIp = request.headers.get('x-real-ip')
  const cfIp = request.headers.get('cf-connecting-ip')
  const vercelForwardedIp = request.headers.get('x-vercel-forwarded-for')
  const vercelIp = request.headers.get('x-vercel-ip')
  const firstForwardedIp = forwarded?.split(',')[0]?.trim()

  const ip = cfIp || vercelForwardedIp || vercelIp || realIp || firstForwardedIp
  if (ip) return ip

  // Fallback to hashed cookie to avoid collapsing all users into one anonymous bucket.
  const cookie = request.headers.get('cookie')
  if (cookie) return `anon-cookie-${stableHash(cookie)}`

  const userAgent = request.headers.get('user-agent') || 'unknown-agent'
  const acceptLanguage = request.headers.get('accept-language') || 'unknown-language'
  return `anon-ua-${stableHash(`${userAgent}|${acceptLanguage}`)}`
}

/**
 * Per-session identity: a hash of the Bearer token (apps) or the Supabase auth cookie (web). Not verified here:
 * the hash only buckets requests, so a forged token just gets its own bucket (and still hits the per-IP ceiling),
 * and nobody can drain another user's bucket without their token. Falls back to the client IP.
 */
export function getRateLimitIdentity(request: Request): string {
  const bearer = request.headers.get('authorization')?.match(/^Bearer\s+(\S+)/i)?.[1]
  if (bearer) return `t:${stableHash(bearer)}`
  const auth = (request.headers.get('cookie') ?? '')
    .split(';')
    .map((c) => c.trim())
    .filter((c) => /^sb-[^=]*auth-token(\.\d+)?=/.test(c))
    .sort()
    .join(';')
  if (auth) return `c:${stableHash(auth)}`
  return `ip:${getClientIdentifier(request)}`
}

function safeEqual(a: string | null | undefined, b: string): boolean {
  if (!a || a.length !== b.length) return false
  let diff = 0
  for (let i = 0; i < b.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i)
  }
  return diff === 0
}

/** Vercel cron (and manual cron triggers with CRON_SECRET) are never rate limited. */
export function isCronRequest(request: Request, pathname: string): boolean {
  if (pathname.startsWith('/api/cron/')) return true
  const secret = process.env.CRON_SECRET
  if (!secret) return false
  const bearer = request.headers.get('authorization')?.match(/^Bearer\s+(.+)$/i)?.[1]
  return safeEqual(bearer, secret) || safeEqual(request.headers.get('x-cron-secret'), secret)
}

export function getRetryAfterSeconds(reset: number): number {
  return Math.max(1, Math.ceil((reset - Date.now()) / 1000))
}

export function rateLimitHeaders(result: { limit: number; remaining: number; reset: number }): Record<string, string> {
  return {
    'X-RateLimit-Limit': result.limit.toString(),
    'X-RateLimit-Remaining': result.remaining.toString(),
    'X-RateLimit-Reset': result.reset.toString(),
  }
}

export const TOO_MANY_REQUESTS = 'Too many requests. Please wait a moment and try again.'

/** 429 JSON { error, retryAfter } with Retry-After. */
export function tooManyRequests(result: { limit: number; remaining: number; reset: number }, message = TOO_MANY_REQUESTS): Response {
  const retryAfter = getRetryAfterSeconds(result.reset)
  return new Response(JSON.stringify({ error: message, retryAfter }), {
    status: 429,
    headers: { 'Content-Type': 'application/json', 'Retry-After': String(retryAfter), 'Cache-Control': 'no-store', ...rateLimitHeaders(result) },
  })
}

/** The /api limiter used by src/proxy.ts: per-IP ceiling first, then the route class per identity. */
export async function checkApiRateLimit(request: Request, pathname: string): Promise<Response | null> {
  if (!pathname.startsWith('/api/') || isCronRequest(request, pathname)) return null
  const ip = getClientIdentifier(request)
  const ceiling = await applyRateLimit(`ipc:${ip}`, API_IP_CEILING.limit, API_IP_CEILING.windowMs)
  if (!ceiling.success) {
    console.warn('[rate-limit] 429 ip-ceiling', { path: pathname })
    return tooManyRequests(ceiling)
  }

  const policy = apiPolicyFor(pathname, request.method)
  const who = policy.by === 'ip' ? `ip:${ip}` : getRateLimitIdentity(request)
  const result = await applyRateLimit(`${policy.cls}:${who}`, policy.limit, policy.windowMs)
  if (!result.success) {
    console.warn('[rate-limit] 429 class-limit', { cls: policy.cls, path: pathname })
    return tooManyRequests(result)
  }
  return null
}

// ---------------------------------------------------------------------------
// DB-backed limiter (cross-instance) for expensive endpoints
// ---------------------------------------------------------------------------

type RpcClient = { rpc: (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: { code?: string; message?: string } | null }> }

let warnedDbLimiter = false

/**
 * Atomic per-key counter in Postgres (api_rate_limit_hit, service role only). On ANY failure (migration not
 * applied: 42P01 / 42883 / PGRST202 / PGRST205, network, …) the request is allowed: fail open, never closed.
 */
export async function dbRateLimit(db: unknown, key: string, limit: number, windowSeconds: number): Promise<RateLimitResult> {
  const windowMs = windowSeconds * 1000
  const reset = Math.floor(Date.now() / windowMs) * windowMs + windowMs
  const allow: RateLimitResult = { success: true, limit, remaining: limit, reset }
  const client = db as RpcClient | null | undefined
  if (!client?.rpc || !isRateLimitEnabled()) return allow
  try {
    const { data, error } = await client.rpc('api_rate_limit_hit', { p_key: key.slice(0, 200), p_window_seconds: windowSeconds })
    const count = typeof data === 'number' ? data : Number(data)
    if (error || !Number.isFinite(count)) {
      if (!warnedDbLimiter) {
        console.warn('[rate-limit] DB limiter unavailable, allowing:', error?.code ?? '', error?.message ?? '')
        warnedDbLimiter = true
      }
      return allow
    }
    return { success: count <= limit, limit, remaining: Math.max(0, limit - count), reset }
  } catch (error) {
    if (!warnedDbLimiter) {
      console.warn('[rate-limit] DB limiter failed, allowing:', error instanceof Error ? error.message : error)
      warnedDbLimiter = true
    }
    return allow
  }
}
