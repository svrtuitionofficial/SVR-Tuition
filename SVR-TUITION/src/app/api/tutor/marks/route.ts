import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'

export async function GET(request: NextRequest) {
  const supabase = await createServerClient()
  if (!supabase) return NextResponse.json({ error: 'Supabase not configured' }, { status: 500 })

  const { data: { user }, error: authError } = await supabase.auth.getUser()
  if (authError || !user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }

  const { searchParams } = new URL(request.url)
  const examId = searchParams.get('examId')

  if (!examId) {
    return NextResponse.json({ error: 'Exam ID is required' }, { status: 400 })
  }

  const { data, error } = await supabase
    .from('marks')
    .select('*')
    .eq('exam_id', examId)

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 })
  }

  return NextResponse.json(data)
}

export async function POST(request: NextRequest) {
  const supabase = await createServerClient()
  if (!supabase) return NextResponse.json({ error: 'Supabase not configured' }, { status: 500 })

  const { data: { user }, error: authError } = await supabase.auth.getUser()
  if (authError || !user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }

  // Verify tutor role
  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profile?.role !== 'tutor' && profile?.role !== 'admin') {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  }

  try {
    const body = await request.json()
    const { examId, marks } = body

    if (!examId || !Array.isArray(marks)) {
      return NextResponse.json({ error: 'Invalid request body' }, { status: 400 })
    }

    // Use admin client for batch operations to ensure consistency
    const adminSupabase = createAdminClient()
    if (!adminSupabase) {
      return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
    }

    // Cast to any to avoid strict Supabase type inference issues with select columns
    const db = adminSupabase as any

    // 1. Get existing marks for this exam to compare (optional but good for history)
    const { data: existingMarks } = await db
      .from('marks')
      .select('id, student_id, score, remarks')
      .eq('exam_id', examId)

    const existingMap = new Map(
      (existingMarks || []).map((m: any) => [m.student_id, m])
    )

    // 2. Prepare upsert data
    const upsertData = marks.map((m: any) => ({
      exam_id: examId,
      student_id: m.studentId,
      score: m.score,
      remarks: m.remarks || null,
      marksheet_url: m.marksheetUrl || null,
      marksheet_file_name: m.marksheetFileName || null,
      marksheet_photos: m.marksheetPhotos || null,
      graded_by: user.id,
      updated_at: new Date().toISOString(),
    }))

    // 3. Perform upsert
    const { error: upsertError } = await db
      .from('marks')
      .upsert(upsertData, { 
        onConflict: 'exam_id,student_id' 
      })

    if (upsertError) {
      console.error('Upsert error:', upsertError)
      return NextResponse.json({ error: upsertError.message }, { status: 500 })
    }

    // 4. Record history for changes
    const historyData = marks
      .map((m: any) => {
        const existing = existingMap.get(m.studentId) as any
        // Only record if score or remarks changed
        if (existing && existing.score === m.score && existing.remarks === m.remarks) {
          return null
        }

        return {
          marks_id: existing?.id || '00000000-0000-0000-0000-000000000000',
          exam_id: examId,
          student_id: m.studentId,
          old_score: existing?.score ?? null,
          new_score: m.score,
          old_remarks: existing?.remarks ?? null,
          new_remarks: m.remarks || null,
          changed_by: user.id,
          change_reason: existing ? 'Update' : 'Initial Entry'
        }
      })
      .filter(Boolean)

    if (historyData.length > 0) {
      await db.from('marks_history').insert(historyData)
    }

    // 5. Handle deleted marks (if any)
    const { deletedStudentIds } = body
    if (Array.isArray(deletedStudentIds) && deletedStudentIds.length > 0) {
      // Delete from marks (marks_history is just logs, so we leave it or delete if needed)
      // Since marks_history is tied to exam_id and student_id, it's better to keep it as audit
      await db.from('marks')
        .delete()
        .eq('exam_id', examId)
        .in('student_id', deletedStudentIds)
    }

    return NextResponse.json({ success: true })
  } catch (err) {
    console.error('API Error:', err)
    return NextResponse.json({ error: 'Internal Server Error' }, { status: 500 })
  }
}

export async function DELETE(request: NextRequest) {
  const supabase = await createServerClient()
  if (!supabase) return NextResponse.json({ error: 'Supabase not configured' }, { status: 500 })

  const { data: { user }, error: authError } = await supabase.auth.getUser()
  if (authError || !user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }

  // Verify tutor role
  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profile?.role !== 'tutor' && profile?.role !== 'admin') {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  }

  const { searchParams } = new URL(request.url)
  const examId = searchParams.get('examId')
  const deleteTestPaper = searchParams.get('deleteTestPaper') === 'true'

  if (!examId) {
    return NextResponse.json({ error: 'Exam ID is required' }, { status: 400 })
  }

  const adminSupabase = createAdminClient()
  if (!adminSupabase) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  try {
    // 1. Get exam info first to check for linked test paper
    const { data: examData } = await adminSupabase
      .from('exams')
      .select('name, description')
      .eq('id', examId)
      .single()
    
    const exam = examData as { name: string; description: string | null } | null

    // 2. Delete history records
    await adminSupabase.from('marks_history').delete().eq('exam_id', examId)
    
    // 3. Delete marks records
    await adminSupabase.from('marks').delete().eq('exam_id', examId)
    
    // 4. Delete the exam itself
    const { error: examDeleteError } = await adminSupabase.from('exams').delete().eq('id', examId)
    if (examDeleteError) throw examDeleteError

    // 5. If requested and linked to a test paper, delete the test paper as well
    if (deleteTestPaper) {
      // Check both description (new standard) and name (legacy) for the prefixes: [TP: or [linked_test_paper:
      const match = (exam?.description?.match(/\[(?:TP|linked_test_paper):([^\]]+)\]/) || 
                     exam?.name?.match(/\[(?:TP|linked_test_paper):([^\]]+)\]/))
      
      if (match && match[1]) {
        const testPaperId = match[1]
        await adminSupabase.from('test_papers').delete().eq('id', testPaperId)
      }
    }

    return NextResponse.json({ success: true })
  } catch (err: any) {
    console.error('Delete error:', err)
    return NextResponse.json({ error: err.message || 'Failed to delete result' }, { status: 500 })
  }
}
