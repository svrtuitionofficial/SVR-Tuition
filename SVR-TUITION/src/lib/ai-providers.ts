/*
 * AI Tutor model providers. Free tiers come first, so the Doubt Desk AI can run at zero cost.
 *
 * SETUP
 * 1. Free Gemini key (reads photos; about 1,000-1,500 answers a day on Flash, 5-15 a minute; no card needed):
 *    open https://aistudio.google.com, sign in with any Google account, click "Get API key" > "Create API key".
 * 2. Vercel dashboard > this project > Settings > Environment Variables: add GEMINI_API_KEY with that key for
 *    Production (and Preview), save, then Deployments > latest > "..." > Redeploy. New values only reach new deploys.
 *    Optional: GEMINI_API_KEY_BACKUP, a key from a second Google Cloud project (quota is per project), is used when
 *    the first key is rejected or out of quota. GEMINI_MODEL / GEMINI_FALLBACK_MODEL / GEMINI_REASONING_EFFORT
 *    override the defaults below; the fallback model is tried when the main one is overloaded (503) or missing (404).
 * 3. Optional backup, Groq (text only, cannot see photos; about 30 a minute, 1,000 a day; no card needed):
 *    https://console.groq.com > API Keys > Create API Key, then add GROQ_API_KEY the same way.
 * 4. Optional, OpenRouter free models (50 a day, 1,000 a day after a one-time $10 top-up): OPENROUTER_API_KEY plus
 *    OPENROUTER_MODEL (a model id ending in ":free"); set OPENROUTER_VISION=true only if that model reads images.
 * 5. Optional, the centre's own PC (no quota, but it must stay on): install Ollama from https://ollama.com and run
 *    `ollama pull gemma3:4b`; install cloudflared and run
 *    `cloudflared tunnel --url http://localhost:11434 --http-host-header="localhost:11434"`,
 *    then set OLLAMA_BASE_URL to the https://....trycloudflare.com address it prints. That address changes on every
 *    restart (a named Cloudflare Tunnel on your own domain keeps it fixed). OLLAMA_MODEL picks another model.
 *    Anyone who learns the address can use the PC's model: OLLAMA_API_KEY is sent as a Bearer token for a proxy
 *    in front of Ollama to check (Ollama itself ignores it).
 * 6. Optional, paid from prepaid credits (the xAI Console's new-account trial credit, if any, covers a few thousand
 *    answers): XAI_API_KEY is the secret starting with "xai-" that console.x.ai > API Keys shows once at creation, not
 *    the key's id. XAI_MODEL overrides the model; pick one that reads images.
 * 7. Optional, paid: ANTHROPIC_API_KEY (model AI_DOUBT_MODEL) is tried last.
 * Order: AI_PROVIDERS (comma list, e.g. "gemini,groq") if set, else every configured provider in the order gemini,
 * groq, openrouter, ollama, xai, anthropic. None configured, or AI_DOUBTS_ENABLED=false: the route answers 503 and the
 * app hides "Ask AI". Free tiers may train on prompts, so only subject, chapter, the doubt thread and its photo are
 * sent (see buildTutorMessages).
 */
import Anthropic from '@anthropic-ai/sdk'
import type { TutorTurn } from '@/lib/ai-tutor'
import { isStagingAiEnabled } from '@/lib/staging-guard'

export type ProviderId = 'gemini' | 'groq' | 'openrouter' | 'ollama' | 'xai' | 'anthropic'
export type AiProvider = {
  id: ProviderId
  url: string
  model: string
  apiKey?: string
  /** Retried once with this key when the first is rejected or out of quota (401 / 403 / 429). */
  backupKey?: string
  /** Retried once with this model when the first is overloaded or unknown (503 / 404). */
  fallbackModel?: string
  /** Extra request body fields. */
  params?: Record<string, unknown>
  vision: boolean
  timeoutMs: number
}
export type AiResult = { text: string; provider: ProviderId; model: string } | { failure: 'refused' | 'timeout' | 'error' }

/** Provider calls must finish this long after the request starts: the app waits 55 s, the route's maxDuration is 60 s. */
export const AI_BUDGET_MS = 50_000
/** Flash is a thinking model: about 11 s for a tiny prompt, longer with a photo. */
const GEMINI_TIMEOUT_MS = 30_000
const CLOUD_TIMEOUT_MS = 25_000
const OLLAMA_TIMEOUT_MS = 45_000
/** With less budget left, stop instead of spending free quota on a call that cannot finish. */
const MIN_ATTEMPT_MS = 3_000
/** Groq's Cloudflare front rejects requests without one (error 1010). */
const USER_AGENT = 'svr-tuition-backend/1.0'
const PHOTO_UNSEEN = '(The student attached a photo of the question, which you cannot see.)'

/** Configured providers in try order; [] when the kill switch is off, blocked in staging, or nothing is configured. */
export function aiProviders(env: Record<string, string | undefined>): AiProvider[] {
  if (!isStagingAiEnabled(env)) return []
  if (env.AI_DOUBTS_ENABLED?.trim().toLowerCase() === 'false') return []
  const v = (name: string) => env[name]?.trim() || undefined
  const cloud = { timeoutMs: CLOUD_TIMEOUT_MS }
  const all: AiProvider[] = []

  const gemini = v('GEMINI_API_KEY') ?? v('GEMINI_API_KEY_BACKUP')
  if (gemini) {
    all.push({
      id: 'gemini',
      url: 'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
      apiKey: gemini,
      backupKey: v('GEMINI_API_KEY_BACKUP'),
      model: v('GEMINI_MODEL') ?? 'gemini-flash-latest',
      fallbackModel: v('GEMINI_FALLBACK_MODEL') ?? 'gemini-flash-lite-latest',
      // Thinking tokens count against max_tokens: too few returns an empty answer. 'none' is unverified, do not use.
      params: { max_tokens: 1500, reasoning_effort: v('GEMINI_REASONING_EFFORT') ?? 'low' },
      vision: true,
      timeoutMs: GEMINI_TIMEOUT_MS,
    })
  }
  const groq = v('GROQ_API_KEY')
  if (groq) all.push({ id: 'groq', url: 'https://api.groq.com/openai/v1/chat/completions', apiKey: groq, model: v('GROQ_MODEL') ?? 'openai/gpt-oss-120b', vision: false, ...cloud })
  const openrouter = v('OPENROUTER_API_KEY')
  const openrouterModel = v('OPENROUTER_MODEL')
  if (openrouter && openrouterModel) {
    all.push({ id: 'openrouter', url: 'https://openrouter.ai/api/v1/chat/completions', apiKey: openrouter, model: openrouterModel, vision: v('OPENROUTER_VISION')?.toLowerCase() === 'true', ...cloud })
  }
  const ollama = v('OLLAMA_BASE_URL')?.replace(/\/+$/, '').replace(/\/v1$/, '')
  if (ollama) all.push({ id: 'ollama', url: `${ollama}/v1/chat/completions`, apiKey: v('OLLAMA_API_KEY'), model: v('OLLAMA_MODEL') ?? 'gemma3:4b', vision: true, timeoutMs: OLLAMA_TIMEOUT_MS })
  const xai = v('XAI_API_KEY')
  if (xai) all.push({ id: 'xai', url: 'https://api.x.ai/v1/chat/completions', apiKey: xai, model: v('XAI_MODEL') ?? 'grok-4.7', vision: true, ...cloud })
  const anthropic = v('ANTHROPIC_API_KEY')
  if (anthropic) all.push({ id: 'anthropic', url: 'https://api.anthropic.com', apiKey: anthropic, model: v('AI_DOUBT_MODEL') ?? 'claude-sonnet-5', vision: true, ...cloud })

  const order = v('AI_PROVIDERS')?.toLowerCase().split(',').map((s) => s.trim())
  return order ? [...new Set(order)].flatMap((id) => all.filter((p) => p.id === id)) : all
}

/** One request: a provider with the key and model currently in use. */
type Attempt = { p: AiProvider; key?: string; model: string }
type Outcome = { text: string } | { refused: true }
type Call = (a: Attempt, system: string, turns: TutorTurn[], ms: number, fetchFn: typeof fetch) => Promise<Outcome>

class HttpError extends Error {
  constructor(readonly status: number, body: string) {
    super(`HTTP ${status} ${body.replace(/\s+/g, ' ').slice(0, 200)}`)
  }
}

/** OpenAI-compatible chat completions (Gemini, Groq, OpenRouter, Ollama). Text-only models get a note, not the photo. */
const openAiCompatible: Call = async ({ p, key, model }, system, turns, ms, fetchFn) => {
  const messages = [
    { role: 'system', content: system },
    ...turns.map((t) => ({
      role: t.role,
      content: !t.image
        ? t.text
        : p.vision
          ? [{ type: 'image_url', image_url: { url: `data:${t.image.mediaType};base64,${t.image.data}` } }, { type: 'text', text: t.text }]
          : `${t.text}\n${PHOTO_UNSEEN}`,
    })),
  ]
  const res = await fetchFn(p.url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'User-Agent': USER_AGENT, ...(key ? { Authorization: `Bearer ${key}` } : {}) },
    body: JSON.stringify({ model, messages, ...p.params }),
    signal: AbortSignal.timeout(ms),
  })
  if (!res.ok) throw new HttpError(res.status, await res.text().catch(() => ''))
  const choice = (await res.json())?.choices?.[0]
  if (choice?.finish_reason === 'content_filter') return { refused: true }
  const content = choice?.message?.content
  return { text: typeof content === 'string' ? content.trim() : '' }
}

/** Claude through the SDK: the original paid path, unchanged apart from the shared timeout budget. */
const claude: Call = async ({ p, key, model }, system, turns, ms, fetchFn) => {
  const client = new Anthropic({ apiKey: key, baseURL: p.url, timeout: ms, maxRetries: 0, fetch: fetchFn })
  const message = await client.messages.create({
    model,
    max_tokens: 4096,
    thinking: { type: 'adaptive' },
    output_config: { effort: 'low' },
    system,
    messages: turns.map((t): Anthropic.MessageParam => ({
      role: t.role,
      content: t.image
        ? [{ type: 'image', source: { type: 'base64', media_type: t.image.mediaType, data: t.image.data } }, { type: 'text', text: t.text }]
        : t.text,
    })),
  })
  if (message.stop_reason === 'refusal') return { refused: true }
  return { text: message.content.filter((b): b is Anthropic.TextBlock => b.type === 'text').map((b) => b.text).join('\n').trim() }
}

/** The one retry an HTTP failure earns within the same provider, or null to move on. Each switch happens once. */
function retryOf(a: Attempt, status: number): Attempt | null {
  if ([401, 403, 429].includes(status) && a.p.backupKey && a.key !== a.p.backupKey) return { ...a, key: a.p.backupKey }
  if ([404, 503].includes(status) && a.p.fallbackModel && a.model !== a.p.fallbackModel) return { ...a, model: a.p.fallbackModel }
  return null
}

const isTimeout = (e: unknown) =>
  e instanceof Anthropic.APIConnectionTimeoutError || (e instanceof Error && (e.name === 'TimeoutError' || e.name === 'AbortError'))

function why(e: unknown): string {
  if (!(e instanceof Error)) return String(e)
  return `${e.message}${e.cause instanceof Error ? ` (${e.cause.message})` : ''}`.slice(0, 300)
}

/**
 * Asks each provider in turn until one answers. Timeouts, HTTP errors (429, 5xx, 404 model not found, bad key),
 * network errors and empty answers fall through to the next one (after a backup-key / fallback-model retry where
 * the provider has one); a refusal ends the chain, so a blocked prompt is never shopped around. Every request gets
 * its provider's timeout, capped by what is left before `deadline`.
 */
export async function askAi(providers: AiProvider[], system: string, turns: TutorTurn[], opts: { deadline: number; fetch?: typeof fetch }): Promise<AiResult> {
  const fetchFn = opts.fetch ?? globalThis.fetch
  const failures: ('timeout' | 'error' | 'empty')[] = []
  const queue: Attempt[] = providers.map((p) => ({ p, key: p.apiKey, model: p.model }))
  for (let a = queue.shift(); a; a = queue.shift()) {
    const tag = `${a.p.id}/${a.model}`
    const left = opts.deadline - Date.now()
    if (left < MIN_ATTEMPT_MS) {
      console.warn(`[doubts/ai] out of time before ${tag}`)
      failures.push('timeout')
      break
    }
    const ms = Math.min(a.p.timeoutMs, left)
    try {
      const out = await (a.p.id === 'anthropic' ? claude : openAiCompatible)(a, system, turns, ms, fetchFn)
      if ('refused' in out) {
        console.warn(`[doubts/ai] ${tag} refused`)
        return { failure: 'refused' }
      }
      if (out.text) return { text: out.text, provider: a.p.id, model: a.model }
      console.warn(`[doubts/ai] ${tag} gave an empty answer`)
      failures.push('empty')
    } catch (error) {
      const timedOut = isTimeout(error)
      const retry = error instanceof HttpError ? retryOf(a, error.status) : null
      const next = !retry ? '' : retry.model !== a.model ? `, retrying with ${retry.model}` : ', retrying with the backup key'
      console.warn(`[doubts/ai] ${tag} failed: ${timedOut ? `no answer within ${ms} ms` : why(error)}${next}`)
      if (retry) queue.unshift(retry)
      else failures.push(timedOut ? 'timeout' : 'error')
    }
  }
  // Same outcomes the app always knew: nothing but empty answers reads as "cannot help", else the last failure wins.
  if (failures.length && failures.every((f) => f === 'empty')) return { failure: 'refused' }
  return { failure: failures[failures.length - 1] === 'timeout' ? 'timeout' : 'error' }
}
