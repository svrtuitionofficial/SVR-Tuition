import { dispatchAssignmentPush } from '@/lib/assignment-push'
import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeInput, sanitizeUUID, sanitizeUrl } from '@/lib/sanitize'
import { isGoogleConfigured } from '@/lib/google-auth'
import { runSync } from '@/lib/sheets-sync'
import { runAfterResponse } from '@/lib/late-alerts'
import { isValidDateString } from '@/lib/date-utils'
import type { UserRole } from '@/types/database'

/** Google Drive calls can be slow under load; never beyond the plan limit. */
export const maxDuration = 60

function normalizeFileUrl(raw: unknown): string | null {
  if (typeof raw !== 'string') return null

  const trimmed = raw.trim()
  if (!trimmed) return null

  if (
    trimmed.startsWith('/api/files/view?token=') ||
    trimmed.startsWith('/api/files/download?token=')
  ) {
    return trimmed
  }

  return sanitizeUrl(trimmed)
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
    return {
      error: NextResponse.json({ error: 'Unauthorized' }, { status: 401 }),
    }
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (!profile || !['tutor', 'admin'].includes(profile.role)) {
    return {
      error: NextResponse.json({ error: 'Forbidden' }, { status: 403 }),
    }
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

  let body: {
    title?: unknown
    description?: unknown
    batchId?: unknown
    studentId?: unknown
    dueDate?: unknown
    homeworkType?: unknown
    fileUrl?: unknown
  }

  try {
    body = (await request.json()) as {
      title?: unknown
      description?: unknown
      batchId?: unknown
      studentId?: unknown
      dueDate?: unknown
      homeworkType?: unknown
      fileUrl?: unknown
    }
  } catch {
    return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 })
  }

  const title = typeof body.title === 'string' ? sanitizeInput(body.title).trim() : ''
  const description = typeof body.description === 'string' ? sanitizeInput(body.description).trim() : ''
  const batchId = typeof body.batchId === 'string' ? sanitizeUUID(body.batchId) : null
  const studentId = typeof body.studentId === 'string' ? sanitizeUUID(body.studentId) : null
  const dueDate = typeof body.dueDate === 'string' ? body.dueDate.trim() : ''
  const homeworkType = typeof body.homeworkType === 'string' && ['study', 'write'].includes(body.homeworkType)
    ? body.homeworkType
    : 'study'
  const fileUrl = normalizeFileUrl(body.fileUrl)

  if (!title) {
    return NextResponse.json({ error: 'Homework title is required' }, { status: 400 })
  }

  if (!batchId) {
    return NextResponse.json({ error: 'Valid batchId is required' }, { status: 400 })
  }

  if (body.studentId && !studentId) {
    return NextResponse.json({ error: 'Invalid studentId' }, { status: 400 })
  }

  if (dueDate && !isValidDateString(dueDate)) {
    return NextResponse.json({ error: 'Invalid dueDate format' }, { status: 400 })
  }

  if (body.fileUrl && !fileUrl) {
    return NextResponse.json({ error: 'Invalid attachment URL' }, { status: 400 })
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
    return NextResponse.json({ error: 'Cannot assign homework to inactive batch' }, { status: 400 })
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
      return NextResponse.json({ error: 'You are not assigned to this batch' }, { status: 403 })
    }
  }

  if (studentId) {
    const { data: studentProfile, error: studentProfileError } = await db
      .from('profiles')
      .select('id, role, is_active')
      .eq('id', studentId)
      .maybeSingle()

    if (studentProfileError) {
      return NextResponse.json({ error: studentProfileError.message }, { status: 400 })
    }

    if (!studentProfile || studentProfile.role !== 'student' || !studentProfile.is_active) {
      return NextResponse.json({ error: 'Selected student is invalid or inactive' }, { status: 400 })
    }

    const { data: enrollment, error: enrollmentError } = await db
      .from('enrollments')
      .select('id')
      .eq('student_id', studentId)
      .eq('batch_id', batchId)
      .eq('is_active', true)
      .maybeSingle()

    if (enrollmentError) {
      return NextResponse.json({ error: enrollmentError.message }, { status: 400 })
    }

    if (!enrollment) {
      return NextResponse.json({ error: 'Selected student is not active in the selected batch' }, { status: 400 })
    }
  }

  const dueDateValue = dueDate ? `${dueDate}T23:59:59.000Z` : null

  const { data: createdHomework, error: insertError } = await db
    .from('homework')
    .insert({
      title,
      description: description || null,
      batch_id: batchId,
      student_id: studentId,
      due_date: dueDateValue,
      homework_type: homeworkType,
      file_url: fileUrl,
      created_by: authResult.userId,
    })
    .select('id, title, batch_id, student_id, due_date, file_url, created_at')
    .single()

  if (insertError || !createdHomework) {
    return NextResponse.json({ error: insertError?.message || 'Failed to create homework' }, { status: 500 })
  }

  runAfterResponse(dispatchAssignmentPush)

  // Sheets resync is slow: run it after the response so a client timeout never triggers a duplicate retry.
  if (isGoogleConfigured()) {
    runAfterResponse(() => Promise.allSettled([runSync('homework'), runSync('dashboard')]))
  }

  return NextResponse.json({ success: true, homework: createdHomework })
}
