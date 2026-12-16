import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { sanitizeUUID } from '@/lib/sanitize'
import {
  getAccessMode,
  isCorrectedKind,
  resolveSubmissionFileResponse,
} from '@/lib/submission-file-view'
import type { UserRole } from '@/types/database'

export async function GET(
  request: NextRequest,
  { params }: { params: Promise<{ id: string }> }
) {
  const resolvedParams = await params
  const submissionId = sanitizeUUID(resolvedParams.id)
  if (!submissionId) {
    return NextResponse.json({ error: 'Invalid submission id' }, { status: 400 })
  }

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

  if (!profile || !['tutor', 'admin'].includes(profile.role)) {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  }

  const { data: submission, error: submissionError } = await supabase
    .from('homework_submissions')
    .select('id, file_url, corrected_file_url, corrected_file_name, homework_id')
    .eq('id', submissionId)
    .single()

  if (submissionError || !submission) {
    return NextResponse.json({ error: 'Submission not found' }, { status: 404 })
  }

  const { data: homework } = await supabase
    .from('homework')
    .select('batch_id')
    .eq('id', submission.homework_id)
    .maybeSingle()

  const homeworkBatchId = homework?.batch_id || null

  if (profile.role === 'tutor') {
    if (!homeworkBatchId) {
      return NextResponse.json({ error: 'Invalid submission record' }, { status: 400 })
    }

    const { data: assignment } = await supabase
      .from('batch_tutors')
      .select('id')
      .eq('batch_id', homeworkBatchId)
      .eq('tutor_id', user.id)
      .maybeSingle()

    if (!assignment) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }
  }

  const corrected = isCorrectedKind(request)
  const storedUrl = corrected ? submission.corrected_file_url : submission.file_url
  if (!storedUrl || !storedUrl.trim()) {
    return NextResponse.json(
      { error: corrected ? 'Corrected file not found' : 'Submission file not found' },
      { status: 404 }
    )
  }

  return resolveSubmissionFileResponse(request, {
    storedUrl,
    mode: getAccessMode(request),
    userId: user.id,
    userRole: profile.role as UserRole,
    downloadName: corrected ? submission.corrected_file_name : null,
  })
}
