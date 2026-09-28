import { NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { listSubfolders } from '@/lib/google-drive'
import { getQuestionPapersFolderId } from '@/lib/google-config'

/** Google Drive calls can be slow under load; never beyond the plan limit. */
export const maxDuration = 60

export async function GET() {
  try {
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    }
    const { data: { session } } = await supabase.auth.getSession()

    if (!session) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    // Check if user is admin
    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', session.user.id)
      .single()

    if (profile?.role !== 'admin') {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    const rootFolderId = getQuestionPapersFolderId()
    const folders = await listSubfolders(rootFolderId)

    return NextResponse.json({ folders })
  } catch (error: any) {
    console.error('[API] Error listing Drive folders:', error)
    return NextResponse.json({ error: error.message || 'Internal Server Error' }, { status: 500 })
  }
}
