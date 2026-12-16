import { NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { dispatchAssignmentPush } from '@/lib/assignment-push'
import { runAfterResponse } from '@/lib/late-alerts'

export async function POST() {
  const db = await createClient()
  const user = db && (await db.auth.getUser()).data.user
  if (!db || !user) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  const { data: profile } = await db.from('profiles').select('role').eq('id', user.id).single()
  if (!profile || !['admin', 'tutor'].includes(profile.role)) return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  runAfterResponse(dispatchAssignmentPush)
  return NextResponse.json({ queued: true })
}
