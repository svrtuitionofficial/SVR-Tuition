import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeUUID } from '@/lib/sanitize'
import { isValidDateString } from '@/lib/date-utils'
import type { AttendanceStatus, UserRole } from '@/types/database'

type AttendanceEntry = {
  studentId: string
  status: AttendanceStatus
}

const VALID_STATUSES = new Set<AttendanceStatus>(['present', 'late', 'absent'])

function parseEntries(raw: unknown): AttendanceEntry[] {
  if (!Array.isArray(raw)) return []

  const deduped = new Map<string, AttendanceStatus>()

  for (const item of raw) {
    if (!item || typeof item !== 'object') continue

    const candidate = item as { studentId?: unknown; status?: unknown }
    if (typeof candidate.studentId !== 'string') continue
    if (typeof candidate.status !== 'string') continue

    const studentId = sanitizeUUID(candidate.studentId)
    if (!studentId) continue

    const status = candidate.status.toLowerCase().trim() as AttendanceStatus
    if (!VALID_STATUSES.has(status)) continue

    deduped.set(studentId, status)
  }

  return Array.from(deduped.entries()).map(([studentId, status]) => ({ studentId, status }))
}

async function requireTutorOrAdmin() {
  const supabase = await createServerClient()
  if (!supabase) {
    return {
      error: NextResponse.json({ error: 'Service unavailable' }, { status: 503 }),
    }
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) {
    return { error: NextResponse.json({ error: 'Unauthorized' }, { status: 401 }) }
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (!profile || !['tutor', 'admin'].includes(profile.role)) {
    return { error: NextResponse.json({ error: 'Forbidden' }, { status: 403 }) }
  }

  return { userId: user.id, role: profile.role as UserRole }
}

export async function POST(request: NextRequest) {
  const authResult = await requireTutorOrAdmin()
  if (authResult.error) return authResult.error

  const adminClient = createAdminClient()
  if (!adminClient) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  const db = adminClient as any

  let body: { batchId?: unknown; date?: unknown; entries?: unknown }
  try {
    body = (await request.json()) as { batchId?: unknown; date?: unknown; entries?: unknown }
  } catch {
    return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 })
  }

  const batchId = typeof body.batchId === 'string' ? sanitizeUUID(body.batchId) : null
  const date = typeof body.date === 'string' ? body.date.trim() : ''
  const entries = parseEntries(body.entries)

  if (!batchId) {
    return NextResponse.json({ error: 'Valid batchId is required' }, { status: 400 })
  }

  if (!isValidDateString(date)) {
    return NextResponse.json({ error: 'Valid date is required (YYYY-MM-DD)' }, { status: 400 })
  }

  if (entries.length === 0) {
    return NextResponse.json({ error: 'At least one attendance entry is required' }, { status: 400 })
  }

  const { data: batch, error: batchError } = await db
    .from('batches')
    .select('id, is_active')
    .eq('id', batchId)
    .maybeSingle()

  if (batchError) {
    return NextResponse.json({ error: batchError.message }, { status: 400 })
  }

  if (!batch) {
    return NextResponse.json({ error: 'Batch not found' }, { status: 404 })
  }

  if (!batch.is_active) {
    return NextResponse.json({ error: 'Cannot mark attendance for inactive batch' }, { status: 400 })
  }

  if (authResult.role === 'tutor') {
    const { data: assignment, error: assignmentError } = await db
      .from('batch_tutors')
      .select('id')
      .eq('batch_id', batchId)
      .eq('tutor_id', authResult.userId)
      .maybeSingle()

    if (assignmentError) {
      return NextResponse.json({ error: assignmentError.message }, { status: 400 })
    }

    if (!assignment) {
      return NextResponse.json(
        { error: 'You are not assigned to this batch' },
        { status: 403 }
      )
    }
  }

  const studentIds = entries.map((entry) => entry.studentId)

  const { data: activeEnrollments, error: enrollmentError } = await db
    .from('enrollments')
    .select('student_id')
    .eq('batch_id', batchId)
    .eq('is_active', true)

  if (enrollmentError) {
    return NextResponse.json({ error: enrollmentError.message }, { status: 400 })
  }

  const allowedStudentIds = new Set(
    (activeEnrollments || []).map((row: { student_id: string }) => row.student_id)
  )

  const invalidStudentIds = studentIds.filter((studentId) => !allowedStudentIds.has(studentId))
  if (invalidStudentIds.length > 0) {
    return NextResponse.json(
      {
        error: 'Some students are not actively enrolled in this batch',
        invalidStudentIds,
      },
      { status: 400 }
    )
  }

  const { data: existingRows, error: existingError } = await db
    .from('attendance')
    .select('student_id, status')
    .eq('batch_id', batchId)
    .eq('date', date)
    .in('student_id', studentIds)

  if (existingError) {
    return NextResponse.json({ error: existingError.message }, { status: 400 })
  }

  const existingStatusByStudent = new Map<string, AttendanceStatus>(
    (existingRows || []).map((row: { student_id: string; status: AttendanceStatus }) => [row.student_id, row.status])
  )

  const changedEntries = entries.filter(
    (entry) => existingStatusByStudent.get(entry.studentId) !== entry.status
  )

  const unchangedCount = entries.length - changedEntries.length

  if (changedEntries.length > 0) {
    const rowsToUpsert = changedEntries.map((entry) => ({
      student_id: entry.studentId,
      batch_id: batchId,
      date,
      status: entry.status,
      marked_by: authResult.userId,
    }))

    const { error: upsertError } = await db
      .from('attendance')
      .upsert(rowsToUpsert, { onConflict: 'student_id,batch_id,date' })

    if (upsertError) {
      return NextResponse.json({ error: upsertError.message }, { status: 500 })
    }
  }

  return NextResponse.json({
    success: true,
    summary: {
      totalRows: entries.length,
      changedRows: changedEntries.length,
      unchangedRows: unchangedCount,
      savedAt: new Date().toISOString(),
    },
  })
}
