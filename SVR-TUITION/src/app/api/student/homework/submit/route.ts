import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sanitizeUUID } from '@/lib/sanitize'
import { sendPushToUsers } from '@/lib/send-push'

/** Google Drive calls can be slow under load; never beyond the plan limit. */
export const maxDuration = 60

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

  const submissionColumns = 'id, homework_id, student_id, file_url, submitted_at, grade, feedback'
  const { data: existingSubmissionData, error: existingError } = await writeClient
    .from('homework_submissions')
    .select(submissionColumns)
    .eq('homework_id', homeworkId)
    .eq('student_id', user.id)
    .maybeSingle()

  const existingSubmission = existingSubmissionData as { id: string; grade: string | null; file_url: string | null } | null

  if (existingError) {
    return NextResponse.json({ error: existingError.message }, { status: 500 })
  }

  // A lost response can cause the offline queue to replay a saved upload.
  if (existingSubmission?.file_url === fileUrl) {
    return NextResponse.json({ data: existingSubmission })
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
      .or('grade.is.null,grade.eq.')
      .select(submissionColumns)
      .maybeSingle()

    if (updateError) {
      return NextResponse.json({ error: 'Failed to update submission' }, { status: 500 })
    }
    if (!updatedSubmission) {
      return NextResponse.json({ error: 'Submission changed during this request. Refresh before resubmitting.' }, { status: 409 })
    }

    await notifyBatchTutors(writeClient, homework.batch_id, user.id, homeworkId, true)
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

  await notifyBatchTutors(writeClient, homework.batch_id, user.id, homeworkId, false)
  return NextResponse.json({ data: createdSubmission }, { status: 201 })
}

/** Push + in-app notification to every tutor of the batch. Never fails the submission. */
async function notifyBatchTutors(client: any, batchId: string | null, studentId: string, homeworkId: string, resubmit: boolean) {
  if (!batchId) return
  try {
    const [{ data: tutors }, { data: student }, { data: hw }] = await Promise.all([
      client.from('batch_tutors').select('tutor_id').eq('batch_id', batchId),
      client.from('profiles').select('full_name').eq('id', studentId).single(),
      client.from('homework').select('title').eq('id', homeworkId).single(),
    ])
    const tutorIds: string[] = (tutors || []).map((t: { tutor_id: string }) => t.tutor_id)
    if (tutorIds.length === 0) return
    const title = resubmit ? 'Homework resubmitted' : 'New homework submission'
    const message = `${student?.full_name || 'A student'} submitted "${hw?.title || 'homework'}"`
    await client.from('notifications').insert(
      tutorIds.map((id) => ({ user_id: id, sender_id: studentId, sender_name: student?.full_name || null, title, message, type: 'homework', priority: 'normal', related_id: homeworkId, read: false }))
    )
    await sendPushToUsers(tutorIds, { title, body: message, url: '/tutor/homework', tag: 'homework-submission' })
  } catch (err) {
    console.error('notifyBatchTutors failed:', err)
  }
}
