import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeUUID } from '@/lib/sanitize'

type SubmitHomeworkBody = {
  homeworkId?: string
  fileUrl?: string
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

  const body = (await request.json().catch(() => null)) as SubmitHomeworkBody | null
  const homeworkId = sanitizeUUID(body?.homeworkId ?? '')
  const fileUrl = typeof body?.fileUrl === 'string' ? body.fileUrl.trim() : ''

  if (!homeworkId || !fileUrl) {
    return NextResponse.json({ error: 'homeworkId and fileUrl are required' }, { status: 400 })
  }

  const { data: homework, error: homeworkError } = await supabase
    .from('homework')
    .select('id, batch_id, student_id')
    .eq('id', homeworkId)
    .single()

  if (homeworkError || !homework) {
    return NextResponse.json({ error: 'Homework not found' }, { status: 404 })
  }

  if (profile.role === 'student') {
    if (homework.student_id && homework.student_id !== user.id) {
      return NextResponse.json({ error: 'You are not assigned to this homework' }, { status: 403 })
    }

    if (!homework.student_id) {
      const { data: enrollment } = await supabase
        .from('enrollments')
        .select('id')
        .eq('student_id', user.id)
        .eq('batch_id', homework.batch_id)
        .eq('is_active', true)
        .maybeSingle()

      if (!enrollment) {
        return NextResponse.json({ error: 'You are not enrolled in this batch' }, { status: 403 })
      }
    }

  }

  // Admin writes bypass student RLS where configured; the server client keeps local/dev usable.
  const writeClient: any = createAdminClient() ?? supabase

  const { data: existingSubmissionData, error: existingError } = await writeClient
    .from('homework_submissions')
    .select('id, grade')
    .eq('homework_id', homeworkId)
    .eq('student_id', user.id)
    .maybeSingle()

  const existingSubmission = existingSubmissionData as { id: string; grade: string | null } | null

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
      .from('homework_submissions')
      .update({
        file_url: fileUrl,
        submitted_at: new Date().toISOString(),
      })
      .eq('id', existingSubmission.id)
      .select('id, homework_id, student_id, file_url, submitted_at, grade, feedback')
      .single()

    if (updateError || !updatedSubmission) {
      return NextResponse.json({ error: updateError?.message || 'Failed to update submission' }, { status: 500 })
    }

    return NextResponse.json({ data: updatedSubmission })
  }

  const { data: createdSubmission, error: createError } = await writeClient
    .from('homework_submissions')
    .insert({
      homework_id: homeworkId,
      student_id: user.id,
      file_url: fileUrl,
      submitted_at: new Date().toISOString(),
    })
    .select('id, homework_id, student_id, file_url, submitted_at, grade, feedback')
    .single()

  if (createError || !createdSubmission) {
    return NextResponse.json({ error: createError?.message || 'Failed to create submission' }, { status: 500 })
  }

  return NextResponse.json({ data: createdSubmission }, { status: 201 })
}
