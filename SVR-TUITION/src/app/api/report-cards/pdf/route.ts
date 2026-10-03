import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { getViewer } from '@/lib/report-card/auth'
import { isNotFutureMonth, isValidMonth, loadReportCardData, type Db } from '@/lib/report-card/data'
import { signReportCardLink, verifyReportCardLink } from '@/lib/report-card/link'
import { buildReportCardPdf } from '@/lib/report-card/pdf'
import { readMonth } from '@/lib/report-card/roster'
import { canViewReportCard } from '@/lib/report-card/scope'
import { reportCardFileName } from '@/lib/report-card/send'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/** Where the app lives, for the shareable PDF link. */
function appOrigin(request: NextRequest): string {
  const configured = process.env.NEXT_PUBLIC_APP_URL?.trim()
  if (configured && /^https?:\/\//.test(configured)) return configured.replace(/\/+$/, '')
  return request.nextUrl.origin
}

/** Admin: anyone. Student: self. Parent: a linked student. Tutor: a student of one of their batches. */
async function viewerMayView(db: Db, role: string | null, viewerId: string, studentId: string): Promise<boolean> {
  if (role === 'admin' || viewerId === studentId) return true
  let parentLinked = false
  let tutorManages = false
  if (role === 'parent') {
    const { data } = await db.from('parent_student').select('student_id').eq('parent_id', viewerId).eq('student_id', studentId).limit(1).maybeSingle()
    parentLinked = !!data
  } else if (role === 'tutor') {
    const { data: links } = await db.from('batch_tutors').select('batch_id').eq('tutor_id', viewerId)
    const batchIds = ((links ?? []) as Array<{ batch_id: string }>).map((l) => l.batch_id)
    if (batchIds.length) {
      const { data } = await db.from('enrollments').select('id').eq('student_id', studentId).eq('is_active', true).in('batch_id', batchIds).limit(1).maybeSingle()
      tutorManages = !!data
    }
  }
  return canViewReportCard(role, viewerId, studentId, { parentLinked, tutorManages })
}

/**
 * GET /api/report-cards/pdf?studentId=&month=&year=[&format=json][&download=1][&token=]
 * The student's monthly report card as a PDF (or, with format=json, its headline numbers plus a 30-day link).
 * Signed in: admin, the student, a linked parent or a tutor of the student. With a signed `token` (the link
 * shared on WhatsApp / in the app): nobody needs to sign in.
 */
export async function GET(request: NextRequest) {
  const q = request.nextUrl.searchParams
  const token = q.get('token')
  const claims = token ? verifyReportCardLink(token) : null
  if (token && !claims) return NextResponse.json({ error: 'This report card link has expired. Ask the tutor for a new one.' }, { status: 401 })

  let db: Db
  let studentId: string
  let month: number
  let year: number
  if (claims) {
    const admin = createAdminClient()
    if (!admin) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    db = admin as unknown as Db
    ;({ studentId, month, year } = claims)
  } else {
    const viewer = await getViewer()
    if (viewer instanceof NextResponse) return viewer
    studentId = (q.get('studentId') ?? '').trim()
    ;({ month, year } = readMonth({ month: q.get('month') ?? undefined, year: q.get('year') ?? undefined }))
    if (!studentId) return NextResponse.json({ error: 'studentId is required' }, { status: 400 })
    if (!isValidMonth(month, year)) return NextResponse.json({ error: 'Choose a valid month' }, { status: 400 })
    if (!isNotFutureMonth(month, year)) return NextResponse.json({ error: 'Report cards cannot be made for a future month' }, { status: 400 })
    db = viewer.admin
    if (!(await viewerMayView(db, viewer.role, viewer.userId, studentId))) {
      return NextResponse.json({ error: 'You cannot view this report card' }, { status: 403 })
    }
  }

  try {
    const data = await loadReportCardData(db, studentId, month, year)
    if (!data) return NextResponse.json({ error: 'Student not found' }, { status: 404 })

    if (q.get('format') === 'json') {
      const signed = signReportCardLink({ studentId, month, year })
      const link = signed ? `${appOrigin(request)}/api/report-cards/pdf?token=${encodeURIComponent(signed)}` : ''
      return NextResponse.json(
        {
          link,
          studentName: data.studentName,
          monthLabel: data.monthLabel,
          feeStatus: data.fee.label,
          grade: data.grade,
          summary: data.summary,
          attendancePercent: data.attendance.percent,
          averagePercent: data.overallPercent,
          lateCount: data.attendance.late,
          lateMinutes: data.attendance.lateMinutes,
          month,
          year,
          studentId,
        },
        { headers: { 'Cache-Control': 'private, no-store' } }
      )
    }

    const pdf = await buildReportCardPdf(data)
    const disposition = q.get('download') === '1' ? 'attachment' : 'inline'
    return new NextResponse(Buffer.from(pdf), {
      status: 200,
      headers: {
        'Content-Type': 'application/pdf',
        'Content-Length': String(pdf.byteLength),
        'Content-Disposition': `${disposition}; filename="${reportCardFileName(data)}"`,
        'Cache-Control': 'private, no-store',
      },
    })
  } catch (error) {
    console.error('[report-cards] pdf failed:', error)
    return NextResponse.json({ error: error instanceof Error ? error.message : 'Could not build the report card' }, { status: 500 })
  }
}
