import { createClient } from '@/lib/supabase/server'
import { getCurrentUser } from '@/app/auth/actions'
import { NextResponse } from 'next/server'
import { sendPushToUsers } from '@/lib/send-push'

export async function POST(
  request: Request,
  { params }: { params: Promise<{ batchId: string }> }
) {
  try {
    const { batchId } = await params
    const { title, body } = await request.json()

    if (!title || !body) {
      return NextResponse.json(
        { error: 'Title and body are required' },
        { status: 400 }
      )
    }

    const user = await getCurrentUser()
    const supabase = await createClient()

    if (!user || !supabase) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    // 1. Verify tutor is assigned to this batch
    const { data: isAssigned, error: assignmentError } = await supabase
      .from('batch_tutors')
      .select('id')
      .eq('batch_id', batchId)
      .eq('tutor_id', user.id)
      .single()

    if (assignmentError || !isAssigned) {
      // Check if user is admin (admins can message any batch)
      const { data: profile } = await supabase
        .from('profiles')
        .select('role')
        .eq('id', user.id)
        .single()

      if (profile?.role !== 'admin') {
        return NextResponse.json(
          { error: 'You are not assigned to this batch' },
          { status: 403 }
        )
      }
    }

    // 2. Fetch all students enrolled in the batch
    const { data: allEnrollments, error: enrollError } = await supabase
      .from('enrollments')
      .select('student_id, is_active')
      .eq('batch_id', batchId)

    if (enrollError) {
      console.error('Error fetching enrollments:', enrollError)
      return NextResponse.json(
        { error: 'Failed to fetch students' },
        { status: 500 }
      )
    }

    if (!allEnrollments || allEnrollments.length === 0) {
      return NextResponse.json(
        { success: false, error: 'No students enrolled in this batch', message: 'No students enrolled in this batch' },
        { status: 400 }
      )
    }

    const activeEnrollments = allEnrollments.filter(e => e.is_active)
    const inactiveCount = allEnrollments.length - activeEnrollments.length
    const studentIds = activeEnrollments.map(e => e.student_id)

    if (studentIds.length === 0) {
      const noActive = `No active students to message. (${inactiveCount} inactive students found).`
      return NextResponse.json(
        {
          error: noActive,
          message: noActive,
          success: false,
          details: { total: allEnrollments.length, active: 0, inactive: inactiveCount },
        },
        { status: 400 }
      )
    }

    // 2.5 Save to messages table so they appear on student dashboard and chat
    // We do this first so the data is persisted even if push fails
    const { error: msgError } = await supabase
      .from('messages')
      .insert(
        studentIds.map(sid => ({
          sender_id: user.id,
          receiver_id: sid,
          text: `${title}\n\n${body}`,
          is_read: false,
        }))
      )

    if (msgError) {
      console.error('Error creating messages:', msgError)
      // We continue with push even if DB save fails, but we log it
    }

    // 3. Send push notifications
    const result = await sendPushToUsers(studentIds, {
      title,
      body,
      tag: 'batch-message',
      url: '/student/chat',
      data: {
        type: 'message',
      },
    })

    const totalActive = studentIds.length
    const sentCount = result.sent
    const missingSubCount = result.results.filter(r => r.error === 'No push subscription found').length
    const otherErrorCount = result.failed - missingSubCount

    // The chat message is the delivery; push is a best-effort nudge on top of it.
    let statusMessage = msgError
      ? `Message could not be saved. Push sent to ${sentCount} students.`
      : `Message sent to ${totalActive} students (push delivered to ${sentCount}).`

    if (sentCount < totalActive) {
      if (missingSubCount > 0) {
        statusMessage += ` ${missingSubCount} haven't enabled notifications.`
      }
      if (otherErrorCount > 0) {
        statusMessage += ` ${otherErrorCount} failed.`
      }
    }

    if (inactiveCount > 0) {
      statusMessage += ` (${inactiveCount} inactive ignored).`
    }

    return NextResponse.json({
      message: statusMessage,
      success: !msgError,
      ...(msgError ? { error: 'Failed to save the message for students' } : {}),
      messages: msgError ? 0 : totalActive,
      pushed: sentCount,
      details: {
        total: allEnrollments.length,
        active: totalActive,
        inactive: inactiveCount,
        sent: sentCount,
        missingSubscriptions: missingSubCount,
        otherErrors: otherErrorCount,
        results: result.results
      },
    }, { status: msgError ? 500 : 200 })
  } catch (error) {
    console.error('Batch messaging error:', error)
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    )
  }
}
