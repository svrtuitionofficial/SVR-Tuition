import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeUUID } from '@/lib/sanitize'

/** Google Drive calls can be slow under load; never beyond the plan limit. */
export const maxDuration = 60

type SubmitTestSubmissionBody = {
  testPaperId?: string
  fileUrl?: string
  fileName?: string
}

function isStudentEligibleForPaper(
  paper: { batch_id: string | null; student_id: string | null },
  userId: string,
  enrollmentExists: boolean
): boolean {
  if (paper.student_id && paper.student_id === userId) return true
  if (paper.student_id && paper.student_id !== userId) return false
  return enrollmentExists
}

export async function POST(request: NextRequest) {
  const supabase = await createServerClient()
  if (!supabase) {
    return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (!profile || !['student', 'admin'].includes(profile.role)) {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  }

  const body = (await request.json().catch(() => null)) as SubmitTestSubmissionBody | null
  const testPaperId = sanitizeUUID(body?.testPaperId ?? '')
  const fileUrl = typeof body?.fileUrl === 'string' ? body.fileUrl.trim() : ''
  const fileName = typeof body?.fileName === 'string' ? body.fileName.trim() : ''

  if (!testPaperId || !fileUrl) {
    return NextResponse.json({ error: 'testPaperId and fileUrl are required' }, { status: 400 })
  }

  const { data: paper, error: paperError } = await supabase
    .from('test_papers')
    .select('id, batch_id, student_id, test_type')
    .eq('id', testPaperId)
    .single()

  if (paperError || !paper) {
    return NextResponse.json({ error: 'Test paper not found' }, { status: 404 })
  }

  if (profile.role === 'student') {
    let enrollmentExists = false

    if (paper.batch_id) {
      const { data: enrollment } = await supabase
        .from('enrollments')
        .select('id')
        .eq('student_id', user.id)
        .eq('batch_id', paper.batch_id)
        .eq('is_active', true)
        .maybeSingle()

      enrollmentExists = !!enrollment
    }

    if (!isStudentEligibleForPaper(paper, user.id, enrollmentExists)) {
      return NextResponse.json({ error: 'You are not eligible to submit this test paper' }, { status: 403 })
    }

    if (paper.test_type === 'tuition') {
      return NextResponse.json(
        { error: 'This is a tuition test. Submission is not required.' },
        { status: 403 }
      )
    }
  }

  const writeClient: any = createAdminClient() ?? supabase

  const { data: existingSubmission, error: existingError } = await writeClient
    .from('test_submissions')
    .select('id, grade')
    .eq('test_paper_id', testPaperId)
    .eq('student_id', user.id)
    .maybeSingle()

  if (existingError) {
    return NextResponse.json({ error: existingError.message }, { status: 500 })
  }

  if (existingSubmission?.grade) {
    return NextResponse.json(
      { error: 'Submission is locked after grading and cannot be modified' },
      { status: 403 }
    )
  }

  if (existingSubmission) {
    const { data: updatedSubmission, error: updateError } = await writeClient
      .from('test_submissions')
      .update({
        file_url: fileUrl,
        file_name: fileName || null,
        submitted_at: new Date().toISOString(),
      })
      .eq('id', existingSubmission.id)
      .select('id, test_paper_id, student_id, file_url, file_name, submitted_at, grade, feedback')
      .single()

    if (updateError || !updatedSubmission) {
      return NextResponse.json({ error: updateError?.message || 'Failed to update test submission' }, { status: 500 })
    }

    return NextResponse.json({ data: updatedSubmission })
  }

  const { data: createdSubmission, error: createError } = await writeClient
    .from('test_submissions')
    .insert({
      test_paper_id: testPaperId,
      student_id: user.id,
      file_url: fileUrl,
      file_name: fileName || null,
      submitted_at: new Date().toISOString(),
    })
    .select('id, test_paper_id, student_id, file_url, file_name, submitted_at, grade, feedback')
    .single()

  if (createError || !createdSubmission) {
    return NextResponse.json({ error: createError?.message || 'Failed to create test submission' }, { status: 500 })
  }

  return NextResponse.json({ data: createdSubmission }, { status: 201 })
}
