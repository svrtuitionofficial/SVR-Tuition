import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'

/**
 * Notify tutors when a student submits an answer sheet.
 * Creates in-app notifications for all tutors assigned to the batch.
 */
export async function POST(request: NextRequest) {
  try {
    const supabase = await createClient()
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      )
    }

    const { data: { user } } = await supabase.auth.getUser()
    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      )
    }

    const body = await request.json()
    const { testPaperId, testPaperTitle, studentName, submissionId } = body

    if (!testPaperId || !testPaperTitle) {
      return NextResponse.json(
        { error: 'Test paper ID and title are required' },
        { status: 400 }
      )
    }

    // Get the test paper to find the batch
    const { data: testPaper } = await supabase
      .from('test_papers')
      .select('batch_id, title')
      .eq('id', testPaperId)
      .single()

    if (!testPaper) {
      return NextResponse.json(
        { error: 'Test paper not found' },
        { status: 404 }
      )
    }

    // Get all tutors assigned to this batch
    let tutorIds: string[] = []
    
    if (testPaper.batch_id) {
      const { data: batchTutors } = await supabase
        .from('batch_tutors')
        .select('tutor_id')
        .eq('batch_id', testPaper.batch_id)

      tutorIds = batchTutors?.map(bt => bt.tutor_id) || []
    }

    // Also get the uploader of the test paper (they should be notified too)
    const { data: uploaderData } = await supabase
      .from('test_papers')
      .select('uploaded_by')
      .eq('id', testPaperId)
      .single()

    if (uploaderData?.uploaded_by && !tutorIds.includes(uploaderData.uploaded_by)) {
      tutorIds.push(uploaderData.uploaded_by)
    }

    if (tutorIds.length === 0) {
      // No tutors to notify, but still success
      return NextResponse.json({
        success: true,
        message: 'No tutors to notify',
        recipientCount: 0
      })
    }

    // Create notifications for each tutor
    const notifications = tutorIds.map(tutorId => ({
      user_id: tutorId,
      sender_id: user.id,
      sender_name: studentName || 'Student',
      title: '📝 New Answer Sheet Submitted',
      message: `${studentName || 'A student'} has submitted their answer sheet for "${testPaperTitle}". Click to review and grade.`,
      type: 'test',
      priority: 'high',
      related_id: submissionId || testPaperId,
      read: false,
      created_at: new Date().toISOString()
    }))

    const { error: insertError } = await supabase
      .from('notifications')
      .insert(notifications)

    if (insertError) {
      console.error('Error creating notifications:', insertError)
      // Don't fail the whole process, just log the error
      return NextResponse.json({
        success: true,
        message: 'Submission recorded, but notifications may have failed',
        recipientCount: 0,
        warning: insertError.message
      })
    }

    return NextResponse.json({
      success: true,
      message: `Notified ${tutorIds.length} tutor(s)`,
      recipientCount: tutorIds.length
    })

  } catch (error) {
    console.error('Notification error:', error)
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    )
  }
}
