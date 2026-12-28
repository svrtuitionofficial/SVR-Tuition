import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import { expect, test, vi } from 'vitest'

const script = readFileSync('public/sw.js', 'utf8')
function worker() {
  const origin = 'https://school.example'
  const listeners = new Map()
  const cache = { put: vi.fn().mockResolvedValue(undefined), match: vi.fn().mockResolvedValue(undefined), delete: vi.fn() }
  const open = vi.fn().mockResolvedValue(cache)
  const fetch = vi.fn(async () => new Response('live', { headers: { 'content-type': 'text/html' } }))
  runInNewContext(script, {
    URL, Response, fetch, caches: { open },
    self: { location: { origin }, addEventListener: (name: string, handler: unknown) => listeners.set(name, handler) },
  })
  const background: Promise<unknown>[] = []
  function request(path: string, mode = 'cors') {
    let result: Promise<Response> | undefined
    listeners.get('fetch')({
      request: { url: origin + path, method: 'GET', mode, headers: new Headers() },
      respondWith: (value: Promise<Response>) => { result = value },
      waitUntil: (work: Promise<unknown>) => background.push(work),
    })
    return result
  }
  return { request, background, cache, open, fetch }
}

test.each(['/logo.png', '/_next/static/chunks/app.js', '/api/news'])('%s survives unavailable storage', async path => {
  const { request, open } = worker()
  open.mockRejectedValue(new Error('disabled'))
  expect(await (await request(path))?.text()).toBe('live')
})

test('quota errors do not discard a network response', async () => {
  const { request, cache, background } = worker()
  cache.put.mockRejectedValue(new Error('quota'))
  expect(await (await request('/logo.png'))?.text()).toBe('live')
  await Promise.all(background)
})

test('cache miss clones response before caller consumes the body', async () => {
  const { request, cache, background } = worker()
  const res = await request('/logo.png')
  expect(await res?.text()).toBe('live')
  await Promise.all(background)
  expect(cache.put).toHaveBeenCalledTimes(1)
  const stored = cache.put.mock.calls[0][1] as Response
  expect(await stored.text()).toBe('live')
})

test('immutable cache hits skip the network', async () => {
  const { request, cache, fetch } = worker()
  cache.match.mockResolvedValue(new Response('cached'))
  expect(await (await request('/_next/static/app.js'))?.text()).toBe('cached')
  expect(fetch).not.toHaveBeenCalled()
})

test('file and token requests bypass asset caching', () => {
  const { request } = worker()
  expect(request('/api/files/private.png')).toBeUndefined()
  expect(request('/image.jpg?token=secret')).toBeUndefined()
  expect(request('/_next/image?url=%2Favatar.png%3Ftoken%3Dsecret')).toBeUndefined()
})

test('private directives override explicit cache opt-in', async () => {
  const { request, cache, fetch, background } = worker()
  fetch.mockResolvedValue(new Response('private', { headers: { 'x-sw-cache': 'public-swr', 'cache-control': 'no-store' } }))
  await request('/api/news')
  await Promise.all(background)
  expect(cache.put).not.toHaveBeenCalled()
})

test('a plain dashboard navigation writes once', async () => {
  const { request, cache, background } = worker()
  await request('/admin', 'navigate')
  await Promise.all(background)
  expect(cache.put).toHaveBeenCalledTimes(1)
})

test('private dashboard HTML is never persisted', async () => {
  const { request, cache, fetch, background } = worker()
  fetch.mockResolvedValue(new Response('private', { headers: { 'content-type': 'text/html', 'cache-control': 'private, no-store' } }))
  expect(await (await request('/admin', 'navigate'))?.text()).toBe('private')
  await Promise.all(background)
  expect(cache.put).not.toHaveBeenCalled()
  expect(cache.delete).toHaveBeenCalledOnce()
})

test('Vercel telemetry and auth routes bypass the service worker', () => {
  const { request } = worker()
  expect(request('/_vercel/insights/script.js')).toBeUndefined()
  expect(request('/_vercel/insights/view')).toBeUndefined()
  expect(request('/_vercel/speed-insights/script.js')).toBeUndefined()
  expect(request('/auth/callback?code=123')).toBeUndefined()
})

test('failed uncached navigation returns inline 503 offline HTML', async () => {
  const { request, fetch } = worker()
  fetch.mockRejectedValue(new Error('offline'))
  const res = await request('/enquire', 'navigate')
  expect(res?.status).toBe(503)
  expect(res?.headers.get('cache-control')).toBe('no-store')
  expect(await res?.text()).toContain('Connection unavailable')
})

test('redirected navigation responses are never persisted', async () => {
  const { request, cache, fetch, background } = worker()
  const redirected = {
    ok: true,
    redirected: true,
    url: 'https://school.example/student',
    headers: new Headers({ 'content-type': 'text/html' }),
    clone: () => redirected,
    text: async () => 'redirect',
  }
  fetch.mockResolvedValue(redirected as unknown as Response)
  await request('/student', 'navigate')
  await Promise.all(background)
  expect(cache.put).not.toHaveBeenCalled()
})

test('activate deletes only stale caches for the matching environment tag', async () => {
  const keys = vi.fn().mockResolvedValue([
    'svr-shell-v11',
    'svr-shell-v12',
    'svr-shell-staging-v11',
    'svr-shell-staging-v12',
  ])
  const del = vi.fn().mockResolvedValue(true)
  const listeners = new Map<string, (ev: unknown) => void>()
  runInNewContext(script, {
    URL,
    Response,
    fetch: vi.fn(),
    caches: { keys, delete: del, open: vi.fn() },
    self: {
      location: { origin: 'https://school.example', href: 'https://school.example/sw.js' },
      clients: { claim: vi.fn().mockResolvedValue(undefined) },
      registration: {},
      addEventListener: (name: string, handler: (ev: unknown) => void) => listeners.set(name, handler),
    },
  })
  let pending: Promise<unknown> | undefined
  listeners.get('activate')?.({ waitUntil: (p: Promise<unknown>) => { pending = p } })
  await pending
  expect(del).toHaveBeenCalledWith('svr-shell-v11')
  expect(del).not.toHaveBeenCalledWith('svr-shell-staging-v11')
  expect(del).not.toHaveBeenCalledWith('svr-shell-v12')
})

test('sync event delegates replay to foreground clients instead of touching legacy SW IndexedDB', async () => {
  const postMessage = vi.fn()
  const listeners = new Map<string, (ev: unknown) => void>()
  runInNewContext(script, {
    URL,
    Response,
    fetch: vi.fn(),
    caches: { open: vi.fn() },
    self: {
      location: { origin: 'https://school.example', href: 'https://school.example/sw.js' },
      clients: { matchAll: vi.fn().mockResolvedValue([{ postMessage }]) },
      addEventListener: (name: string, handler: (ev: unknown) => void) => listeners.set(name, handler),
    },
  })
  let pending: Promise<unknown> | undefined
  listeners.get('sync')?.({ tag: 'sync-offline-queue', waitUntil: (p: Promise<unknown>) => { pending = p } })
  await pending
  expect(postMessage).toHaveBeenCalledWith({ type: 'FLUSH_OFFLINE_QUEUE' })
})
