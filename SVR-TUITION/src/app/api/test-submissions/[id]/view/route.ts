import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import {
  getAccessMode,
  isCorrectedKind,
  resolveSubmissionFileResponse,
} from '@/lib/submission-file-view'
import type { UserRole } from '@/types/database'

type RouteContext = {
  params: Promise<{ id: string }>
}

export async function GET(request: NextRequest, context: RouteContext) {
  const params = await context.params
  const submissionId = params.id

  if (!submissionId) {
    return NextResponse.json({ error: 'Missing test submission id' }, { status: 400 })
  }

  const supabase = await createServerClient()
  if (!supabase) {
    return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) {
    return NextResponse.json({ error: 'Authentication required' }, { status: 401 })
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  const userRole = (profile?.role || 'student') as UserRole

  // RLS protects row access for own submissions/tutor batch/admin paths.
  const { data: submission } = await supabase
    .from('test_submissions')
    .select('id, file_url, file_name, corrected_file_url, corrected_file_name')
    .eq('id', submissionId)
    .maybeSingle()

  const corrected = isCorrectedKind(request)
  const storedUrl = corrected ? submission?.corrected_file_url : submission?.file_url
  if (!storedUrl || !storedUrl.trim()) {
    return NextResponse.json(
      { error: corrected ? 'Corrected file not found' : 'Test submission file not found' },
      { status: 404 }
    )
  }

  return resolveSubmissionFileResponse(request, {
    storedUrl,
    mode: getAccessMode(request),
    userId: user.id,
    userRole,
    downloadName: corrected ? submission?.corrected_file_name : submission?.file_name,
  })
}
