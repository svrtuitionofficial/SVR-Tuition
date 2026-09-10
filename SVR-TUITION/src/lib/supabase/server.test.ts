import { beforeEach, describe, expect, it, vi } from 'vitest'

const headersMock = vi.fn()
const cookiesMock = vi.fn()
const createServerClientMock = vi.fn()
const createSupabaseClientMock = vi.fn()

vi.mock('next/headers', () => ({
  headers: () => headersMock(),
  cookies: () => cookiesMock(),
}))

vi.mock('@supabase/ssr', () => ({
  createServerClient: (...args: unknown[]) => createServerClientMock(...args),
}))

vi.mock('@supabase/supabase-js', () => ({
  createClient: (...args: unknown[]) => createSupabaseClientMock(...args),
}))

describe('createClient (server) — Bearer token support for native clients', () => {
  beforeEach(() => {
    vi.resetModules()
    process.env.NEXT_PUBLIC_SUPABASE_URL = 'https://example.supabase.co'
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY = 'anon-key'
    headersMock.mockReset()
    cookiesMock.mockReset()
    createServerClientMock.mockReset()
    createSupabaseClientMock.mockReset()
    cookiesMock.mockResolvedValue({ getAll: () => [], set: vi.fn() })
    createServerClientMock.mockReturnValue({ kind: 'cookie-client' })
  })

  it('falls back to the cookie client when no Authorization header is present', async () => {
    headersMock.mockResolvedValue({ get: () => null })
    const { createClient } = await import('./server')
    const client = await createClient()
    expect(client).toEqual({ kind: 'cookie-client' })
    expect(createSupabaseClientMock).not.toHaveBeenCalled()
  })

  it('builds a token-scoped client and resolves getUser/getSession from the Bearer token', async () => {
    headersMock.mockResolvedValue({ get: (name: string) => (name.toLowerCase() === 'authorization' ? 'Bearer jwt-123' : null) })
    const getUser = vi.fn().mockResolvedValue({ data: { user: { id: 'user-1' } }, error: null })
    createSupabaseClientMock.mockReturnValue({ auth: { getUser } })

    const { createClient } = await import('./server')
    const client = (await createClient()) as any

    expect(createServerClientMock).not.toHaveBeenCalled()
    expect(createSupabaseClientMock).toHaveBeenCalledWith(
      'https://example.supabase.co',
      'anon-key',
      expect.objectContaining({ global: { headers: { Authorization: 'Bearer jwt-123' } } })
    )

    const userResult = await client.auth.getUser()
    expect(getUser).toHaveBeenCalledWith('jwt-123')
    expect(userResult.data.user.id).toBe('user-1')

    const sessionResult = await client.auth.getSession()
    expect(sessionResult.error).toBeNull()
    expect(sessionResult.data.session.access_token).toBe('jwt-123')
    expect(sessionResult.data.session.user.id).toBe('user-1')
  })

  it('returns a null session when the Bearer token is rejected', async () => {
    headersMock.mockResolvedValue({ get: () => 'Bearer bad-token' })
    const getUser = vi.fn().mockResolvedValue({ data: { user: null }, error: { message: 'invalid JWT' } })
    createSupabaseClientMock.mockReturnValue({ auth: { getUser } })

    const { createClient } = await import('./server')
    const client = (await createClient()) as any
    const sessionResult = await client.auth.getSession()
    expect(sessionResult.data.session).toBeNull()
    expect(sessionResult.error).toEqual({ message: 'invalid JWT' })
  })
})
