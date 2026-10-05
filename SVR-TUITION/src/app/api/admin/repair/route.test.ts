import { describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'
import { fakeSupabase, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))
vi.mock('@/lib/supabase/admin', () => ({ createAdminClient: vi.fn() }))

import { POST } from '@/app/api/admin/repair/route'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'

describe('POST /api/admin/repair', () => {
  it('only inserts missing profiles (ON CONFLICT DO NOTHING) and reports counts', async () => {
    const user = fakeSupabase((c: FakeCall) => (c.table === 'profiles' ? { data: { role: 'admin' } } : {}), { id: 'admin-1' })
    const admin = fakeSupabase((c: FakeCall) => (c.table === 'profiles' && c.op === 'upsert' ? { data: [{ id: 'u2' }] } : {}))
    admin.client.auth.admin.listUsers = vi.fn(async () => ({
      data: { users: [{ id: 'u1', email: 'a@x.com', user_metadata: {} }, { id: 'u2', email: 'b@x.com', user_metadata: { full_name: 'B' } }] },
      error: null,
    })) as never
    vi.mocked(createClient).mockResolvedValue(user.client as never)
    vi.mocked(createAdminClient).mockReturnValue(admin.client as never)

    const res = await POST(new NextRequest('http://localhost/api/admin/repair', { method: 'POST' }))
    expect(await res.json()).toMatchObject({ scanned: 2, created: 1, existing: 1, failed: [] })

    const upsert = admin.calls.find((c) => c.table === 'profiles' && c.op === 'upsert')!
    expect(upsert.options).toEqual({ onConflict: 'id', ignoreDuplicates: true })
    expect(upsert.payload).not.toContainEqual(expect.objectContaining({ updated_at: expect.anything() }))
    expect((upsert.payload as unknown[]).length).toBe(2)
  })
})
