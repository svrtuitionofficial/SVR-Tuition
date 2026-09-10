import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'

vi.mock('@/lib/supabase/server', () => ({
  createClient: vi.fn(),
}))

vi.mock('@/lib/supabase/admin', () => ({
  createAdminClient: vi.fn(),
}))

import { POST } from '@/app/api/account/delete/route'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'

function makeRequest(body: Record<string, unknown> = {}) {
  return new NextRequest('http://localhost/api/account/delete', {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
    },
    body: JSON.stringify(body),
  })
}

interface MockSetupOptions {
  user?: { id: string; email?: string } | null
  profile?: { id: string; email: string; role: string; is_active: boolean } | null
  serverUnavailable?: boolean
  authError?: Error | null
  profileError?: Error | null
  adminUnavailable?: boolean
  deleteProfileError?: Error | null
  deleteAuthError?: Error | null
}

function setupMocks(options: MockSetupOptions = {}) {
  const user = options.user === undefined ? { id: 'student-123', email: 'student@example.com' } : options.user
  const profile = options.profile === undefined
    ? (user ? { id: user.id, email: user.email || '', role: 'student', is_active: true } : null)
    : options.profile

  const profileQueryBuilder = {
    select: vi.fn().mockReturnThis(),
    eq: vi.fn().mockReturnThis(),
    single: vi.fn().mockResolvedValue({
      data: profile,
      error: options.profileError || null,
    }),
  }

  const serverSignOut = vi.fn().mockResolvedValue({ error: null })

  const mockServerSupabase = options.serverUnavailable ? null : {
    auth: {
      getUser: vi.fn().mockResolvedValue({
        data: { user },
        error: options.authError || null,
      }),
      signOut: serverSignOut,
    },
    from: vi.fn((table: string) => {
      if (table === 'profiles') {
        return profileQueryBuilder
      }
      throw new Error(`Unexpected table: ${table}`)
    }),
  }

  vi.mocked(createClient).mockResolvedValue(mockServerSupabase as any)

  const adminProfilesDeleteBuilder = {
    eq: vi.fn().mockResolvedValue({
      data: null,
      error: options.deleteProfileError || null,
    }),
  }

  const adminDeleteUser = vi.fn().mockResolvedValue({
    data: {},
    error: options.deleteAuthError || null,
  })

  const mockAdminSupabase = options.adminUnavailable ? null : {
    from: vi.fn((table: string) => {
      if (table === 'profiles') {
        return {
          delete: vi.fn().mockReturnValue(adminProfilesDeleteBuilder),
        }
      }
      throw new Error(`Unexpected admin table: ${table}`)
    }),
    auth: {
      admin: {
        deleteUser: adminDeleteUser,
      },
    },
  }

  vi.mocked(createAdminClient).mockReturnValue(mockAdminSupabase as any)

  return {
    adminDeleteUser,
    adminProfilesDeleteBuilder,
    serverSignOut,
  }
}

describe('POST /api/account/delete (P0-1 Security Fix)', () => {
  beforeEach(() => {
    vi.clearAllMocks()
  })

  describe('Authentication Enforcement', () => {
    it('rejects unauthenticated requests with 401 when supabase client has no session', async () => {
      setupMocks({ user: null })

      const req = makeRequest({ email: 'victim@example.com', reason: 'Malicious deletion' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(401)
      expect(data.error).toMatch(/Unauthorized/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })

    it('rejects unauthenticated requests with 401 when auth.getUser returns an error', async () => {
      setupMocks({ user: null, authError: new Error('JWT expired') })

      const req = makeRequest({ email: 'victim@example.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(401)
      expect(data.error).toMatch(/Unauthorized/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })

    it('returns 503 when server Supabase client fails to initialize', async () => {
      setupMocks({ serverUnavailable: true })

      const req = makeRequest({ email: 'victim@example.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(503)
      expect(data.error).toMatch(/Service unavailable/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })
  })

  describe('Authorization & Identity Verification (Prevent Cross-Account Attacks)', () => {
    it('rejects an authenticated user attempting to deactivate another user by email with 403', async () => {
      setupMocks({
        user: { id: 'attacker-1', email: 'attacker@example.com' },
        profile: { id: 'attacker-1', email: 'attacker@example.com', role: 'student', is_active: true },
      })

      const req = makeRequest({ email: 'victim-student@example.com', reason: 'Attempt to delete victim' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(403)
      expect(data.error).toMatch(/cannot delete another user/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })

    it('rejects an authenticated user attempting to target another userId with 403', async () => {
      setupMocks({
        user: { id: 'attacker-1', email: 'attacker@example.com' },
        profile: { id: 'attacker-1', email: 'attacker@example.com', role: 'student', is_active: true },
      })

      const req = makeRequest({ userId: 'victim-id-999' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(403)
      expect(data.error).toMatch(/cannot delete another user/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })

    it('rejects an authenticated user targeting an admin account with 403', async () => {
      setupMocks({
        user: { id: 'attacker-1', email: 'attacker@example.com' },
        profile: { id: 'attacker-1', email: 'attacker@example.com', role: 'student', is_active: true },
      })

      const req = makeRequest({ email: 'admin@svrtuition.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(403)
      expect(data.error).toMatch(/cannot delete another user/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })
  })

  describe('Role-based Authorization', () => {
    it('rejects self-deletion for admin role via consumer endpoint with 403 (server-side enforced)', async () => {
      setupMocks({
        user: { id: 'admin-1', email: 'admin@svrtuition.com' },
        profile: { id: 'admin-1', email: 'admin@svrtuition.com', role: 'admin', is_active: true },
      })

      const req = makeRequest({ email: 'admin@svrtuition.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(403)
      expect(data.error).toMatch(/Admin accounts cannot be deleted via self-service/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })

    it('rejects unauthorized role with 403', async () => {
      setupMocks({
        user: { id: 'guest-1', email: 'guest@example.com' },
        profile: { id: 'guest-1', email: 'guest@example.com', role: 'unknown_role', is_active: true },
      })

      const req = makeRequest({ email: 'guest@example.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(403)
      expect(data.error).toMatch(/Unauthorized role/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })

    it('returns 404 if profile does not exist for the authenticated user', async () => {
      setupMocks({
        user: { id: 'orphan-1', email: 'orphan@example.com' },
        profile: null,
      })

      const req = makeRequest({ email: 'orphan@example.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(404)
      expect(data.error).toMatch(/profile not found/i)
      expect(createAdminClient).not.toHaveBeenCalled()
    })
  })

  describe('Authorized Self-Deactivation / Deletion', () => {
    it('successfully deletes student account when authenticated and verified', async () => {
      const { adminDeleteUser, adminProfilesDeleteBuilder, serverSignOut } = setupMocks({
        user: { id: 'student-42', email: 'student42@example.com' },
        profile: { id: 'student-42', email: 'student42@example.com', role: 'student', is_active: true },
      })

      const req = makeRequest({ email: 'student42@example.com', reason: 'Graduated tuition' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(200)
      expect(data.success).toBe(true)
      expect(data.message).toMatch(/permanently deleted/i)

      expect(adminProfilesDeleteBuilder.eq).toHaveBeenCalledWith('id', 'student-42')
      expect(adminDeleteUser).toHaveBeenCalledWith('student-42')
      expect(serverSignOut).toHaveBeenCalledWith({ scope: 'local' })
    })

    it('successfully deletes tutor account when authenticated and verified', async () => {
      const { adminDeleteUser, adminProfilesDeleteBuilder } = setupMocks({
        user: { id: 'tutor-7', email: 'tutor7@example.com' },
        profile: { id: 'tutor-7', email: 'tutor7@example.com', role: 'tutor', is_active: true },
      })

      const req = makeRequest({ email: 'tutor7@example.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(200)
      expect(data.success).toBe(true)
      expect(adminProfilesDeleteBuilder.eq).toHaveBeenCalledWith('id', 'tutor-7')
      expect(adminDeleteUser).toHaveBeenCalledWith('tutor-7')
    })

    it('successfully deletes parent account when authenticated and verified', async () => {
      const { adminDeleteUser, adminProfilesDeleteBuilder } = setupMocks({
        user: { id: 'parent-3', email: 'parent3@example.com' },
        profile: { id: 'parent-3', email: 'parent3@example.com', role: 'parent', is_active: true },
      })

      const req = makeRequest({ email: 'parent3@example.com' })
      const res = await POST(req)
      const data = await res.json()

      expect(res.status).toBe(200)
      expect(data.success).toBe(true)
      expect(adminProfilesDeleteBuilder.eq).toHaveBeenCalledWith('id', 'parent-3')
      expect(adminDeleteUser).toHaveBeenCalledWith('parent-3')
    })
  })
})
