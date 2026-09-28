import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeInput, sanitizeNumber, sanitizeUUID } from '@/lib/sanitize'

/** Google Drive calls can be slow under load; never beyond the plan limit. */
export const maxDuration = 60

type BatchSchedule = {
  days: string[]
  time: string
}

const VALID_DAYS = new Set([
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
])

async function requireAdmin() {
  const supabase = await createServerClient()
  if (!supabase) {
    return { error: NextResponse.json({ error: 'Service unavailable' }, { status: 503 }) }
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

  if (profile?.role !== 'admin') {
    return { error: NextResponse.json({ error: 'Forbidden' }, { status: 403 }) }
  }

  return { user }
}

function parseUuidArray(raw: unknown): string[] {
  if (!Array.isArray(raw)) return []

  const uniqueIds = new Set<string>()
  for (const value of raw) {
    if (typeof value !== 'string') continue
    const cleaned = sanitizeUUID(value)
    if (cleaned) {
      uniqueIds.add(cleaned)
    }
  }

  return Array.from(uniqueIds)
}

function normalizeSchedule(raw: unknown): BatchSchedule {
  if (!raw || typeof raw !== 'object') {
    return { days: [], time: '' }
  }

  const candidate = raw as { days?: unknown; time?: unknown }

  const days = Array.isArray(candidate.days)
    ? Array.from(
        new Set(
          candidate.days
            .map((day) => String(day).toLowerCase().trim())
            .filter((day) => VALID_DAYS.has(day))
        )
      )
    : []

  const time = typeof candidate.time === 'string' ? sanitizeInput(candidate.time).slice(0, 64) : ''

  return { days, time }
}

async function validateProfilesForRole(
  adminClient: any,
  ids: string[],
  role: 'student' | 'tutor'
) {
  if (!adminClient) {
    return { valid: false, error: 'Admin client unavailable', missingIds: ids }
  }

  if (ids.length === 0) {
    return { valid: true as const, missingIds: [] as string[] }
  }

  const { data, error } = await adminClient
    .from('profiles')
    .select('id')
    .in('id', ids)
    .eq('role', role)
    .eq('is_active', true)

  if (error) {
    return { valid: false as const, error: error.message, missingIds: ids }
  }

  const foundIds = new Set((data || []).map((item: { id: string }) => item.id))
  const missingIds = ids.filter((id) => !foundIds.has(id))

  return {
    valid: missingIds.length === 0,
    missingIds,
  }
}

async function syncTutorLinks(
  adminClient: any,
  batchId: string,
  tutorIds: string[]
) {
  if (!adminClient) {
    return { error: 'Admin client unavailable' }
  }

  const { error: removeError } = await adminClient
    .from('batch_tutors')
    .delete()
    .eq('batch_id', batchId)

  if (removeError) {
    return { error: removeError.message }
  }

  if (tutorIds.length === 0) {
    return { error: null }
  }

  const links = tutorIds.map((tutorId, index) => ({
    batch_id: batchId,
    tutor_id: tutorId,
    is_primary: index === 0,
  }))

  const { error: addError } = await adminClient
    .from('batch_tutors')
    .insert(links)

  if (addError) {
    return { error: addError.message }
  }

  return { error: null }
}

async function syncStudentLinks(
  adminClient: any,
  batchId: string,
  studentIds: string[]
) {
  if (!adminClient) {
    return { error: 'Admin client unavailable' }
  }

  const { data: existing, error: existingError } = await adminClient
    .from('enrollments')
    .select('id, student_id, is_active')
    .eq('batch_id', batchId)

  if (existingError) {
    return { error: existingError.message }
  }

  const current = (existing || []) as { id: string; student_id: string; is_active: boolean }[]
  const currentByStudent = new Map(current.map((item) => [item.student_id, item]))
  const selectedSet = new Set(studentIds)

  const nowIso = new Date().toISOString()
  const toInsert: { student_id: string; batch_id: string; is_active: boolean; enrolled_at: string }[] = []
  const toReactivateIds: string[] = []
  const toDeactivateIds: string[] = []

  for (const studentId of studentIds) {
    const existingItem = currentByStudent.get(studentId)

    if (!existingItem) {
      toInsert.push({
        student_id: studentId,
        batch_id: batchId,
        is_active: true,
        enrolled_at: nowIso,
      })
      continue
    }

    if (!existingItem.is_active) {
      toReactivateIds.push(existingItem.id)
    }
  }

  for (const existingItem of current) {
    if (existingItem.is_active && !selectedSet.has(existingItem.student_id)) {
      toDeactivateIds.push(existingItem.id)
    }
  }

  if (toInsert.length > 0) {
    const { error: insertError } = await adminClient
      .from('enrollments')
      .insert(toInsert)

    if (insertError) {
      return { error: insertError.message }
    }
  }

  if (toReactivateIds.length > 0) {
    const { error: reactivateError } = await adminClient
      .from('enrollments')
      .update({
        is_active: true,
        enrolled_at: nowIso,
      })
      .in('id', toReactivateIds)

    if (reactivateError) {
      return { error: reactivateError.message }
    }
  }

  if (toDeactivateIds.length > 0) {
    const { error: deactivateError } = await adminClient
      .from('enrollments')
      .update({ is_active: false })
      .in('id', toDeactivateIds)

    if (deactivateError) {
      return { error: deactivateError.message }
    }
  }

  return { error: null }
}

function buildPayload(body: Record<string, unknown>) {
  const name = sanitizeInput(typeof body.name === 'string' ? body.name : '')
  const standard = sanitizeInput(typeof body.standard === 'string' ? body.standard : '')
  const subject = sanitizeInput(typeof body.subject === 'string' ? body.subject : '')
  const resolvedStandard = standard || subject
  const description = sanitizeInput(typeof body.description === 'string' ? body.description : '')
  const capacity = sanitizeNumber(body.capacity, { min: 1, max: 500, default: 30 })
  const schedule = normalizeSchedule(body.schedule)
  const tutorIds = parseUuidArray(body.tutorIds)
  const studentIds = parseUuidArray(body.studentIds)

  return {
    name,
    standard: resolvedStandard,
    subject: resolvedStandard || 'General',
    description: description || null,
    capacity,
    schedule,
    tutorIds,
    studentIds,
  }
}

async function upsertBatchWithLinks(request: NextRequest, mode: 'create' | 'update') {
  const adminCheck = await requireAdmin()
  if (adminCheck.error) return adminCheck.error

  const adminClient = createAdminClient()
  if (!adminClient) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  const db = adminClient as any

  let body: Record<string, unknown>
  try {
    body = (await request.json()) as Record<string, unknown>
  } catch {
    return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 })
  }

  const payload = buildPayload(body)
  const batchId = mode === 'update' ? sanitizeUUID(typeof body.id === 'string' ? body.id : '') : null

  if (!payload.name || !payload.standard) {
    return NextResponse.json({ error: 'Batch name and standard are required' }, { status: 400 })
  }

  if (payload.tutorIds.length === 0) {
    return NextResponse.json({ error: 'At least one mentor must be assigned to a batch' }, { status: 400 })
  }

  if (mode === 'update' && !batchId) {
    return NextResponse.json({ error: 'Valid batch id is required for update' }, { status: 400 })
  }

  const tutorValidation = await validateProfilesForRole(db, payload.tutorIds, 'tutor')
  if (!tutorValidation.valid) {
    return NextResponse.json(
      {
        error: tutorValidation.error || 'Some selected tutors are missing or inactive',
        missingTutorIds: tutorValidation.missingIds,
      },
      { status: 400 }
    )
  }

  const studentValidation = await validateProfilesForRole(db, payload.studentIds, 'student')
  if (!studentValidation.valid && 'error' in studentValidation) {
    return NextResponse.json(
      {
        error: studentValidation.error || 'Some selected students are missing or inactive',
        missingStudentIds: studentValidation.missingIds,
      },
      { status: 400 }
    )
  }

  const skippedStudentIds = studentValidation.missingIds || []
  const validStudentIds = payload.studentIds.filter((id) => !skippedStudentIds.includes(id))
  const effectiveCapacity = Math.max(payload.capacity, validStudentIds.length, 1)

  let finalBatchId = batchId
  let createdNewBatch = false

  try {
    if (mode === 'create') {
      const { data: createdBatch, error: createError } = await db
        .from('batches')
        .insert({
          name: payload.name,
          subject: payload.subject,
          description: payload.description,
          capacity: effectiveCapacity,
          schedule: payload.schedule,
          is_active: true,
        })
        .select('id')
        .single()

      if (createError || !createdBatch) {
        return NextResponse.json({ error: createError?.message || 'Failed to create batch' }, { status: 400 })
      }

      finalBatchId = createdBatch.id
      createdNewBatch = true
    } else {
      const { data: existingBatch, error: batchLookupError } = await db
        .from('batches')
        .select('id')
        .eq('id', finalBatchId)
        .maybeSingle()

      if (batchLookupError || !existingBatch) {
        return NextResponse.json({ error: 'Batch not found' }, { status: 404 })
      }

      const { error: updateError } = await db
        .from('batches')
        .update({
          name: payload.name,
          subject: payload.subject,
          description: payload.description,
          capacity: effectiveCapacity,
          schedule: payload.schedule,
        })
        .eq('id', finalBatchId)

      if (updateError) {
        return NextResponse.json({ error: updateError.message }, { status: 400 })
      }
    }

    if (!finalBatchId) {
      return NextResponse.json({ error: 'Unable to resolve batch id' }, { status: 500 })
    }

    const tutorSync = await syncTutorLinks(db, finalBatchId, payload.tutorIds)
    if (tutorSync.error) {
      throw new Error(`Failed to sync tutors: ${tutorSync.error}`)
    }

    const studentSync = await syncStudentLinks(db, finalBatchId, validStudentIds)
    if (studentSync.error) {
      throw new Error(`Failed to sync students: ${studentSync.error}`)
    }

    return NextResponse.json({
      success: true,
      batchId: finalBatchId,
      message: mode === 'create' ? 'Batch created with mentor and student links' : 'Batch links updated successfully',
      summary: {
        tutorCount: payload.tutorIds.length,
        studentCount: validStudentIds.length,
      },
      skippedStudentIds,
    })
  } catch (error) {
    if (createdNewBatch && finalBatchId) {
      await db.from('batches').delete().eq('id', finalBatchId)
    }

    const errorMessage = error instanceof Error ? error.message : 'Failed to save batch links'
    return NextResponse.json({ error: errorMessage }, { status: 500 })
  }
}

export async function POST(request: NextRequest) {
  return upsertBatchWithLinks(request, 'create')
}

export async function PATCH(request: NextRequest) {
  return upsertBatchWithLinks(request, 'update')
}
