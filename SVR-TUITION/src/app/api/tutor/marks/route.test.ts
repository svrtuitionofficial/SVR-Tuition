import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'
import { fakeSupabase, eqOf, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))
vi.mock('@/lib/supabase/admin', () => ({ createAdminClient: vi.fn() }))

import { POST, DELETE } from '@/app/api/tutor/marks/route'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'

const EXAM = { id: 'exam-1', batch_id: 'batch-1', name: 'Unit test', description: '[TP:paper-1]' }

function setup(role: string, teaches: boolean) {
  const resolve = (c: FakeCall) => {
    if (c.table === 'profiles') return { data: { role } }
    if (c.table === 'batch_tutors') return { data: teaches ? { id: 'bt-1' } : null }
    if (c.table === 'exams' && c.op === 'select') return { data: EXAM }
    if (c.table === 'enrollments') return { data: [{ student_id: 's-in' }] }
    if (c.table === 'marks' && c.op === 'select') return { data: [] }
    return {}
  }
  const user = fakeSupabase(resolve, { id: 'tutor-1' })
  const admin = fakeSupabase(resolve)
  vi.mocked(createClient).mockResolvedValue(user.client as never)
  vi.mocked(createAdminClient).mockReturnValue(admin.client as never)
  return admin.calls
}

const post = (body: unknown) =>
  POST(new NextRequest('http://localhost/api/tutor/marks', { method: 'POST', body: JSON.stringify(body) }))
const del = () => DELETE(new NextRequest('http://localhost/api/tutor/marks?examId=exam-1&deleteTestPaper=true', { method: 'DELETE' }))

describe('tutor marks route scope', () => {
  beforeEach(() => vi.clearAllMocks())

  it('rejects a tutor who does not teach the exam batch', async () => {
    const calls = setup('tutor', false)
    const res = await post({ examId: 'exam-1', marks: [{ studentId: 's-in', score: 5 }] })
    expect(res.status).toBe(403)
    expect(calls.some((c) => c.table === 'marks' && c.op !== 'select')).toBe(false)
  })

  it('only saves marks for students actively enrolled in the batch', async () => {
    const calls = setup('tutor', true)
    const res = await post({ examId: 'exam-1', marks: [{ studentId: 's-in', score: 5 }, { studentId: 's-out', score: 9 }] })
    const json = await res.json()
    expect(res.status).toBe(200)
    expect(json.skippedStudentIds).toEqual(['s-out'])
    const upsert = calls.find((c) => c.table === 'marks' && c.op === 'upsert')!
    expect((upsert.payload as { student_id: string }[]).map((r) => r.student_id)).toEqual(['s-in'])
  })

  it('blocks DELETE for a tutor outside the batch', async () => {
    const calls = setup('tutor', false)
    const res = await del()
    expect(res.status).toBe(403)
    expect(calls.some((c) => c.op === 'delete')).toBe(false)
  })

  it('lets an admin delete, scoping the linked test paper to the exam batch', async () => {
    const calls = setup('admin', false)
    const res = await del()
    expect(res.status).toBe(200)
    const paper = calls.find((c) => c.table === 'test_papers' && c.op === 'delete')!
    expect(eqOf(paper, 'id')).toBe('paper-1')
    expect(eqOf(paper, 'batch_id')).toBe('batch-1')
  })
})
