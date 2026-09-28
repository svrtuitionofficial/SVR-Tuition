import { timingSafeEqual } from 'node:crypto'
import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeUUID } from '@/lib/sanitize'
import { getTodayIST, isValidDateString } from '@/lib/date-utils'
import { lateAlertsFor, runAfterResponse, sendLateAlerts } from '@/lib/late-alerts'
import type { AttendanceStatus, UserRole } from '@/types/database'

type AttendanceEntry = {
  studentId: string
  status: AttendanceStatus
  /** Optional register note (e.g. 'Approved leave'); undefined keeps whatever note the row already has. */
  note?: string
  /** Minutes late (1..600), only for status 'late'; every other status clears it. */
  lateMinutes: number | null
}

const MAX_NOTE_LENGTH = 200
const MAX_LATE_MINUTES = 600

const VALID_STATUSES = new Set<AttendanceStatus>(['present', 'late', 'absent'])

const INVALID_LATE_MINUTES = 'lateMinutes must be a whole number of minutes between 1 and 600'
const FUTURE_DATE = 'Attendance cannot be marked for a future date'

function parseEntries(raw: unknown): AttendanceEntry[] | { error: string } {
  if (!Array.isArray(raw)) return []

  const deduped = new Map<string, AttendanceEntry>()

  for (const item of raw) {
    if (!item || typeof item !== 'object') continue

    const candidate = item as { studentId?: unknown; status?: unknown; note?: unknown; lateMinutes?: unknown }
    if (typeof candidate.studentId !== 'string') continue
    if (typeof candidate.status !== 'string') continue

    const studentId = sanitizeUUID(candidate.studentId)
    if (!studentId) continue

    const status = candidate.status.toLowerCase().trim() as AttendanceStatus
    if (!VALID_STATUSES.has(status)) continue

    let lateMinutes: number | null = null
    if (status === 'late' && candidate.lateMinutes !== undefined && candidate.lateMinutes !== null) {
      const m = candidate.lateMinutes
      if (typeof m !== 'number' || !Number.isInteger(m) || m < 1 || m > MAX_LATE_MINUTES) return { error: INVALID_LATE_MINUTES }
      lateMinutes = m
    }

    const note = typeof candidate.note === 'string' ? candidate.note.trim().slice(0, MAX_NOTE_LENGTH) : undefined
    deduped.set(studentId, { studentId, status, lateMinutes, ...(note ? { note } : {}) })
  }

  return Array.from(deduped.values())
}

type DbError = { code?: string; message?: string } | null

/** Class QR tables not deployed yet (20260929_class_qr.sql): behave as before the feature. */
function isMissingTable(error: DbError) {
  const message = error?.message || ''
  return !!error && (error.code === '42P01' || error.code === 'PGRST205' || message.includes('Could not find the table') || /relation .* does not exist/.test(message))
}

/** attendance.late_minutes / updated_at / updated_by not deployed yet (20260930_attendance_late.sql). */
function isMissingColumn(error: DbError) {
  return !!error && (error.code === '42703' || error.code === 'PGRST204' || /column .* does not exist|Could not find the '.*' column/i.test(error.message || ''))
}

const INVALID_QR = 'This class QR code is not valid anymore. Scan the latest printed code.'

type QrCheck = { response: NextResponse } | { checkinQrId: string | null }

/**
 * Printed class QR (`body.classQr = {id, secret}`) is optional: a tutor may scan it or mark attendance without it.
 * A code that IS sent must be active, match its secret and be for this batch (or the whole centre), so a stale
 * printout is noticed (403). Missing tables = the migration has not run: no QR rules at all.
 */
async function checkClassQr(db: any, raw: unknown, batchId: string): Promise<QrCheck> {
  if (raw === undefined || raw === null) return { checkinQrId: null }
  const forbidden = (error: string): QrCheck => ({ response: NextResponse.json({ error }, { status: 403 }) })

  const qr = raw as { id?: unknown; secret?: unknown }
  const id = typeof qr.id === 'string' ? sanitizeUUID(qr.id) : null
  const secret = typeof qr.secret === 'string' ? qr.secret : ''
  if (!id || !secret) return forbidden(INVALID_QR)

  const { data: code, error } = await db
    .from('class_qr_codes')
    .select('id, batch_id, secret, is_active')
    .eq('id', id)
    .maybeSingle()
  if (error) {
    if (isMissingTable(error)) return { checkinQrId: null }
    return { response: NextResponse.json({ error: error.message }, { status: 500 }) }
  }

  const a = Buffer.from(String(code?.secret ?? ''))
  const b = Buffer.from(secret)
  if (!code || !code.is_active || a.length !== b.length || !timingSafeEqual(a, b)) return forbidden(INVALID_QR)
  if (code.batch_id && code.batch_id !== batchId) return forbidden('This class QR code is for a different batch')
  return { checkinQrId: code.id }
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

/**
 * POST { batchId, date, entries: [{ studentId, status, note?, lateMinutes? }], classQr?: { id, secret } }
 *
 * Tutors (their own batches) and admins (any batch) may save today or ANY past date; future dates are rejected.
 * The class QR is optional; every tutor save is logged in attendance_checkins ('save' with the QR, 'manual'
 * without). Students who newly turn up late (or whose late minutes change) get an in-app + push + email alert to
 * them and their linked parents, sent after the response.
 */
export async function POST(request: NextRequest) {
  const authResult = await requireTutorOrAdmin()
  if (authResult.error) return authResult.error

  const adminClient = createAdminClient()
  if (!adminClient) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  const db = adminClient as any
  const isAdmin = authResult.role === 'admin'

  let body: { batchId?: unknown; date?: unknown; entries?: unknown; classQr?: unknown }
  try {
    body = (await request.json()) as { batchId?: unknown; date?: unknown; entries?: unknown; classQr?: unknown }
  } catch {
    return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 })
  }

  const batchId = typeof body.batchId === 'string' ? sanitizeUUID(body.batchId) : null
  const date = typeof body.date === 'string' ? body.date.trim() : ''
  const parsed = parseEntries(body.entries)

  if (!batchId) {
    return NextResponse.json({ error: 'Valid batchId is required' }, { status: 400 })
  }

  if (!isValidDateString(date)) {
    return NextResponse.json({ error: 'Valid date is required (YYYY-MM-DD)' }, { status: 400 })
  }

  if (date > getTodayIST()) {
    return NextResponse.json({ error: FUTURE_DATE }, { status: 400 })
  }

  if (!Array.isArray(parsed)) {
    return NextResponse.json({ error: parsed.error }, { status: 400 })
  }
  const entries = parsed

  if (entries.length === 0) {
    return NextResponse.json({ error: 'At least one attendance entry is required' }, { status: 400 })
  }

  const { data: batch, error: batchError } = await db
    .from('batches')
    .select('id, name, is_active')
    .eq('id', batchId)
    .maybeSingle()

  if (batchError) {
    return NextResponse.json({ error: batchError.message }, { status: 400 })
  }

  if (!batch) {
    return NextResponse.json({ error: 'Batch not found' }, { status: 404 })
  }

  // Admins fix registers of any batch (also one closed since); tutors mark their active batches.
  if (!batch.is_active && !isAdmin) {
    return NextResponse.json({ error: 'Cannot mark attendance for inactive batch' }, { status: 400 })
  }

  if (!isAdmin) {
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

  const qrCheck = await checkClassQr(db, body.classQr, batchId)
  if ('response' in qrCheck) return qrCheck.response

  const studentIds = entries.map((entry) => entry.studentId)

  // Admins may correct past registers of students who have since left the batch.
  let enrollmentQuery = db.from('enrollments').select('student_id').eq('batch_id', batchId)
  if (!isAdmin) enrollmentQuery = enrollmentQuery.eq('is_active', true)
  const { data: activeEnrollments, error: enrollmentError } = await enrollmentQuery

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

  const selectExisting = (columns: string) => db.from('attendance').select(columns).eq('batch_id', batchId).eq('date', date).in('student_id', studentIds)
  let hasLateColumn = true
  let { data: existingRows, error: existingError } = await selectExisting('student_id, status, notes, late_minutes')
  if (isMissingColumn(existingError)) {
    hasLateColumn = false
    ;({ data: existingRows, error: existingError } = await selectExisting('student_id, status, notes'))
  }

  if (existingError) {
    return NextResponse.json({ error: existingError.message }, { status: 400 })
  }

  type ExistingRow = { student_id: string; status: AttendanceStatus; notes: string | null; late_minutes?: number | null }
  const existingByStudent = new Map<string, ExistingRow>(
    ((existingRows || []) as ExistingRow[]).map((row) => [row.student_id, row])
  )

  const changedEntries = entries.filter((entry) => {
    const existing = existingByStudent.get(entry.studentId)
    return (
      existing?.status !== entry.status ||
      (hasLateColumn && (existing?.late_minutes ?? null) !== entry.lateMinutes) ||
      (entry.note !== undefined && entry.note !== (existing?.notes ?? undefined))
    )
  })

  const unchangedCount = entries.length - changedEntries.length

  if (changedEntries.length > 0) {
    const now = new Date().toISOString()
    const baseRows = changedEntries.map((entry) => ({
      student_id: entry.studentId,
      batch_id: batchId,
      date,
      status: entry.status,
      // Every row carries the same keys (PostgREST bulk upsert); an entry without a note keeps the stored one.
      notes: entry.note ?? existingByStudent.get(entry.studentId)?.notes ?? null,
      marked_by: authResult.userId,
    }))
    const upsert = (rows: object[]) => db.from('attendance').upsert(rows, { onConflict: 'student_id,batch_id,date' })

    let { error: upsertError } = hasLateColumn
      ? await upsert(
          baseRows.map((row, i) => ({ ...row, late_minutes: changedEntries[i].lateMinutes, updated_at: now, updated_by: authResult.userId }))
        )
      : await upsert(baseRows)
    // Late-minutes migration not applied yet: save exactly as before.
    if (hasLateColumn && isMissingColumn(upsertError)) {
      ;({ error: upsertError } = await upsert(baseRows))
    }

    if (upsertError) {
      return NextResponse.json({ error: upsertError.message }, { status: 500 })
    }

    const alerts = lateAlertsFor(changedEntries, existingByStudent)
    if (alerts.length) {
      runAfterResponse(() =>
        sendLateAlerts(db, { batchId, batchName: batch.name || 'class', date, alerts, senderId: authResult.userId })
      )
    }
  }

  // Audit trail only (admin sees QR-verified vs manual saves): the register is already saved, so a failed log row
  // must not fail the request.
  if (qrCheck.checkinQrId || !isAdmin) {
    const { error: checkinError } = await db.from('attendance_checkins').insert({
      qr_id: qrCheck.checkinQrId,
      batch_id: batchId,
      tutor_id: authResult.userId,
      checkin_date: getTodayIST(),
      source: qrCheck.checkinQrId ? 'save' : 'manual',
    })
    if (checkinError) console.error('attendance_checkins insert failed', checkinError.message)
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
