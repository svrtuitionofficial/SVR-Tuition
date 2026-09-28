import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { API_LIMITS, RateLimiter, apiRouteClass, checkApiRateLimit, dbRateLimit, getRateLimitIdentity } from './rate-limit'

const req = (path: string, init: { method?: string; headers?: Record<string, string> } = {}) =>
  new Request(`https://svr.example${path}`, { method: init.method ?? 'GET', headers: { 'x-forwarded-for': '10.0.0.1', ...init.headers } })

describe('RateLimiter', () => {
  it('allows up to the limit per window, then refuses until the window resets', () => {
    const rl = new RateLimiter()
    const t0 = 1_000_000
    for (let i = 0; i < 3; i++) expect(rl.limit('k', 3, 1000, t0).success).toBe(true)
    const blocked = rl.limit('k', 3, 1000, t0 + 10)
    expect(blocked).toMatchObject({ success: false, remaining: 0, reset: t0 + 1000 })
    expect(rl.limit('other', 3, 1000, t0 + 10).success).toBe(true)
    expect(rl.limit('k', 3, 1000, t0 + 1001).success).toBe(true)
  })

  it('stays bounded in memory', () => {
    const rl = new RateLimiter(10)
    for (let i = 0; i < 50; i++) rl.limit(`k${i}`, 1, 60_000)
    expect((rl as unknown as { cache: Map<string, unknown> }).cache.size).toBeLessThanOrEqual(10)
  })
})

describe('apiRouteClass', () => {
  it('classifies every expensive route and falls back to read / write', () => {
    expect(apiRouteClass('/api/auth/signup', 'POST')).toBe('auth')
    expect(apiRouteClass('/api/admin/users/reset-password', 'POST')).toBe('password')
    expect(apiRouteClass('/api/doubts/abc/ai', 'POST')).toBe('ai')
    expect(apiRouteClass('/api/report-cards/pdf', 'GET')).toBe('report')
    expect(apiRouteClass('/api/report-cards/send', 'POST')).toBe('report')
    expect(apiRouteClass('/api/sheets/sync', 'POST')).toBe('export')
    expect(apiRouteClass('/api/student/question-papers/f1/download-all', 'GET')).toBe('export')
    expect(apiRouteClass('/api/notifications/send', 'POST')).toBe('notify')
    expect(apiRouteClass('/api/tutor/batches/b1/message', 'POST')).toBe('notify')
    expect(apiRouteClass('/api/drive/upload', 'POST')).toBe('upload')
    expect(apiRouteClass('/api/student/homework/submit', 'POST')).toBe('upload')
    expect(apiRouteClass('/api/files/view', 'GET')).toBe('file')
    expect(apiRouteClass('/api/test-papers/p1/view', 'GET')).toBe('file')
    expect(apiRouteClass('/api/metrics', 'POST')).toBe('metrics')
    expect(apiRouteClass('/api/payments/record', 'PATCH')).toBe('write')
    expect(apiRouteClass('/api/tutor/attendance/save-sheet', 'POST')).toBe('write')
    expect(apiRouteClass('/api/notifications/send', 'GET')).toBe('read')
    expect(apiRouteClass('/api/admin/users', 'GET')).toBe('read')
  })

  it('leaves room for the documented bursts', () => {
    // "Approve all": runPool(4) PATCH /api/payments/record, 100–300 in a minute.
    expect(API_LIMITS.write.limit).toBeGreaterThanOrEqual(600)
    expect(API_LIMITS.write.windowMs).toBe(60_000)
  })
})

describe('getRateLimitIdentity', () => {
  it('uses the session (token or auth cookie) before the IP', () => {
    const a = getRateLimitIdentity(req('/api/x', { headers: { authorization: 'Bearer token-a' } }))
    const b = getRateLimitIdentity(req('/api/x', { headers: { authorization: 'Bearer token-b' } }))
    expect(a).toMatch(/^t:/)
    expect(a).not.toBe(b)
    expect(getRateLimitIdentity(req('/api/x', { headers: { cookie: 'theme=dark; sb-abc-auth-token.0=xyz' } }))).toMatch(/^c:/)
    expect(getRateLimitIdentity(req('/api/x', { headers: { cookie: 'theme=dark' } }))).toBe('ip:10.0.0.1')
  })
})

describe('checkApiRateLimit', () => {
  const saved = { ...process.env }
  beforeEach(() => {
    process.env.RATE_LIMIT_ENABLED = 'true'
    process.env.CRON_SECRET = 'cron-secret'
  })
  afterEach(() => {
    process.env = { ...saved }
  })

  it('returns 429 JSON with Retry-After once a session exceeds its class limit', async () => {
    const headers = { authorization: 'Bearer ai-user' }
    for (let i = 0; i < API_LIMITS.ai.limit; i++) expect(await checkApiRateLimit(req('/api/doubts/d/ai', { method: 'POST', headers }), '/api/doubts/d/ai')).toBeNull()
    const res = await checkApiRateLimit(req('/api/doubts/d/ai', { method: 'POST', headers }), '/api/doubts/d/ai')
    expect(res?.status).toBe(429)
    expect(Number(res?.headers.get('Retry-After'))).toBeGreaterThan(0)
    expect((await res?.json()).error).toMatch(/Too many requests/)
    // Another user behind the same centre IP is not affected.
    expect(await checkApiRateLimit(req('/api/doubts/d/ai', { method: 'POST', headers: { authorization: 'Bearer other' } }), '/api/doubts/d/ai')).toBeNull()
  })

  it('lets a tutor approve 300 payments in a minute', async () => {
    const headers = { authorization: 'Bearer tutor-approve-all' }
    for (let i = 0; i < 300; i++) {
      expect(await checkApiRateLimit(req('/api/payments/record', { method: 'PATCH', headers }), '/api/payments/record')).toBeNull()
    }
  })

  it('never limits crons', async () => {
    for (let i = 0; i < 50; i++) expect(await checkApiRateLimit(req('/api/cron/daily-reminders'), '/api/cron/daily-reminders')).toBeNull()
  })
})

describe('dbRateLimit', () => {
  const saved = { ...process.env }
  beforeEach(() => {
    process.env.RATE_LIMIT_ENABLED = 'true'
  })
  afterEach(() => {
    process.env = { ...saved }
  })

  it('enforces the counter returned by the RPC', async () => {
    const db = { rpc: async () => ({ data: 31, error: null }) }
    expect((await dbRateLimit(db, 'k', 30, 600)).success).toBe(false)
    const ok = { rpc: async () => ({ data: 5, error: null }) }
    expect(await dbRateLimit(ok, 'k', 30, 600)).toMatchObject({ success: true, remaining: 25 })
  })

  it('fails open when the migration is missing or the call throws', async () => {
    for (const code of ['PGRST202', 'PGRST205', '42P01', '42883']) {
      const db = { rpc: async () => ({ data: null, error: { code, message: 'missing' } }) }
      expect((await dbRateLimit(db, 'k', 1, 60)).success).toBe(true)
    }
    const throwing = { rpc: async () => Promise.reject(new Error('network')) }
    expect((await dbRateLimit(throwing, 'k', 1, 60)).success).toBe(true)
    expect((await dbRateLimit(null, 'k', 1, 60)).success).toBe(true)
  })
})
