import { NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { addPrivateCacheHeaders } from '@/lib/api-cache'

type TutorSummary = {
  id: string
  full_name: string | null
  email: string
  role: string
  avatar_url: string | null
  show_read_receipts: boolean
  show_online_status: boolean
}

function buildFallbackTutors(
  tutorIds: string[],
  knownTutors: TutorSummary[]
): TutorSummary[] {
  const tutorMap = new Map(knownTutors.map((tutor) => [tutor.id, tutor]))

  return tutorIds
    .map((id, index) => {
      const known = tutorMap.get(id)
      if (known) {
        return known
      }

      return {
        id,
        full_name: `Tutor ${index + 1}`,
        email: 'Assigned tutor',
        role: 'tutor',
        avatar_url: null,
        show_read_receipts: true,
        show_online_status: true,
      }
    })
    .sort((a, b) => (a.full_name || '').localeCompare(b.full_name || ''))
}

export async function GET() {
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

  const { data: profile, error: profileError } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profileError || !profile) {
    return NextResponse.json({ error: 'Profile not found' }, { status: 404 })
  }

  if (!['student', 'admin'].includes(profile.role)) {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  }

  // Run the enrollment->batch_tutors lookup and recent-messages scan in parallel after authorization.
  const [batchTutorsResult, messagesResult] = await Promise.all([
    (async () => {
      const { data: enrollments, error: enrollmentError } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('student_id', user.id)
        .eq('is_active', true)

      if (enrollmentError) {
        return { tutorIds: [] as string[], error: enrollmentError }
      }

      const batchIds = [...new Set((enrollments || []).map((row: { batch_id: string }) => row.batch_id))]
      if (batchIds.length === 0) {
        return { tutorIds: [] as string[], error: null }
      }

      const { data: batchTutors, error: batchTutorError } = await supabase
        .from('batch_tutors')
        .select('tutor_id')
        .in('batch_id', batchIds)

      if (batchTutorError) {
        return { tutorIds: [] as string[], error: batchTutorError }
      }

      return {
        tutorIds: [...new Set((batchTutors || []).map((row: { tutor_id: string }) => row.tutor_id))],
        error: null,
      }
    })(),
    supabase
      .from('messages')
      .select('sender_id, receiver_id')
      .or(`sender_id.eq.${user.id},receiver_id.eq.${user.id}`)
      .order('created_at', { ascending: false })
      .limit(200),
  ])

  if (batchTutorsResult.error) {
    return NextResponse.json({ error: batchTutorsResult.error.message }, { status: 500 })
  }

  const tutorIds = batchTutorsResult.tutorIds
  const peerIdsFromChat = new Set<string>()
  for (const m of messagesResult.data || []) {
    const other = m.sender_id === user.id ? m.receiver_id : m.sender_id
    if (other && other !== user.id) peerIdsFromChat.add(other)
  }
  const allPeerIds = [...new Set([...tutorIds, ...peerIdsFromChat])]

  if (allPeerIds.length === 0) {
    return NextResponse.json({ data: [] as TutorSummary[] })
  }

  const readClient = createAdminClient()
  if (readClient) {
    const { data: tutors, error: tutorError } = await readClient
      .from('profiles')
      .select('id, full_name, email, role, avatar_url, show_read_receipts, show_online_status')
      .in('id', allPeerIds)
      .in('role', ['tutor', 'admin'])
      .eq('is_active', true)
      .order('full_name')

    if (!tutorError) {
      const response = NextResponse.json({ data: (tutors || []) as TutorSummary[] })
      return addPrivateCacheHeaders(response)
    }
  }

  const { data: visibleTutors } = await supabase
    .from('profiles')
    .select('id, full_name, email, role, avatar_url, show_read_receipts, show_online_status')
    .in('id', allPeerIds)
    .order('full_name', { ascending: true })

  const normalizedVisibleTutors = ((visibleTutors || []) as TutorSummary[]).filter(
    (tutor) => tutor.role === 'tutor' || tutor.role === 'admin'
  )

  const data = buildFallbackTutors(tutorIds, normalizedVisibleTutors)
  const response = NextResponse.json({ data })
  return addPrivateCacheHeaders(response)
}
