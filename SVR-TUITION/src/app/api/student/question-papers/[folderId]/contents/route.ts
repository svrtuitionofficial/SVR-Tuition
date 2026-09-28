import { NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { listFolderContents, isDescendantOfAny } from '@/lib/google-drive'
import { addPrivateCacheHeaders } from '@/lib/api-cache'

/** Google Drive calls can be slow under load; never beyond the plan limit. */
export const maxDuration = 60

export async function GET(
  req: Request,
  { params }: { params: Promise<{ folderId: string }> }
) {
  try {
    const { folderId } = await params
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

    // 2. Get all assigned root folder Drive IDs for this student
    let query = supabase
      .from('question_paper_assignments')
      .select('folder:question_paper_folders!inner(drive_folder_id)')

    if (batchIds.length > 0) {
      query = query.or(`student_id.eq.${session.user.id},batch_id.in.(${batchIds.join(',')})`)
    } else {
      query = query.eq('student_id', session.user.id)
    }

    const { data: assignments, error: assignError } = await query

    if (assignError) throw assignError

    const rootFolderIds = assignments
      ?.map((a: any) => a.folder?.drive_folder_id)
      .filter(Boolean) as string[] || []

    if (rootFolderIds.length === 0) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    // 3. Security: verify the requested folderId is an assigned root or a descendant of one
    const hasAccess = await isDescendantOfAny(folderId, rootFolderIds)

    if (!hasAccess) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    // 4. List contents (subfolders + files)
    const contents = await listFolderContents(folderId)

    const response = NextResponse.json(contents)
    return addPrivateCacheHeaders(response)
  } catch (error: any) {
    console.error('[API] Error listing folder contents for student:', error)
    return NextResponse.json({ error: error.message || 'Internal Server Error' }, { status: 500 })
  }
}
