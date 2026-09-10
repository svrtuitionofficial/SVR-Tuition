import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  disablePushOnServer,
  isLikelyValidVapidPublicKey,
  saveSubscriptionToServer,
  serializePushSubscription,
} from '@/lib/push-notifications'

function ensureBase64Globals() {
  if (typeof globalThis.btoa !== 'function') {
    ;(globalThis as { btoa?: (value: string) => string }).btoa = (value: string) =>
      Buffer.from(value, 'binary').toString('base64')
  }
}

function createMockSubscription(): PushSubscription {
  const p256dh = new Uint8Array([1, 2, 3]).buffer
  const auth = new Uint8Array([4, 5, 6]).buffer

  return {
    endpoint: 'https://example.com/push/sub-1',
    expirationTime: null,
    options: {} as PushSubscriptionOptions,
    getKey: (name: string) => {
      if (name === 'p256dh') return p256dh
      if (name === 'auth') return auth
      return null
    },
    toJSON: () => ({ endpoint: 'https://example.com/push/sub-1' }),
    unsubscribe: vi.fn().mockResolvedValue(true),
  } as unknown as PushSubscription
}

describe('push-notifications helper', () => {
  afterEach(() => {
    vi.restoreAllMocks()
  })

  it('serializes a PushSubscription in API format', () => {
    ensureBase64Globals()
    const subscription = createMockSubscription()

    const result = serializePushSubscription(subscription)

    expect(result).toEqual({
      endpoint: 'https://example.com/push/sub-1',
      keys: {
        p256dh: 'AQID',
        auth: 'BAUG',
      },
      expirationTime: null,
    })
  })

  it('saves subscription using the expected API contract', async () => {
    ensureBase64Globals()
    const subscription = createMockSubscription()
    const fetchMock = vi.fn().mockResolvedValue({ ok: true })
    vi.stubGlobal('fetch', fetchMock)

    const success = await saveSubscriptionToServer(subscription)

    expect(success).toBe(true)
    expect(fetchMock).toHaveBeenCalledWith(
      '/api/push/subscribe',
      expect.objectContaining({
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
      })
    )

    const [, options] = fetchMock.mock.calls[0] as [string, { body: string }]
    const parsedBody = JSON.parse(options.body)

    expect(parsedBody.enabled).toBe(true)
    expect(parsedBody.subscription.endpoint).toBe('https://example.com/push/sub-1')
    expect(parsedBody.subscription.keys).toEqual({
      p256dh: 'AQID',
      auth: 'BAUG',
    })
  })

  it('disables server push subscription with enabled=false payload', async () => {
    const fetchMock = vi.fn().mockResolvedValue({ ok: true })
    vi.stubGlobal('fetch', fetchMock)

    const success = await disablePushOnServer()

    expect(success).toBe(true)

    const [, options] = fetchMock.mock.calls[0] as [string, { body: string }]
    const parsedBody = JSON.parse(options.body)
    expect(parsedBody).toEqual({ enabled: false })
  })

  it('validates VAPID public key format safely', () => {
    expect(isLikelyValidVapidPublicKey('short')).toBe(false)
    expect(isLikelyValidVapidPublicKey('!invalid-key!')).toBe(false)
    expect(
      isLikelyValidVapidPublicKey(
        'BDbWhs74Ix2sLTIycanjzkFId0mDmv6-d4J0Ux-uQVCZAPviLlUHjloHN8eJULDrVKnO9rhEBpfPAnBI8xZug-4'
      )
    ).toBe(true)
  })
})
