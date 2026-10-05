/**
 * Shared plumbing for the /api/ai/* routes: caller + role, the per-user daily cap (dbRateLimit), the AI usage log,
 * the error responses the app understands, and photo decoding.
 */
import { NextResponse } from 'next/server'
import { aiProviders, AI_BUDGET_MS, type AiProvider } from '@/lib/ai-providers'
import { toTutorImage, type TutorImage } from '@/lib/ai-tutor'
import { getTodayIST } from '@/lib/date-utils'
import { dbRateLimit } from '@/lib/rate-limit'
import { getViewer, type Viewer } from '@/lib/report-card/auth'
import type { JsonResult } from './json'

/** Provider calls must finish before this (the route's maxDuration is 60 s, the app waits 75 s). */
export const aiDeadline = (startedAt = Date.now()) => startedAt + AI_BUDGET_MS

export const json = (body: unknown, status = 200) => NextResponse.json(body, { status, headers: { 'Cache-Control': 'private, no-store' } })

/** 503 the app shows as "AI is not set up yet" (no provider configured, or AI_DOUBTS_ENABLED=false). */
export function aiUnavailable(): NextResponse {
  return json({ code: 'ai_unavailable', error: 'AI is not set up on the server yet. Ask the admin to add a GEMINI_API_KEY.' }, 503)
}

/** Configured providers, or the 503 response. */
export function providersOr503(): AiProvider[] | NextResponse {
  const providers = aiProviders(process.env)
  return providers.length ? providers : aiUnavailable()
}

/** The error response for a failed askAiJson. */
export function aiFailed(result: Extract<JsonResult<unknown>, { failure: string }>): NextResponse {
  switch (result.failure) {
    case 'refused':
      return json({ code: 'ai_refused', error: 'The AI could not help with this request. Please rephrase it.' }, 422)
    case 'timeout':
      return json({ code: 'ai_timeout', error: 'The AI took too long. Please try again in a minute.' }, 504)
    case 'invalid':
      return json({ code: 'ai_invalid', error: 'The AI reply could not be read. Please try again.' }, 502)
    default:
      return json(
        {
          code: result.detail?.includes('photos') ? 'ai_unavailable' : 'ai_error',
          error: result.detail?.includes('photos') ? 'No AI model that reads photos is set up on the server.' : 'The AI service is busy right now. Please try again shortly.',
        },
        result.detail?.includes('photos') ? 503 : 502
      )
  }
}

/** Signed-in caller with one of [roles], or the error response. */
export async function aiViewer(roles: readonly string[]): Promise<Viewer | NextResponse> {
  const viewer = await getViewer()
  if (viewer instanceof NextResponse) return viewer
  if (!viewer.role || !roles.includes(viewer.role)) return json({ error: 'You do not have access to this AI feature' }, 403)
  return viewer
}

/**
 * Per-user daily cap, keyed by the IST date. dbRateLimit counts in UTC-day windows, so the IST day is split at
 * 05:30; ponytail: worst case 2x the cap across one IST day, fine for a cost guard.
 */
export async function dailyLimit(db: unknown, userId: string, feature: string, limit: number): Promise<{ ok: true; remaining: number } | { ok: false; response: NextResponse }> {
  const r = await dbRateLimit(db, `ai:${feature}:${userId}:${getTodayIST()}`, limit, 86_400)
  if (r.success) return { ok: true, remaining: r.remaining }
  return { ok: false, response: json({ code: 'ai_limit', error: `You have used today's ${limit} AI requests for this feature. Try again tomorrow.`, remaining: 0, limit }, 429) }
}

/** Best effort: a missing ai_usage table (migration not applied) never fails the request. */
export async function logUsage(db: { from: (t: string) => any }, row: { userId: string; feature: string; result: JsonResult<unknown> }): Promise<void> {
  const r = row.result
  try {
    await db.from('ai_usage').insert({
      user_id: row.userId,
      feature: row.feature,
      provider: 'value' in r ? r.provider : null,
      model: 'value' in r ? r.model.slice(0, 120) : null,
      ok: 'value' in r,
      latency_ms: Math.round(r.ms),
    })
  } catch {
    // ignore
  }
}

/** Raw bytes cap for one photo sent from the app (it resizes to ~1600 px first). */
export const MAX_UPLOAD_IMAGE_BYTES = 2_500_000

/** A base64 photo (optionally a data: URL) from the app, or null when it is not an image or too large. */
export function decodeImage(raw: unknown): TutorImage | null {
  if (typeof raw !== 'string' || !raw) return null
  const b64 = raw.replace(/^data:[^;]+;base64,/, '').replace(/\s+/g, '')
  if (b64.length > Math.ceil((MAX_UPLOAD_IMAGE_BYTES * 4) / 3) + 4) return null
  try {
    const bytes = Buffer.from(b64, 'base64')
    return bytes.length > MAX_UPLOAD_IMAGE_BYTES ? null : toTutorImage(new Uint8Array(bytes))
  } catch {
    return null
  }
}

/** Reads a JSON body, or null. */
export async function readBody(request: Request): Promise<Record<string, unknown> | null> {
  try {
    const b = await request.json()
    return b && typeof b === 'object' && !Array.isArray(b) ? (b as Record<string, unknown>) : null
  } catch {
    return null
  }
}
