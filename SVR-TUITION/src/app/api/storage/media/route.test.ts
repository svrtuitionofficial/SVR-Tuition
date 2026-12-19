import { NextRequest } from 'next/server'
import { beforeEach, describe, expect, it, vi } from 'vitest'

const mockCreateClient = vi.fn()
const mockCreateAdminClient = vi.fn()
const mockViewerCanReadStoredRef = vi.fn()

vi.mock('@/lib/supabase/server', () => ({
  createClient: () => mockCreateClient(),
}))

vi.mock('@/lib/supabase/admin', () => ({
  createAdminClient: () => mockCreateAdminClient(),
}))

vi.mock('@/lib/file-token-access', () => ({
  viewerCanReadStoredRef: (...args: unknown[]) => mockViewerCanReadStoredRef(...args),
}))

import { GET } from './route'

describe('GET /api/storage/media', () => {
  beforeEach(() => {
    vi.clearAllMocks()
  })

  it('rejects disallowed buckets and path traversal with 400', async () => {
    expect((await GET(new NextRequest('https://app.test/api/storage/media?bucket=avatars&path=a.png'))).status).toBe(400)
    expect(
      (await GET(new NextRequest('https://app.test/api/storage/media?bucket=chat-attachments&path=../secret.png'))).status
    ).toBe(400)
  })

  it('returns 401 when unauthenticated', async () => {
    mockCreateClient.mockResolvedValue({ auth: { getUser: async () => ({ data: { user: null } }) } })
    const res = await GET(new NextRequest('https://app.test/api/storage/media?bucket=chat-attachments&path=u1/a.png'))
    expect(res.status).toBe(401)
  })

  it('redirects directly when viewer session Storage RLS signs the file', async () => {
    mockCreateClient.mockResolvedValue({
      auth: { getUser: async () => ({ data: { user: { id: 'u1' } } }) },
      storage: {
        from: () => ({
          createSignedUrl: async () => ({ data: { signedUrl: 'https://proj.supabase.co/signed-user' } }),
        }),
      },
    })

    const res = await GET(
      new NextRequest('https://app.test/api/storage/media?bucket=chat-attachments&path=u1/a.png&download=1&name=a.png')
    )
    expect(res.status).toBe(307)
    expect(res.headers.get('location')).toBe('https://proj.supabase.co/signed-user')
    expect(mockCreateAdminClient).not.toHaveBeenCalled()
  })

  it('falls back to table RLS + admin signing for cross-participant chat/doubt files', async () => {
    mockCreateClient.mockResolvedValue({
      auth: { getUser: async () => ({ data: { user: { id: 'u2' } } }) },
      storage: { from: () => ({ createSignedUrl: async () => ({ data: null }) }) },
    })
    mockViewerCanReadStoredRef.mockResolvedValue(true)
    mockCreateAdminClient.mockReturnValue({
      storage: {
        from: () => ({
          createSignedUrl: async () => ({ data: { signedUrl: 'https://proj.supabase.co/signed-admin' }, error: null }),
        }),
      },
    })

    const res = await GET(
      new NextRequest('https://app.test/api/storage/media?bucket=homework&path=doubts/u1/q.jpg')
    )
    expect(res.status).toBe(307)
    expect(res.headers.get('location')).toBe('https://proj.supabase.co/signed-admin')
  })

  it('returns 403 when neither Storage RLS nor table RLS allows access', async () => {
    mockCreateClient.mockResolvedValue({
      auth: { getUser: async () => ({ data: { user: { id: 'u3' } } }) },
      storage: { from: () => ({ createSignedUrl: async () => ({ data: null }) }) },
    })
    mockViewerCanReadStoredRef.mockResolvedValue(false)

    const res = await GET(
      new NextRequest('https://app.test/api/storage/media?bucket=chat-attachments&path=u1/private.png')
    )
    expect(res.status).toBe(403)
    expect(mockCreateAdminClient).not.toHaveBeenCalled()
  })
})
