import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'
import { fakeSupabase, eqOf, type FakeCall } from '@/test/fake-supabase'
import { cleanText } from '@/lib/sanitize'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))
vi.mock('@/lib/supabase/admin', () => ({ createAdminClient: vi.fn() }))

import { PATCH } from '@/app/api/admin/batches/with-links/route'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'

const BATCH = '11111111-1111-4111-8111-111111111111'
const T_A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const T_B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const T_GONE = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc' // inactive tutor, hidden in the editor
const T_DROP = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd' // active tutor the admin removed
const S_KEEP = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
const S_INACTIVE = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
const S_DROP = '99999999-9999-4999-8999-999999999999'

const INACTIVE = new Set([T_GONE, S_INACTIVE])

function setup() {
  const resolve = (c: FakeCall) => {
    if (c.table === 'profiles') {
      const inFilter = c.filters.find((f) => f[0] === 'in')?.[2] as string[] | undefined
      if (eqOf(c, 'is_active') === true) return { data: (inFilter ?? []).filter((id) => !INACTIVE.has(id)).map((id) => ({ id })) }
      if (inFilter) return { data: inFilter.map((id) => ({ id, is_active: !INACTIVE.has(id) })) }
      return { data: { role: 'admin' } }
    }
    if (c.table === 'batches' && c.op === 'select') return { data: { id: BATCH } }
    if (c.table === 'batch_tutors' && c.op === 'select')
      return { data: [{ tutor_id: T_A, is_primary: false }, { tutor_id: T_GONE, is_primary: true }, { tutor_id: T_DROP, is_primary: false }] }
    if (c.table === 'enrollments' && c.op === 'select')
      return {
        data: [
          { id: 'e-keep', student_id: S_KEEP, is_active: true },
          { id: 'e-inactive', student_id: S_INACTIVE, is_active: true },
          { id: 'e-drop', student_id: S_DROP, is_active: true },
        ],
      }
    return {}
  }
  const user = fakeSupabase(resolve, { id: 'admin-1' })
  const admin = fakeSupabase(resolve)
  vi.mocked(createClient).mockResolvedValue(user.client as never)
  vi.mocked(createAdminClient).mockReturnValue(admin.client as never)
  return admin.calls
}

const patch = (body: Record<string, unknown>) =>
  PATCH(
    new NextRequest('http://localhost/api/admin/batches/with-links', {
      method: 'PATCH',
      body: JSON.stringify({ id: BATCH, name: 'Maths & Science', standard: "Class 10's", schedule: { days: ['monday'], time: '5 pm / 6 pm' }, ...body }),
    })
  )

describe('cleanText', () => {
  it('keeps characters as typed, strips control chars, caps length', () => {
    expect(cleanText('  A & B <x> "q" / \'s\u0007 ', 100)).toBe('A & B <x> "q" / \'s')
    expect(cleanText('line1\nline2', 100, true)).toBe('line1\nline2')
    expect(cleanText('line1\nline2', 100)).toBe('line1 line2')
    expect(cleanText('abcdef', 3)).toBe('abc')
    expect(cleanText(42, 10)).toBe('')
  })
})

describe('PATCH /api/admin/batches/with-links', () => {
  beforeEach(() => vi.clearAllMocks())

  it('stores text unescaped and keeps hidden inactive links', async () => {
    const calls = setup()
    const res = await patch({ tutorIds: [T_A, T_B], studentIds: [S_KEEP] })
    expect(res.status).toBe(200)

    const update = calls.find((c) => c.table === 'batches' && c.op === 'update')!
    expect(update.payload).toMatchObject({ name: 'Maths & Science', subject: "Class 10's", schedule: { time: '5 pm / 6 pm' } })

    const tutorDelete = calls.find((c) => c.table === 'batch_tutors' && c.op === 'delete')!
    expect(tutorDelete.filters.find((f) => f[0] === 'in')?.[2]).toEqual([T_DROP])

    const deactivate = calls.find((c) => c.table === 'enrollments' && c.op === 'update' && (c.payload as { is_active: boolean }).is_active === false)!
    expect(deactivate.filters.find((f) => f[0] === 'in')?.[2]).toEqual(['e-drop'])
  })

  it('uses primaryTutorId when given, else the first tutor when the old primary is gone', async () => {
    let calls = setup()
    await patch({ tutorIds: [T_A, T_B], primaryTutorId: T_B })
    let upsert = calls.find((c) => c.table === 'batch_tutors' && c.op === 'upsert')!
    expect(upsert.payload).toEqual([
      { batch_id: BATCH, tutor_id: T_A, is_primary: false },
      { batch_id: BATCH, tutor_id: T_B, is_primary: true },
    ])

    calls = setup()
    await patch({ tutorIds: [T_B, T_A] })
    upsert = calls.find((c) => c.table === 'batch_tutors' && c.op === 'upsert')!
    expect((upsert.payload as { tutor_id: string; is_primary: boolean }[]).find((l) => l.is_primary)?.tutor_id).toBe(T_B)
    const demote = calls.find((c) => c.table === 'batch_tutors' && c.op === 'update')!
    expect(demote.filters.find((f) => f[0] === 'neq')?.[2]).toBe(T_B)
  })
})
