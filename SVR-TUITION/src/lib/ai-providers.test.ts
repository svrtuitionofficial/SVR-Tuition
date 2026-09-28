import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { aiProviders, askAi, type AiProvider } from '@/lib/ai-providers'
import type { TutorTurn } from '@/lib/ai-tutor'

const IMAGE = { mediaType: 'image/png' as const, data: 'iVBORw0KGgo=' }
const TURNS: TutorTurn[] = [
  { role: 'user', text: 'Subject: Maths\nDoubt:\nWhy is 0! = 1?', image: IMAGE },
  { role: 'assistant', text: 'Hint: think of empty products.' },
  { role: 'user', text: 'Still confused' },
]
const FREE = {
  GEMINI_API_KEY: 'gem-key',
  GROQ_API_KEY: 'groq-key',
  OPENROUTER_API_KEY: 'or-key',
  OPENROUTER_MODEL: 'some/model:free',
  OLLAMA_BASE_URL: 'https://ai.example.trycloudflare.com/',
}
const GEMINI_URL = 'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions'
const GROQ_URL = 'https://api.groq.com/openai/v1/chat/completions'
const OPENROUTER_URL = 'https://openrouter.ai/api/v1/chat/completions'
const OLLAMA_URL = 'https://ai.example.trycloudflare.com/v1/chat/completions'
const PHOTO_NOTE = '(The student attached a photo of the question, which you cannot see.)'

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } })
const answer = (content: string | null, finish_reason = 'stop') => json({ choices: [{ index: 0, message: { role: 'assistant', content }, finish_reason }] })
const fail = (status: number) => json({ error: { code: status, message: `failed with ${status}` } }, status)
const busy = () => json([{ error: { code: 503, message: 'This model is currently experiencing high demand.', status: 'UNAVAILABLE' } }], 503)

/** fetch stand-in answering in order; 'hang' never answers and rejects once the request is aborted. */
function fakeFetch(...replies: (Response | Error | 'hang')[]) {
  return vi.fn(async (_url: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const next = replies.shift() ?? fail(500)
    if (next === 'hang') return new Promise((_resolve, reject) => init?.signal?.addEventListener('abort', () => reject(init.signal?.reason)))
    if (next instanceof Error) throw next
    return next
  })
}
type FakeFetch = ReturnType<typeof fakeFetch>
const urls = (f: FakeFetch) => f.mock.calls.map((c) => String(c[0]))
const bodyOf = (f: FakeFetch, i: number) => JSON.parse(String(f.mock.calls[i][1]?.body))
const headerOf = (f: FakeFetch, i: number, name: string) => new Headers(f.mock.calls[i][1]?.headers).get(name)
const ask = (providers: AiProvider[], f: FakeFetch, deadline = Date.now() + 60_000) => askAi(providers, 'SYSTEM', TURNS, { deadline, fetch: f })

beforeEach(() => {
  vi.spyOn(console, 'warn').mockImplementation(() => {})
})
afterEach(() => {
  vi.restoreAllMocks()
})

describe('aiProviders', () => {
  it('is empty without a usable key or with the kill switch off', () => {
    expect(aiProviders({})).toEqual([])
    expect(aiProviders({ OPENROUTER_API_KEY: 'k' })).toEqual([])
    expect(aiProviders({ ...FREE, ANTHROPIC_API_KEY: 'k', AI_DOUBTS_ENABLED: 'false' })).toEqual([])
  })

  it('lists every configured provider, free ones first, with their defaults', () => {
    const list = aiProviders({ ...FREE, XAI_API_KEY: 'xai-key', ANTHROPIC_API_KEY: 'ant-key' })
    expect(list.map((p) => [p.id, p.model, p.vision])).toEqual([
      ['gemini', 'gemini-flash-latest', true],
      ['groq', 'openai/gpt-oss-120b', false],
      ['openrouter', 'some/model:free', false],
      ['ollama', 'gemma3:4b', true],
      ['xai', 'grok-4.7', true],
      ['anthropic', 'claude-sonnet-5', true],
    ])
    expect(list[4]).toMatchObject({ url: 'https://api.x.ai/v1/chat/completions', apiKey: 'xai-key', timeoutMs: 25_000 })
    expect(list[0]).toMatchObject({ fallbackModel: 'gemini-flash-lite-latest', backupKey: undefined, timeoutMs: 30_000, params: { max_tokens: 1500, reasoning_effort: 'low' } })
    expect(list[3]).toMatchObject({ url: OLLAMA_URL, apiKey: undefined, timeoutMs: 45_000 })
  })

  it('follows AI_PROVIDERS and the per-provider overrides', () => {
    expect(aiProviders({ ...FREE, AI_PROVIDERS: 'Groq, gemini,unknown,groq' }).map((p) => p.id)).toEqual(['groq', 'gemini'])
    expect(aiProviders({ GROQ_API_KEY: 'k', AI_PROVIDERS: 'gemini,ollama' })).toEqual([])
    const [gemini, openrouter, ollama] = aiProviders({
      GEMINI_API_KEY: 'k1',
      GEMINI_API_KEY_BACKUP: 'k2',
      GEMINI_MODEL: 'gemini-2.5-flash',
      GEMINI_FALLBACK_MODEL: 'gemini-2.5-flash-lite',
      GEMINI_REASONING_EFFORT: 'medium',
      OPENROUTER_API_KEY: 'k',
      OPENROUTER_MODEL: 'vision/model:free',
      OPENROUTER_VISION: 'TRUE',
      OLLAMA_BASE_URL: 'http://pc.local:11434/v1',
      OLLAMA_MODEL: 'llava:7b',
      OLLAMA_API_KEY: 'pc-key',
    })
    expect(gemini).toMatchObject({ apiKey: 'k1', backupKey: 'k2', model: 'gemini-2.5-flash', fallbackModel: 'gemini-2.5-flash-lite', params: { reasoning_effort: 'medium' } })
    expect(openrouter.vision).toBe(true)
    expect(ollama).toMatchObject({ url: 'http://pc.local:11434/v1/chat/completions', model: 'llava:7b', apiKey: 'pc-key' })
  })
})

describe('askAi requests', () => {
  it('sends Gemini the photo as an image part, low reasoning effort and room for thinking', async () => {
    const f = fakeFetch(answer('  Step 1  '))
    expect(await ask(aiProviders({ GEMINI_API_KEY: 'gem-key' }), f)).toEqual({ text: 'Step 1', provider: 'gemini', model: 'gemini-flash-latest' })
    expect(urls(f)).toEqual([GEMINI_URL])
    expect(headerOf(f, 0, 'authorization')).toBe('Bearer gem-key')
    expect(headerOf(f, 0, 'user-agent')).toBe('svr-tuition-backend/1.0')
    const body = bodyOf(f, 0)
    expect(body).toMatchObject({ model: 'gemini-flash-latest', max_tokens: 1500, reasoning_effort: 'low' })
    expect(body.messages).toEqual([
      { role: 'system', content: 'SYSTEM' },
      { role: 'user', content: [{ type: 'image_url', image_url: { url: `data:image/png;base64,${IMAGE.data}` } }, { type: 'text', text: TURNS[0].text }] },
      { role: 'assistant', content: 'Hint: think of empty products.' },
      { role: 'user', content: 'Still confused' },
    ])
  })

  it('sends text-only providers the question plus a note instead of the photo', async () => {
    const f = fakeFetch(answer('a'), answer('b'))
    await ask(aiProviders({ GROQ_API_KEY: 'groq-key' }), f)
    await ask(aiProviders({ OPENROUTER_API_KEY: 'or-key', OPENROUTER_MODEL: 'some/model:free' }), f)
    expect(urls(f)).toEqual([GROQ_URL, OPENROUTER_URL])
    expect([headerOf(f, 0, 'authorization'), headerOf(f, 1, 'authorization')]).toEqual(['Bearer groq-key', 'Bearer or-key'])
    expect([headerOf(f, 0, 'user-agent'), headerOf(f, 1, 'user-agent')]).toEqual(['svr-tuition-backend/1.0', 'svr-tuition-backend/1.0'])
    expect([bodyOf(f, 0).model, bodyOf(f, 1).model]).toEqual(['openai/gpt-oss-120b', 'some/model:free'])
    for (const i of [0, 1]) {
      const body = bodyOf(f, i)
      expect(body.messages[1]).toEqual({ role: 'user', content: `${TURNS[0].text}\n${PHOTO_NOTE}` })
      expect(JSON.stringify(body)).not.toContain('image_url')
      expect(body).not.toHaveProperty('reasoning_effort')
    }
  })

  it('sends the local Ollama the photo, and a key only when one is set', async () => {
    const f = fakeFetch(answer('a'), answer('b'))
    await ask(aiProviders({ OLLAMA_BASE_URL: 'https://ai.example.trycloudflare.com' }), f)
    await ask(aiProviders({ OLLAMA_BASE_URL: 'https://ai.example.trycloudflare.com', OLLAMA_API_KEY: 'pc-key' }), f)
    expect(urls(f)).toEqual([OLLAMA_URL, OLLAMA_URL])
    expect(bodyOf(f, 0).model).toBe('gemma3:4b')
    expect(bodyOf(f, 0).messages[1].content[0].type).toBe('image_url')
    expect([headerOf(f, 0, 'authorization'), headerOf(f, 1, 'authorization')]).toEqual([null, 'Bearer pc-key'])
  })

  it('still reaches Claude through the SDK when an Anthropic key is set', async () => {
    const message = (content: unknown[], stop_reason: string) =>
      json({ id: 'msg_1', type: 'message', role: 'assistant', model: 'claude-sonnet-5', content, stop_reason, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } })
    const providers = aiProviders({ ANTHROPIC_API_KEY: 'ant-key' })
    const f = fakeFetch(message([{ type: 'text', text: 'Step 1' }], 'end_turn'), message([], 'refusal'))
    expect(await ask(providers, f)).toEqual({ text: 'Step 1', provider: 'anthropic', model: 'claude-sonnet-5' })
    expect(await ask(providers, f)).toEqual({ failure: 'refused' })
    expect(urls(f)[0]).toBe('https://api.anthropic.com/v1/messages')
    expect(headerOf(f, 0, 'x-api-key')).toBe('ant-key')
    const body = bodyOf(f, 0)
    expect(body).toMatchObject({ model: 'claude-sonnet-5', system: 'SYSTEM', thinking: { type: 'adaptive' } })
    expect(body.messages[0].content[0]).toEqual({ type: 'image', source: { type: 'base64', media_type: 'image/png', data: IMAGE.data } })
  })
})

describe('askAi fallback', () => {
  const chain = () => aiProviders({ ...FREE, AI_PROVIDERS: 'gemini,groq,openrouter,ollama' })

  it('moves on after 429, 5xx, 404 model-not-found, network errors and empty answers', async () => {
    let f = fakeFetch(fail(429), fail(502), fail(404), answer('From the centre PC'))
    expect(await ask(chain(), f)).toEqual({ text: 'From the centre PC', provider: 'ollama', model: 'gemma3:4b' })
    expect(urls(f)).toEqual([GEMINI_URL, GROQ_URL, OPENROUTER_URL, OLLAMA_URL])

    f = fakeFetch(new TypeError('fetch failed'), answer(''), answer('From OpenRouter'))
    expect(await ask(chain(), f)).toMatchObject({ provider: 'openrouter' })
  })

  it('gives up on a provider at its timeout and tries the next', async () => {
    const [gemini, groq] = aiProviders(FREE)
    const f = fakeFetch('hang', answer('From Groq'))
    expect(await ask([{ ...gemini, timeoutMs: 50 }, groq], f)).toEqual({ text: 'From Groq', provider: 'groq', model: 'openai/gpt-oss-120b' })
  })

  it('retries Gemini once with the backup key when the first key is out of quota', async () => {
    const providers = aiProviders({ GEMINI_API_KEY: 'gem-key', GEMINI_API_KEY_BACKUP: 'gem-backup', GROQ_API_KEY: 'groq-key' })
    let f = fakeFetch(fail(429), answer('From the backup key'))
    expect(await ask(providers, f)).toEqual({ text: 'From the backup key', provider: 'gemini', model: 'gemini-flash-latest' })
    expect([headerOf(f, 0, 'authorization'), headerOf(f, 1, 'authorization')]).toEqual(['Bearer gem-key', 'Bearer gem-backup'])
    expect(bodyOf(f, 1)).toEqual(bodyOf(f, 0))

    f = fakeFetch(fail(429), fail(429), answer('From Groq'))
    expect(await ask(providers, f)).toMatchObject({ provider: 'groq' })
    expect(urls(f)).toEqual([GEMINI_URL, GEMINI_URL, GROQ_URL])

    f = fakeFetch(fail(429), answer('From Groq'))
    expect(await ask(aiProviders({ GEMINI_API_KEY: 'gem-key', GROQ_API_KEY: 'groq-key' }), f)).toMatchObject({ provider: 'groq' })
  })

  it('retries Gemini once with the fallback model on 503 high demand or 404', async () => {
    const providers = aiProviders({ GEMINI_API_KEY: 'gem-key', GROQ_API_KEY: 'groq-key' })
    let f = fakeFetch(busy(), answer('From Flash-Lite'))
    expect(await ask(providers, f)).toEqual({ text: 'From Flash-Lite', provider: 'gemini', model: 'gemini-flash-lite-latest' })
    expect([bodyOf(f, 0).model, bodyOf(f, 1).model]).toEqual(['gemini-flash-latest', 'gemini-flash-lite-latest'])
    expect(headerOf(f, 1, 'authorization')).toBe('Bearer gem-key')

    f = fakeFetch(fail(404), busy(), answer('From Groq'))
    expect(await ask(providers, f)).toMatchObject({ provider: 'groq' })
    expect(urls(f)).toEqual([GEMINI_URL, GEMINI_URL, GROQ_URL])

    // Both switches, each once: backup key on 429, then fallback model on 503.
    f = fakeFetch(fail(429), busy(), answer('ok'))
    await ask(aiProviders({ GEMINI_API_KEY: 'gem-key', GEMINI_API_KEY_BACKUP: 'gem-backup' }), f)
    expect([0, 1, 2].map((i) => [headerOf(f, i, 'authorization'), bodyOf(f, i).model])).toEqual([
      ['Bearer gem-key', 'gemini-flash-latest'],
      ['Bearer gem-backup', 'gemini-flash-latest'],
      ['Bearer gem-backup', 'gemini-flash-lite-latest'],
    ])
  })

  it('stops at a refusal instead of shopping the doubt around', async () => {
    const f = fakeFetch(answer(null, 'content_filter'), answer('From Groq'))
    expect(await ask(aiProviders(FREE), f)).toEqual({ failure: 'refused' })
    expect(f).toHaveBeenCalledTimes(1)
  })

  it('reports why nothing answered', async () => {
    const [gemini, groq] = aiProviders(FREE)
    expect(await ask([gemini, groq], fakeFetch(fail(500), fail(500)))).toEqual({ failure: 'error' })
    expect(await ask([gemini, { ...groq, timeoutMs: 50 }], fakeFetch(fail(500), 'hang'))).toEqual({ failure: 'timeout' })
    expect(await ask([gemini, groq], fakeFetch(answer(''), answer(null)))).toEqual({ failure: 'refused' })
  })

  it('never starts a request it has no time left for', async () => {
    const f = fakeFetch(answer('late'))
    expect(await ask(aiProviders(FREE), f, Date.now() + 1_000)).toEqual({ failure: 'timeout' })
    expect(f).not.toHaveBeenCalled()
  })
})
