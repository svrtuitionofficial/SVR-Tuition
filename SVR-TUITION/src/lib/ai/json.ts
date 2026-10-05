/**
 * Structured (JSON) answers on top of the Doubt Desk provider chain (ai-providers.ts askAi): asks for strict JSON,
 * pulls the JSON out of whatever the model wrapped it in, repairs the usual slips, validates it with a feature's
 * check function and retries once with the validation error when it does not fit.
 */
import { askAi, type AiProvider } from '@/lib/ai-providers'
import type { TutorTurn } from '@/lib/ai-tutor'

export type Checked<T> = { ok: true; value: T } | { ok: false; error: string }
export type Check<T> = (raw: unknown) => Checked<T>

export type JsonResult<T> =
  | { value: T; provider: string; model: string; ms: number; attempts: number }
  | { failure: 'refused' | 'timeout' | 'error' | 'invalid'; ms: number; detail?: string }

const JSON_RULE =
  '\n\nOutput format: reply with ONLY one JSON value that matches the schema above. No markdown fences, no comments, no text before or after it.'

/** End index (exclusive) of the JSON value starting at [start], or -1 when it never closes (truncated reply). */
function closingIndex(text: string, start: number): number {
  let depth = 0
  let inString = false
  let escaped = false
  for (let i = start; i < text.length; i++) {
    const ch = text[i]
    if (inString) {
      if (escaped) escaped = false
      else if (ch === '\\') escaped = true
      else if (ch === '"') inString = false
      continue
    }
    if (ch === '"') inString = true
    else if (ch === '{' || ch === '[') depth++
    else if (ch === '}' || ch === ']') {
      depth--
      if (depth === 0) return i + 1
    }
  }
  return -1
}

/** Common model slips: smart quotes, trailing commas, a BOM. */
function repair(s: string): string {
  return s
    .replace(/^﻿/, '')
    .replace(/[“”]/g, '"')
    .replace(/,\s*([}\]])/g, '$1')
}

function tryParse(s: string): unknown | undefined {
  try {
    return JSON.parse(s)
  } catch {
    try {
      return JSON.parse(repair(s))
    } catch {
      return undefined
    }
  }
}

/** The first complete JSON object / array in a model reply (fences and prose around it ignored), or undefined. */
export function extractJson(text: string | null | undefined): unknown | undefined {
  if (!text) return undefined
  const fenced = text.match(/```(?:json)?\s*([\s\S]*?)```/i)?.[1]
  for (const source of fenced ? [fenced, text] : [text]) {
    const whole = tryParse(source.trim())
    if (whole !== undefined && typeof whole === 'object' && whole !== null) return whole
    for (let i = 0; i < source.length; i++) {
      if (source[i] !== '{' && source[i] !== '[') continue
      const end = closingIndex(source, i)
      if (end < 0) break
      const parsed = tryParse(source.slice(i, end))
      if (parsed !== undefined) return parsed
    }
  }
  return undefined
}

/** Providers that can answer this request: photo turns need a model that reads images. */
export function providersFor(providers: AiProvider[], turns: TutorTurn[], opts: { maxTokens?: number; timeoutMs?: number } = {}): AiProvider[] {
  const needsVision = turns.some((t) => t.image)
  return providers
    .filter((p) => !needsVision || p.vision)
    .map((p) => {
      const out = opts.timeoutMs ? { ...p, timeoutMs: Math.max(p.timeoutMs, opts.timeoutMs) } : p
      if (!opts.maxTokens || p.id === 'anthropic') return out
      const current = Number(p.params?.max_tokens) || 0
      return { ...out, params: { ...p.params, max_tokens: Math.max(current, opts.maxTokens) } }
    })
}

/**
 * askAi + extract + validate, retried once with the validation error as feedback. `maxTokens` raises the output cap
 * (Gemini's default 1500 is too small for a whole question paper); `timeoutMs` lets one long generation use
 * more of the budget than a doubt answer would. Never throws.
 */
export async function askAiJson<T>(
  providers: AiProvider[],
  system: string,
  turns: TutorTurn[],
  check: Check<T>,
  opts: { deadline: number; maxTokens?: number; timeoutMs?: number; fetch?: typeof fetch }
): Promise<JsonResult<T>> {
  const started = Date.now()
  const usable = providersFor(providers, turns, opts)
  if (!usable.length) return { failure: 'error', ms: 0, detail: 'no provider can read photos' }
  const prompt = system + JSON_RULE
  let convo = turns
  let lastError = ''
  for (let attempt = 1; attempt <= 2; attempt++) {
    const res = await askAi(usable, prompt, convo, { deadline: opts.deadline, fetch: opts.fetch })
    if ('failure' in res) return { failure: res.failure, ms: Date.now() - started, detail: lastError || undefined }
    const raw = extractJson(res.text)
    const checked: Checked<T> = raw === undefined ? { ok: false, error: 'the reply was not valid JSON' } : check(raw)
    if (checked.ok) return { value: checked.value, provider: res.provider, model: res.model, ms: Date.now() - started, attempts: attempt }
    lastError = checked.error
    console.warn(`[ai/json] ${res.provider}/${res.model} attempt ${attempt}: ${lastError}`)
    // The retry re-sends the photos, so it needs real time left.
    if (opts.deadline - Date.now() < 8_000) break
    convo = [
      ...turns,
      { role: 'assistant', text: res.text.slice(0, 6000) },
      { role: 'user', text: `That reply cannot be used: ${lastError}. Reply again with ONLY the corrected JSON.` },
    ]
  }
  return { failure: 'invalid', ms: Date.now() - started, detail: lastError }
}

// ---------------------------------------------------------------------------
// Small schema helpers for the check functions
// ---------------------------------------------------------------------------

export const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)

/** Trimmed single-spaced-ish text capped at [max] chars ('' for non-strings). Numbers are stringified. */
export function text(v: unknown, max: number): string {
  const s = typeof v === 'string' ? v : typeof v === 'number' && Number.isFinite(v) ? String(v) : ''
  return s.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '').trim().slice(0, max).trim()
}

/** Finite number (numeric strings accepted) clamped to [min, max], or null. */
export function num(v: unknown, min: number, max: number): number | null {
  const n = typeof v === 'number' ? v : typeof v === 'string' && v.trim() !== '' ? Number(v) : NaN
  return Number.isFinite(n) ? Math.min(max, Math.max(min, n)) : null
}

/** Non-empty strings of an array, each capped, at most [maxItems]. */
export function textList(v: unknown, maxItems: number, maxLen: number): string[] {
  return Array.isArray(v) ? v.map((x) => text(x, maxLen)).filter(Boolean).slice(0, maxItems) : []
}

/** Rounds to the nearest half mark. */
export const half = (n: number) => Math.round(n * 2) / 2
