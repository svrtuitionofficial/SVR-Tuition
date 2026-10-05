import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'
import { fakeSupabase, eqOf, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))
vi.mock('@/lib/supabase/admin', () => ({ createAdminClient: vi.fn() }))

import { DELETE } from '@/app/api/admin/users/route'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'

function setup(targetRole: string | null) {
  const user = fakeSupabase((c: FakeCall) => (c.table === 'profiles' ? { data: { role: 'admin' } } : {}), { id: 'admin-1' })
  const admin = fakeSupabase((c: FakeCall) =>
    c.table === 'profiles' && c.op === 'select' && eqOf(c, 'id') === 'target-1' ? { data: targetRole ? { role: targetRole } : null } : {}
  )
  const deleteUser = vi.fn(async () => ({ error: null }))
  admin.client.auth.admin.deleteUser = deleteUser
  vi.mocked(createClient).mockResolvedValue(user.client as never)
  vi.mocked(createAdminClient).mockReturnValue(admin.client as never)
  return deleteUser
}

const del = (id: string) => DELETE(new NextRequest(`http://localhost/api/admin/users?id=${id}`, { method: 'DELETE' }))

describe('DELETE /api/admin/users', () => {
  beforeEach(() => vi.clearAllMocks())

  it('deletes a student', async () => {
    const deleteUser = setup('student')
    expect((await del('target-1')).status).toBe(200)
    expect(deleteUser).toHaveBeenCalledWith('target-1')
  })

  it.each(['admin', 'tutor', 'parent'])('refuses to delete a %s', async (role) => {
    const deleteUser = setup(role)
    const res = await del('target-1')
    expect(res.status).toBe(400)
    expect((await res.json()).error).toMatch(/Only student accounts/)
    expect(deleteUser).not.toHaveBeenCalled()
  })

  it('refuses to delete yourself', async () => {
    const deleteUser = setup('admin')
    expect((await del('admin-1')).status).toBe(400)
    expect(deleteUser).not.toHaveBeenCalled()
  })
})
