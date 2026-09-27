import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { ratelimit } from '@/lib/rate-limit';
import { sanitizeInput, sanitizeUUID } from '@/lib/sanitize';
import { sendPushToUsers } from '@/lib/send-push';
import { createAdminClient } from '@/lib/supabase/admin';

/**
 * Send notification endpoint
 * Stores notifications in database and could send push notifications
 * For push notifications to work, you'd need web-push configured with VAPID keys
 */
export async function POST(request: NextRequest) {
  try {
    // Rate limiting
    const ip = request.headers.get('x-forwarded-for') || 'unknown';
    const rateLimitResult = await ratelimit.api(ip);
    
    if (!rateLimitResult.success) {
      return NextResponse.json(
        { error: 'Too many requests' },
        { status: 429 }
      );
    }

    const supabase = await createClient();
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      );
    }
    const { data: { user } } = await supabase.auth.getUser();

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      );
    }

    // Verify tutor or admin role
    const { data: profile } = await supabase
      .from('profiles')
      .select('role, full_name')
      .eq('id', user.id)
      .single();

    if (!profile || !['tutor', 'admin'].includes(profile.role)) {
      return NextResponse.json(
        { error: 'Only tutors and admins can send notifications' },
        { status: 403 }
      );
    }

    const body = await request.json();
    const { 
      title, 
      message, 
      recipients, // 'all', 'batch:{id}', 'student:{id}', 'family:{studentId}', 'role:{role}'
      type, // 'announcement', 'homework', 'test', 'payment', 'class'
      priority, // 'low', 'normal', 'high'
      relatedId, // Optional: related entity ID (homework_id, test_id, etc.)
      link // Optional: in-app deep link path, e.g. '/student/quizzes'
    } = body;

    // Only same-app relative paths; anything else falls back to the per-type default.
    const safeLink = typeof link === 'string' && /^\/[a-z0-9/_?=&.-]*$/i.test(link) && !link.startsWith('//') ? link.slice(0, 200) : null;

    // Validate required fields
    if (!title || !message) {
      return NextResponse.json(
        { error: 'Title and message are required' },
        { status: 400 }
      );
    }

    // Sanitize inputs
    const sanitizedTitle = sanitizeInput(title).slice(0, 100);
    const sanitizedMessage = sanitizeInput(message).slice(0, 500);

    // Determine recipient user IDs
    let recipientIds: string[] = [];
    
    if (recipients === 'all') {
      // All students (admins can do this)
      if (profile.role !== 'admin') {
        return NextResponse.json(
          { error: 'Only admins can send to all users' },
          { status: 403 }
        );
      }
      
      const { data: allStudents } = await supabase
        .from('profiles')
        .select('id')
        .eq('role', 'student');
      
      recipientIds = allStudents?.map(s => s.id) || [];
    } else if (recipients?.startsWith('batch:')) {
      // Batch students
      const batchId = recipients.replace('batch:', '');
      
      // Verify tutor has access to this batch
      if (profile.role === 'tutor') {
        const { data: tutorBatch } = await supabase
          .from('batch_tutors')
          .select('*')
          .eq('tutor_id', user.id)
          .eq('batch_id', batchId)
          .single();
        
        if (!tutorBatch) {
          return NextResponse.json(
            { error: 'You do not have access to this batch' },
            { status: 403 }
          );
        }
      }
      
      const { data: batchStudents } = await supabase
        .from('enrollments')
        .select('student_id')
        .eq('batch_id', batchId)
        .eq('is_active', true);
      
      recipientIds = batchStudents?.map(s => s.student_id) || [];
    } else if (recipients?.startsWith('student:')) {
      // Single student
      const studentId = recipients.replace('student:', '');
      recipientIds = [studentId];
    } else if (recipients?.startsWith('family:')) {
      // Student + linked parents who accept notifications (absentee alerts, report cards)
      const studentId = sanitizeUUID(recipients.replace('family:', ''));
      const adminClient = createAdminClient() as any;
      if (!studentId || !adminClient) {
        return NextResponse.json({ error: 'Invalid student' }, { status: 400 });
      }

      if (profile.role === 'tutor') {
        const { data: tutorBatches } = await adminClient.from('batch_tutors').select('batch_id').eq('tutor_id', user.id);
        const batchIds = (tutorBatches || []).map((b: { batch_id: string }) => b.batch_id);
        const { data: enrolled } = batchIds.length
          ? await adminClient.from('enrollments').select('id').eq('student_id', studentId).eq('is_active', true).in('batch_id', batchIds).limit(1)
          : { data: [] };
        if (!enrolled?.length) {
          return NextResponse.json({ error: 'This student is not in your batches' }, { status: 403 });
        }
      }

      const { data: links } = await adminClient
        .from('parent_student')
        .select('parent_id')
        .eq('student_id', studentId)
        .eq('can_receive_notifications', true);
      recipientIds = [studentId, ...((links || []) as { parent_id: string }[]).map((l) => l.parent_id)];
    } else if (recipients?.startsWith('role:')) {
      // Users by role (admin only)
      if (profile.role !== 'admin') {
        return NextResponse.json(
          { error: 'Only admins can send to roles' },
          { status: 403 }
        );
      }
      
      const role = recipients.replace('role:', '');
      const { data: roleUsers } = await supabase
        .from('profiles')
        .select('id')
        .eq('role', role);
      
      recipientIds = roleUsers?.map(u => u.id) || [];
    }

    if (recipientIds.length === 0) {
      return NextResponse.json(
        { error: 'No recipients found' },
        { status: 400 }
      );
    }

    // One destination for both the in-app row and the push, so a tap always lands somewhere.
    const pushUrlByType: Record<string, string> = {
      homework: '/student/homework',
      test: '/student/exams',
      payment: '/student/payments',
    };
    const resolvedLink = safeLink ?? pushUrlByType[type || ''] ?? '/student/notifications';

    // Create notifications in bulk
    const notifications = recipientIds.map(recipientId => ({
      user_id: recipientId,
      sender_id: user.id,
      sender_name: profile.full_name,
      title: sanitizedTitle,
      message: sanitizedMessage,
      type: type || 'announcement',
      priority: priority || 'normal',
      related_id: relatedId || null,
      link: resolvedLink,
      read: false,
      created_at: new Date().toISOString()
    }));

    const { error } = await supabase
      .from('notifications')
      .insert(notifications);

    if (error) {
      console.error('Error creating notifications:', error);
      return NextResponse.json(
        { error: 'Failed to send notifications' },
        { status: 500 }
      );
    }

    // Send actual push notifications to recipients with active subscriptions
    let pushSent = 0;
    let pushFailed = 0;
    try {
      const pushResult = await sendPushToUsers(recipientIds, {
        title: sanitizedTitle,
        body: sanitizedMessage,
        url: resolvedLink,
        tag: type || 'announcement',
        requireInteraction: priority === 'high',
      });
      pushSent = pushResult.sent;
      pushFailed = pushResult.failed;
    } catch (pushError) {
      console.error('Push delivery error:', pushError);
    }

    return NextResponse.json({
      success: true,
      message: `Notification sent to ${recipientIds.length} recipient(s)`,
      recipientCount: recipientIds.length,
      pushSent,
      pushFailed,
    });

  } catch (error) {
    console.error('Send notification error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}

/**
 * Get notifications for the authenticated user
 */
export async function GET(request: NextRequest) {
  try {
    const supabase = await createClient();
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      );
    }
    const { data: { user } } = await supabase.auth.getUser();

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      );
    }

    const { searchParams } = new URL(request.url);
    const unreadOnly = searchParams.get('unread') === 'true';
    const limit = parseInt(searchParams.get('limit') || '20');

    let query = supabase
      .from('notifications')
      .select('*')
      .eq('user_id', user.id)
      .order('created_at', { ascending: false })
      .limit(limit);

    if (unreadOnly) {
      query = query.eq('read', false);
    }

    const { data: notifications, error } = await query;

    if (error) {
      console.error('Error fetching notifications:', error);
      return NextResponse.json(
        { error: 'Failed to fetch notifications' },
        { status: 500 }
      );
    }

    // Get unread count
    const { count } = await supabase
      .from('notifications')
      .select('*', { count: 'exact', head: true })
      .eq('user_id', user.id)
      .eq('read', false);

    return NextResponse.json({
      notifications: notifications || [],
      unreadCount: count || 0
    });

  } catch (error) {
    console.error('Fetch notifications error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}

/**
 * Mark notifications as read
 */
export async function PATCH(request: NextRequest) {
  try {
    const supabase = await createClient();
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      );
    }
    const { data: { user } } = await supabase.auth.getUser();

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      );
    }

    const body = await request.json();
    const { notificationIds, markAll } = body;

    if (markAll) {
      // Mark all as read
      await supabase
        .from('notifications')
        .update({ read: true })
        .eq('user_id', user.id)
        .eq('read', false);
    } else if (notificationIds && Array.isArray(notificationIds)) {
      // Mark specific notifications as read
      await supabase
        .from('notifications')
        .update({ read: true })
        .eq('user_id', user.id)
        .in('id', notificationIds);
    } else {
      return NextResponse.json(
        { error: 'Provide notificationIds array or markAll: true' },
        { status: 400 }
      );
    }

    return NextResponse.json({
      success: true,
      message: 'Notifications marked as read'
    });

  } catch (error) {
    console.error('Mark notifications error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}
