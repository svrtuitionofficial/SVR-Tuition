import { NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { addPrivateCacheHeaders } from '@/lib/api-cache'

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

    // 1. Get the student's active batches
    const { data: enrollments } = await supabase
      .from('enrollments')
      .select('batch_id')
      .eq('student_id', session.user.id)
      .eq('is_active', true)

    const batchIds = enrollments?.map(e => e.batch_id).filter(Boolean) || []

    // 2. Get assigned folders for the student or their batches
    let query = supabase
      .from('question_paper_assignments')
      .select(`
        *,
        folder:question_paper_folders(*)
      `)

    if (batchIds.length > 0) {
      query = query.or(`student_id.eq.${session.user.id},batch_id.in.(${batchIds.join(',')})`)
    } else {
      query = query.eq('student_id', session.user.id)
    }

    const { data: assignments, error } = await query

    if (error) throw error

    // Deduplicate folders if assigned to both student and their batch
    const foldersMap = new Map()
    assignments?.forEach((a: any) => {
      if (a.folder) {
        foldersMap.set(a.folder.drive_folder_id, a.folder)
      }
    })

    const response = NextResponse.json({ folders: Array.from(foldersMap.values()) })
    return addPrivateCacheHeaders(response)
  } catch (error: any) {
    console.error('[API] Error fetching student question papers:', error)
    return NextResponse.json({ error: error.message || 'Internal Server Error' }, { status: 500 })
  }
}
