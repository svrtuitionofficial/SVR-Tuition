import { beforeEach, describe, expect, it, vi } from 'vitest'
import { fakeSupabase, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))
vi.mock('@/app/auth/actions', () => ({ getCurrentUser: vi.fn() }))
vi.mock('@/lib/send-push', () => ({ sendPushToUsers: vi.fn() }))

import { POST } from '@/app/api/tutor/batches/[batchId]/message/route'
import { createClient } from '@/lib/supabase/server'
import { getCurrentUser } from '@/app/auth/actions'
import { sendPushToUsers } from '@/lib/send-push'

function setup(enrollments: { student_id: string; is_active: boolean }[], insertError: unknown = null) {
  const { client } = fakeSupabase((c: FakeCall) => {
    if (c.table === 'batch_tutors') return { data: { id: 'bt-1' } }
    if (c.table === 'enrollments') return { data: enrollments }
    if (c.table === 'messages') return { error: insertError }
    return {}
  })
  vi.mocked(createClient).mockResolvedValue(client as never)
  vi.mocked(getCurrentUser).mockResolvedValue({ id: 'tutor-1' } as never)
  // Nobody has push enabled: the message is still delivered in chat.
  vi.mocked(sendPushToUsers).mockResolvedValue({
    sent: 0,
    failed: 2,
    results: [
      { userId: 's1', success: false, error: 'No push subscription found' },
      { userId: 's2', success: false, error: 'No push subscription found' },
    ],
  } as never)
}

const send = () =>
  POST(new Request('http://localhost/api/tutor/batches/b1/message', { method: 'POST', body: JSON.stringify({ title: 'T', body: 'B' }) }), {
    params: Promise.resolve({ batchId: 'b1' }),
  })

describe('POST /api/tutor/batches/[batchId]/message', () => {
  beforeEach(() => vi.clearAllMocks())

  it('reports success when messages are saved even if no push was delivered', async () => {
    setup([{ student_id: 's1', is_active: true }, { student_id: 's2', is_active: true }])
    const res = await send()
    const json = await res.json()
    expect(res.status).toBe(200)
    expect(json).toMatchObject({ success: true, messages: 2, pushed: 0 })
  })

  it('fails when the messages could not be saved', async () => {
    setup([{ student_id: 's1', is_active: true }], { message: 'boom' })
    const res = await send()
    expect(res.status).toBe(500)
    expect((await res.json()).success).toBe(false)
  })

  it('returns a clear error when nobody is enrolled', async () => {
    setup([])
    const res = await send()
    const json = await res.json()
    expect(res.status).toBe(400)
    expect(json).toMatchObject({ success: false, error: 'No students enrolled in this batch' })
  })
})
