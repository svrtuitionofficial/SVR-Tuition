import { describe, expect, it, vi, beforeEach } from 'vitest'

const state = vi.hoisted(() => ({
  events: [] as string[],
  user: { id: 'student-1' } as { id: string } | null,
  role: 'student' as string | null,
  enrollments: [{ batch_id: 'batch-1' }] as Array<{ batch_id: string }>,
  enrollmentError: null as { message: string } | null,
  batchTutors: [{ tutor_id: 'tutor-1' }] as Array<{ tutor_id: string }>,
  batchTutorError: null as { message: string } | null,
  messages: [{ sender_id: 'student-1', receiver_id: 'tutor-2' }] as Array<{ sender_id: string; receiver_id: string }>,
  profiles: [
    { id: 'tutor-1', full_name: 'Anitha', email: 'anitha@example.com', role: 'tutor', avatar_url: null, show_read_receipts: true, show_online_status: true },
    { id: 'tutor-2', full_name: 'Bala', email: 'bala@example.com', role: 'tutor', avatar_url: null, show_read_receipts: true, show_online_status: true },
  ],
  useAdminClient: true,
  enrollStarted: false,
  messagesStartedBeforeEnrollResolved: false,
  resolveEnrollments: null as (() => void) | null,
}))

function createMockSupabase() {
  return {
    auth: {
      getUser: async () => {
        state.events.push('auth.getUser')
        return { data: { user: state.user }, error: null }
      },
    },
    from(table: string) {
      state.events.push(`from:${table}`)
      if (table === 'profiles') {
        return {
          select: () => ({
            eq: () => ({
              single: async () => ({
                data: state.role ? { role: state.role } : null,
                error: state.role ? null : { message: 'not found' },
              }),
            }),
            in: () => ({
              order: async () => ({ data: state.profiles, error: null }),
            }),
          }),
        }
      }
      if (table === 'enrollments') {
        state.enrollStarted = true
        return {
          select: () => ({
            eq: () => ({
              eq: () =>
                new Promise((resolve) => {
                  const finish = () =>
                    resolve({
                      data: state.enrollmentError ? null : state.enrollments,
                      error: state.enrollmentError,
                    })
                  if (state.resolveEnrollments) {
                    state.resolveEnrollments = finish
                  } else {
                    finish()
                  }
                }),
            }),
          }),
        }
      }
      if (table === 'batch_tutors') {
        return {
          select: () => ({
            in: async () => ({
              data: state.batchTutorError ? null : state.batchTutors,
              error: state.batchTutorError,
            }),
          }),
        }
      }
      if (table === 'messages') {
        if (state.enrollStarted && state.resolveEnrollments) {
          state.messagesStartedBeforeEnrollResolved = true
          state.resolveEnrollments()
        }
        return {
          select: () => ({
            or: () => ({
              order: () => ({
                limit: async () => ({ data: state.messages, error: null }),
              }),
            }),
          }),
        }
      }
      throw new Error(`Unexpected table: ${table}`)
    },
  }
}

vi.mock('@/lib/supabase/server', () => ({
  createClient: async () => createMockSupabase(),
}))

vi.mock('@/lib/supabase/admin', () => ({
  createAdminClient: () =>
    state.useAdminClient
      ? {
          from: (table: string) => {
            state.events.push(`admin:${table}`)
            return {
              select: () => ({
                in: () => ({
                  in: () => ({
                    eq: () => ({
                      order: async () => ({ data: state.profiles, error: null }),
                    }),
                  }),
                }),
              }),
            }
          },
        }
      : null,
}))

import { GET } from './route'

describe('GET /api/student/chat/tutors', () => {
  beforeEach(() => {
    state.events = []
    state.user = { id: 'student-1' }
    state.role = 'student'
    state.enrollments = [{ batch_id: 'batch-1' }]
    state.enrollmentError = null
    state.batchTutors = [{ tutor_id: 'tutor-1' }]
    state.batchTutorError = null
    state.messages = [{ sender_id: 'student-1', receiver_id: 'tutor-2' }]
    state.useAdminClient = true
    state.enrollStarted = false
    state.messagesStartedBeforeEnrollResolved = false
    state.resolveEnrollments = null
  })

  it('rejects unauthenticated requests before touching tables', async () => {
    state.user = null
    const res = await GET()
    expect(res.status).toBe(401)
    expect(state.events).toEqual(['auth.getUser'])
  })

  it('rejects forbidden roles before querying enrollments or messages', async () => {
    state.role = 'tutor'
    const res = await GET()
    expect(res.status).toBe(403)
    expect(state.events).toEqual(['auth.getUser', 'from:profiles'])
  })

  it('runs enrollments and messages in parallel after authorization', async () => {
    state.resolveEnrollments = () => {}
    const res = await GET()
    expect(res.status).toBe(200)
    expect(state.messagesStartedBeforeEnrollResolved).toBe(true)
    const body = await res.json()
    expect(body.data.map((t: { id: string }) => t.id)).toEqual(['tutor-1', 'tutor-2'])
  })

  it('preserves 500 error responses when enrollments or batch_tutors fail', async () => {
    state.enrollmentError = { message: 'enroll failed' }
    const res1 = await GET()
    expect(res1.status).toBe(500)
    expect(await res1.json()).toEqual({ error: 'enroll failed' })

    state.enrollmentError = null
    state.batchTutorError = { message: 'batch tutor failed' }
    const res2 = await GET()
    expect(res2.status).toBe(500)
    expect(await res2.json()).toEqual({ error: 'batch tutor failed' })
  })
})
