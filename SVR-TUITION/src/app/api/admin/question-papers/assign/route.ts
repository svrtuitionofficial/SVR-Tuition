import { NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'

export async function POST(req: Request) {
  try {
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    }
    const { data: { session } } = await supabase.auth.getSession()

    if (!session) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', session.user.id)
      .single()

    if (profile?.role !== 'admin') {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    const { driveFolderId, name, description, targetType, targetId } = await req.json()

    if (!driveFolderId || !name || !targetType || !targetId) {
      return NextResponse.json({ error: 'Missing required fields' }, { status: 400 })
    }

    if (targetType !== 'batch' && targetType !== 'student') {
      return NextResponse.json({ error: 'Invalid assignment target type' }, { status: 400 })
    }

    // 1. Ensure folder exists in question_paper_folders without relying on ON CONFLICT constraints.
    const { data: existingFolder, error: existingFolderError } = await supabase
      .from('question_paper_folders')
      .select('id, drive_folder_id, name, description')
      .eq('drive_folder_id', driveFolderId)
      .maybeSingle()

    if (existingFolderError) throw existingFolderError

    let folder = existingFolder

    if (!folder) {
      const { data: createdFolder, error: createFolderError } = await supabase
        .from('question_paper_folders')
        .insert({
          drive_folder_id: driveFolderId,
          name,
          description,
        })
        .select('id, drive_folder_id, name, description')
        .single()

      if (createFolderError) throw createFolderError
      folder = createdFolder
    } else {
      const shouldUpdateFolder =
        folder.name !== name ||
        (folder.description ?? null) !== (description ?? null)

      if (shouldUpdateFolder) {
        const { data: updatedFolder, error: updateFolderError } = await supabase
          .from('question_paper_folders')
          .update({
            name,
            description,
          })
          .eq('id', folder.id)
          .select('id, drive_folder_id, name, description')
          .single()

        if (updateFolderError) throw updateFolderError
        folder = updatedFolder
      }
    }

    if (!folder) {
      throw new Error('Unable to resolve question paper folder')
    }

    // 2. Create assignment idempotently without ON CONFLICT dependency.
    let existingAssignmentQuery = supabase
      .from('question_paper_assignments')
      .select('id')
      .eq('folder_id', folder.id)

    if (targetType === 'batch') {
      existingAssignmentQuery = existingAssignmentQuery
        .eq('batch_id', targetId)
        .is('student_id', null)
    } else {
      existingAssignmentQuery = existingAssignmentQuery
        .eq('student_id', targetId)
        .is('batch_id', null)
    }

    const { data: existingAssignment, error: existingAssignmentError } = await existingAssignmentQuery
      .limit(1)
      .maybeSingle()

    if (existingAssignmentError) throw existingAssignmentError

    if (!existingAssignment) {
      const assignmentPayload =
        targetType === 'batch'
          ? { folder_id: folder.id, batch_id: targetId, student_id: null }
          : { folder_id: folder.id, batch_id: null, student_id: targetId }

      const { error: insertAssignmentError } = await supabase
        .from('question_paper_assignments')
        .insert(assignmentPayload)

      if (insertAssignmentError) throw insertAssignmentError
    }

    return NextResponse.json({ success: true, folder })
  } catch (error: any) {
    console.error('[API] Error assigning question paper:', error)
    return NextResponse.json({ error: error.message || 'Internal Server Error' }, { status: 500 })
  }
}

export async function DELETE(req: Request) {
  try {
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    }
    const { data: { session } } = await supabase.auth.getSession()

    if (!session) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', session.user.id)
      .single()

    if (profile?.role !== 'admin') {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    const { searchParams } = new URL(req.url)
    const assignmentId = searchParams.get('id')

    if (!assignmentId) {
      return NextResponse.json({ error: 'Missing assignment ID' }, { status: 400 })
    }

    const { error } = await supabase
      .from('question_paper_assignments')
      .delete()
      .eq('id', assignmentId)

    if (error) throw error

    return NextResponse.json({ success: true })
  } catch (error: any) {
    console.error('[API] Error deleting assignment:', error)
    return NextResponse.json({ error: error.message || 'Internal Server Error' }, { status: 500 })
  }
}
