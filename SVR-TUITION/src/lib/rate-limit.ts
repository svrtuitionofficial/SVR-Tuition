/**
 * In-memory rate limiting for SVR Tuition
 * Free alternative to Redis-based solutions
 * Uses LRU cache with sliding window algorithm
 */

interface RateLimitEntry {
  count: number
  resetTime: number
}

class RateLimiter {
  private cache: Map<string, RateLimitEntry> = new Map()
  private readonly maxSize: number = 10000 // Prevent memory issues
  
  constructor() {
    // Clean up expired entries every minute
    if (typeof setInterval !== 'undefined') {
      setInterval(() => this.cleanup(), 60000)
    }
  }

  private cleanup() {
    const now = Date.now()
    for (const [key, entry] of this.cache) {
      if (entry.resetTime < now) {
        this.cache.delete(key)
      }
    }
  }

  private evictOldest() {
    if (this.cache.size >= this.maxSize) {
      const firstKey = this.cache.keys().next().value
      if (firstKey) {
        this.cache.delete(firstKey)
      }
    }
  }

  async limit(
    key: string,
    maxRequests: number,
    windowMs: number
  ): Promise<{
    success: boolean
    limit: number
    remaining: number
    reset: number
  }> {
    const now = Date.now()

    const entry = this.cache.get(key)
    
    if (!entry || entry.resetTime < now) {
      // New window
      this.evictOldest()
      this.cache.set(key, {
        count: 1,
        resetTime: now + windowMs
      })
      
      return {
        success: true,
        limit: maxRequests,
        remaining: maxRequests - 1,
        reset: now + windowMs
      }
    }
    
    // Existing window
    if (entry.count >= maxRequests) {
      return {
        success: false,
        limit: maxRequests,
        remaining: 0,
        reset: entry.resetTime
      }
    }
    
    entry.count++
    this.cache.set(key, entry)
    
    return {
      success: true,
      limit: maxRequests,
      remaining: maxRequests - entry.count,
      reset: entry.resetTime
    }
  }
}

function stableHash(input: string): string {
  let hash = 5381

  for (let i = 0; i < input.length; i++) {
    hash = ((hash << 5) + hash) ^ input.charCodeAt(i)
  }

  return (hash >>> 0).toString(36)
}

// Singleton instance
const rateLimiter = new RateLimiter()

function readBooleanEnv(value: string | undefined): boolean | null {
  if (!value) {
    return null
  }

  const normalized = value.trim().toLowerCase()
  if (normalized === 'true' || normalized === '1' || normalized === 'yes' || normalized === 'on') {
    return true
  }

  if (normalized === 'false' || normalized === '0' || normalized === 'no' || normalized === 'off') {
    return false
  }

  return null
}

const envToggle = readBooleanEnv(process.env.RATE_LIMIT_ENABLED)

// Enabled by default in production. Override via RATE_LIMIT_ENABLED=true/false.
const RATE_LIMIT_ENABLED = envToggle ?? process.env.NODE_ENV === 'production'

function passthroughRateLimit(windowMs: number): Promise<{
  success: boolean
  limit: number
  remaining: number
  reset: number
}> {
  const now = Date.now()
  return Promise.resolve({
    success: true,
    limit: Number.MAX_SAFE_INTEGER,
    remaining: Number.MAX_SAFE_INTEGER,
    reset: now + windowMs,
  })
}

function applyRateLimit(key: string, maxRequests: number, windowMs: number) {
  if (!RATE_LIMIT_ENABLED) {
    return passthroughRateLimit(windowMs)
  }

  return rateLimiter.limit(key, maxRequests, windowMs)
}

// Pre-configured rate limiters for different use cases (liberal headroom)
export const ratelimit = {
  /**
   * General API requests: 60,000 per minute
   */
  api: (identifier: string) => 
    applyRateLimit(`api:${identifier}`, 60000, 60 * 1000),
  
  /**
   * Authentication attempts: 3,000 per minute
   */
  auth: (identifier: string) =>
    applyRateLimit(`auth:${identifier}`, 3000, 60 * 1000),
  
  /**
   * File uploads: 12,000 per hour
   */
  upload: (identifier: string) =>
    applyRateLimit(`upload:${identifier}`, 12000, 60 * 60 * 1000),
  
  /**
   * Messages: 30,000 per minute
   */
  message: (identifier: string) =>
    applyRateLimit(`message:${identifier}`, 30000, 60 * 1000),
  
  /**
   * Password reset: 1,800 per hour
   */
  passwordReset: (identifier: string) =>
    applyRateLimit(`pwreset:${identifier}`, 1800, 60 * 60 * 1000),
  
  /**
   * Signup: 3,000 per hour per IP
   */
  signup: (identifier: string) =>
    applyRateLimit(`signup:${identifier}`, 3000, 60 * 60 * 1000),
}

/**
 * Get client identifier for rate limiting
 * Falls back gracefully if headers not available
 */
export function getClientIdentifier(request: Request): string {
  const forwarded = request.headers.get('x-forwarded-for')
  const realIp = request.headers.get('x-real-ip')
  const cfIp = request.headers.get('cf-connecting-ip')
  const vercelForwardedIp = request.headers.get('x-vercel-forwarded-for')
  const vercelIp = request.headers.get('x-vercel-ip')
  const firstForwardedIp = forwarded?.split(',')[0]?.trim()

  const ip = cfIp || vercelForwardedIp || vercelIp || realIp || firstForwardedIp
  if (ip) {
    return ip
  }

  // Fallback to hashed cookie to avoid collapsing all users into one anonymous bucket.
  const cookie = request.headers.get('cookie')
  if (cookie) {
    return `anon-cookie-${stableHash(cookie)}`
  }

  const userAgent = request.headers.get('user-agent') || 'unknown-agent'
  const acceptLanguage = request.headers.get('accept-language') || 'unknown-language'
  return `anon-ua-${stableHash(`${userAgent}|${acceptLanguage}`)}`
}

export function getRetryAfterSeconds(reset: number): number {
  return Math.max(1, Math.ceil((reset - Date.now()) / 1000))
}

/**
 * Create rate limit response headers
 */
export function rateLimitHeaders(result: {
  limit: number
  remaining: number
  reset: number
}): HeadersInit {
  return {
    'X-RateLimit-Limit': result.limit.toString(),
    'X-RateLimit-Remaining': result.remaining.toString(),
    'X-RateLimit-Reset': result.reset.toString(),
  }
}
