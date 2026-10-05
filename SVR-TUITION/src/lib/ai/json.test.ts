import { describe, expect, it } from 'vitest'
import type { AiProvider } from '@/lib/ai-providers'
import { askAiJson, extractJson, num, providersFor, text, textList, type Check } from './json'

const answer = (content: string) =>
  new Response(JSON.stringify({ choices: [{ index: 0, message: { role: 'assistant', content }, finish_reason: 'stop' }] }), { status: 200, headers: { 'content-type': 'application/json' } })

function fakeFetch(...contents: string[]) {
  const bodies: unknown[] = []
  const fn = (async (_url: string, init?: RequestInit) => {
    bodies.push(JSON.parse(String(init?.body)))
    const next = contents.shift()
    if (next === undefined) throw new Error('no more replies')
    return answer(next)
  }) as unknown as typeof fetch
  return { fn, bodies }
}

const PROVIDER: AiProvider = { id: 'gemini', url: 'https://x/chat', model: 'm', apiKey: 'k', vision: true, timeoutMs: 5000, params: { max_tokens: 1500 } }
const TEXT_ONLY: AiProvider = { id: 'groq', url: 'https://y/chat', model: 'g', apiKey: 'k', vision: false, timeoutMs: 5000 }

const needsScore: Check<{ score: number }> = (raw) => {
  const score = num((raw as { score?: unknown })?.score, 0, 10)
  return score == null ? { ok: false, error: '"score" must be a number' } : { ok: true, value: { score } }
}

describe('extractJson', () => {
  it('reads plain, fenced and prose-wrapped JSON', () => {
    expect(extractJson('{"a":1}')).toEqual({ a: 1 })
    expect(extractJson('Here you go:\n```json\n{"a": [1, 2]}\n```\nHope it helps')).toEqual({ a: [1, 2] })
    expect(extractJson('Sure! {"a": "x}y", "b": {"c": true}} trailing words')).toEqual({ a: 'x}y', b: { c: true } })
    expect(extractJson('[{"k": 1}]')).toEqual([{ k: 1 }])
  })

  it('repairs trailing commas and smart quotes', () => {
    expect(extractJson('{"a": [1, 2,], "b": 3,}')).toEqual({ a: [1, 2], b: 3 })
    expect(extractJson('{“a”: 1}')).toEqual({ a: 1 })
  })

  it('returns undefined for truncated or missing JSON', () => {
    expect(extractJson('{"a": [1, 2')).toBeUndefined()
    expect(extractJson('no json here')).toBeUndefined()
    expect(extractJson('')).toBeUndefined()
    expect(extractJson(null)).toBeUndefined()
  })

  it('skips a brace in prose and finds the real object', () => {
    expect(extractJson('use {x} then {"ok": true}')).toEqual({ ok: true })
  })
})

describe('schema helpers', () => {
  it('cleans text, numbers and lists', () => {
    expect(text('  hi\u0007 there ', 50)).toBe('hi there')
    expect(text(5, 10)).toBe('5')
    expect(text({}, 10)).toBe('')
    expect(num('4.5', 0, 10)).toBe(4.5)
    expect(num(99, 0, 10)).toBe(10)
    expect(num('x', 0, 10)).toBeNull()
    expect(textList(['a', '', 3, null, 'b'], 2, 10)).toEqual(['a', '3'])
    expect(textList('nope', 2, 10)).toEqual([])
  })
})

describe('providersFor', () => {
  it('keeps only vision providers for photo turns and raises the token cap', () => {
    const turns = [{ role: 'user' as const, text: 'x', image: { mediaType: 'image/png' as const, data: 'AA==' } }]
    const out = providersFor([PROVIDER, TEXT_ONLY], turns, { maxTokens: 4000, timeoutMs: 45_000 })
    expect(out.map((p) => p.id)).toEqual(['gemini'])
    expect(out[0].params?.max_tokens).toBe(4000)
    expect(out[0].timeoutMs).toBe(45_000)
    expect(PROVIDER.params?.max_tokens).toBe(1500) // not mutated
    expect(providersFor([PROVIDER, TEXT_ONLY], [{ role: 'user', text: 'x' }]).length).toBe(2)
  })
})

describe('askAiJson', () => {
  it('returns the validated value on the first good reply', async () => {
    const f = fakeFetch('```json\n{"score": 7}\n```')
    const r = await askAiJson([PROVIDER], 'sys', [{ role: 'user', text: 'q' }], needsScore, { deadline: Date.now() + 30_000, fetch: f.fn })
    expect(r).toMatchObject({ value: { score: 7 }, provider: 'gemini', attempts: 1 })
  })

  it('retries once with the validation error, ending on a user turn', async () => {
    const f = fakeFetch('{"score": "lots"}', '{"score": 3}')
    const r = await askAiJson([PROVIDER], 'sys', [{ role: 'user', text: 'q' }], needsScore, { deadline: Date.now() + 30_000, fetch: f.fn })
    expect(r).toMatchObject({ value: { score: 3 }, attempts: 2 })
    const retry = f.bodies[1] as { messages: Array<{ role: string; content: string }> }
    expect(retry.messages.at(-1)?.role).toBe('user')
    expect(retry.messages.at(-1)?.content).toContain('"score" must be a number')
    expect(retry.messages.at(-2)?.role).toBe('assistant')
  })

  it('fails as invalid after two bad replies', async () => {
    const f = fakeFetch('nonsense', 'still nonsense')
    const r = await askAiJson([PROVIDER], 'sys', [{ role: 'user', text: 'q' }], needsScore, { deadline: Date.now() + 30_000, fetch: f.fn })
    expect(r).toMatchObject({ failure: 'invalid' })
  })

  it('fails without calling anyone when no provider reads photos', async () => {
    const f = fakeFetch('{"score": 1}')
    const turns = [{ role: 'user' as const, text: 'x', image: { mediaType: 'image/png' as const, data: 'AA==' } }]
    const r = await askAiJson([TEXT_ONLY], 'sys', turns, needsScore, { deadline: Date.now() + 30_000, fetch: f.fn })
    expect(r).toMatchObject({ failure: 'error' })
    expect(f.bodies).toHaveLength(0)
  })
})
