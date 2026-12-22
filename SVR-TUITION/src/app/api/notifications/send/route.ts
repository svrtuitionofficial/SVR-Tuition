import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit';
import { sanitizeInput, sanitizeUUID } from '@/lib/sanitize';
import { sendPushToUsers } from '@/lib/send-push';
import { createAdminClient } from '@/lib/supabase/admin';
import { tutorManagesStudent } from '@/lib/tutor-scope';
import { addPrivateCacheHeaders } from '@/lib/api-cache';
import { runAfterResponse } from '@/lib/late-alerts';
import { dedupeRecipients, isDailyLimitError, isPaymentReminderMailerConfigured, sendNoticeEmail } from '@/lib/gmail-reminders';
import { categoryFor, shouldEmail } from '@/lib/notification-prefs';
import { isTransientError, runPool, withBackoff } from '@/lib/cron';
import { publicAppUrl } from '@/lib/app-url';

export const maxDuration = 60;

type Db = any;

/** Every row of a filtered profiles/enrollments query, 1000 per page (PostgREST caps a response at 1000 rows). */
async function allIds(build: (from: number, to: number) => PromiseLike<{ data: Array<Record<string, string>> | null; error: unknown }>, column: string) {
  const ids: string[] = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await build(from, from + 999);
    if (error) break;
    ids.push(...(data || []).map((r) => r[column]));
    if (!data || data.length < 1000) break;
  }
  return ids;
}

/** Parents linked to [studentIds] who accept notifications. */
async function linkedParents(db: Db, studentIds: string[]): Promise<string[]> {
  const chunks: string[][] = [];
  for (let i = 0; i < studentIds.length; i += 200) chunks.push(studentIds.slice(i, i + 200));
  const parents: string[] = [];
  await runPool(chunks, 3, async (part) => {
    const { data: links } = await db.from('parent_student').select('parent_id').in('student_id', part).eq('can_receive_notifications', true);
    parents.push(...((links || []) as Array<{ parent_id: string }>).map((l) => l.parent_id));
  });
  return parents;
}

/** Most targets one send may name (a family alert to every defaulter of a large centre). */
const MAX_TARGETS = 500;

/**
 * Emails the announcement to [userIds] (+ the linked parents of [parentsOfStudents]) through
 * Gmail: deliverable addresses only, per-category opt-outs respected, 3 at a time, stops on Gmail's daily limit.
 */
async function emailRecipients(db: Db, userIds: string[], parentsOfStudents: string[], mail: { title: string; message: string; category: ReturnType<typeof categoryFor>; link: string }) {
  let ids = [...new Set(userIds)];
  if (parentsOfStudents.length) {
    ids.push(...(await linkedParents(db, parentsOfStudents)));
    ids = [...new Set(ids)];
  }
  const idChunks: string[][] = [];
  for (let i = 0; i < ids.length; i += 200) idChunks.push(ids.slice(i, i + 200));
  const people: Array<{ email: string | null; is_active: boolean | null; notification_prefs?: unknown }> = [];
  await runPool(idChunks, 3, async (part) => {
    let { data, error } = await db.from('profiles').select('email, is_active, notification_prefs').in('id', part);
    if (error) ({ data, error } = await db.from('profiles').select('email, is_active').in('id', part)); // prefs not migrated
    people.push(...(data || []));
  });
  const to = dedupeRecipients(people.filter((p) => p.is_active !== false && shouldEmail(p.notification_prefs, mail.category)).map((p) => p.email));
  const appUrl = mail.link ? `${publicAppUrl()}${mail.link}` : null;
  let sent = 0;
  let stop = false;
  await runPool(to, 3, async (email) => {
    if (stop) return;
    try {
      await withBackoff(() => sendNoticeEmail({ to: email, subject: mail.title, text: mail.message, appUrl }), {
        retries: 2,
        isRetryable: (e) => isTransientError(e) && !isDailyLimitError(e),
      });
      sent++;
    } catch (e) {
      if (isDailyLimitError(e)) stop = true;
      else console.error('[notifications/send] email failed:', e instanceof Error ? e.message : e);
    }
  });
  console.log(`[notifications/send] emailed ${sent}/${to.length}${stop ? ' (stopped: Gmail daily limit)' : ''}`);
}

/**
 * Send notification endpoint: in-app rows + push to the recipients, optionally email.
 * Body: { title, message, recipients: Target | Target[], type?, priority?, relatedId?, link?,
 *         channels?: { email?: boolean }, includeParents?: boolean, announce?: boolean, audienceLabel?: string }
 * Target: 'all' (every student) | 'batch:{id}' | 'student:{id}' | 'family:{studentId}' | 'role:{role}'. Several
 * targets are merged, so nobody is notified twice. includeParents also sends the in-app row and push to the linked
 * parents of the students reached ('family:' always does). announce keeps the send in the sender's history.
 * Tutors may only target their own batches and students; 'all' and 'role:' are admin only.
 */
export async function POST(request: NextRequest) {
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

    const body = await request.json().catch(() => null);
    if (!body || typeof body !== 'object') {
      return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 });
    }
    const {
      title,
      message,
      recipients, // 'all', 'batch:{id}', 'student:{id}', 'family:{studentId}', 'role:{role}'
      type, // 'announcement', 'homework', 'test', 'payment', 'class'
      priority, // 'low', 'normal', 'high'
      relatedId, // Optional: related entity ID (homework_id, test_id, etc.)
      link, // Optional: in-app deep link path, e.g. '/student/quizzes'
      channels, // Optional: { email?: boolean } (default: in-app + push only)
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

    const wantsEmail = channels?.email === true;
    const adminClient = createAdminClient() as Db;

    // Cross-instance cap on bulk sends per sender (absentee alerts are one call per absentee); email is scarcer
    // (Gmail's daily quota). Fails open until 20260930_api_rate_limits.sql is applied.
    const sendLimit = await dbRateLimit(adminClient, `notify:${user.id}`, 300, 3600);
    if (!sendLimit.success) return tooManyRequests(sendLimit);
    if (wantsEmail) {
      const emailLimit = await dbRateLimit(adminClient, `notify-email:${user.id}`, 30, 3600);
      if (!emailLimit.success) return tooManyRequests(emailLimit, 'Too many email announcements this hour. Please try again later.');
    }

    // Sanitize inputs
    const sanitizedTitle = sanitizeInput(title).slice(0, 100);
    const sanitizedMessage = sanitizeInput(message).slice(0, 500);

    // Determine recipient user IDs. Each target is checked; ids are merged so nobody is notified twice.
    const targets = [...new Set((Array.isArray(recipients) ? recipients : [recipients]).filter((r): r is string => typeof r === 'string' && r.length > 0))];
    if (targets.length > MAX_TARGETS) {
      return NextResponse.json({ error: `Choose at most ${MAX_TARGETS} recipients at a time` }, { status: 400 });
    }
    const includeParents = body.includeParents === true;
    const ids = new Set<string>();
    // Students whose linked parents get the in-app row and the push too.
    const parentsOf = new Set<string>();
    // Students whose linked parents are only added to the email (batch and student targets without includeParents).
    const emailParentsOf = new Set<string>();
    const addStudents = (students: string[], emailParents: boolean) => {
      for (const s of students) {
        ids.add(s);
        if (includeParents) parentsOf.add(s);
        else if (emailParents) emailParentsOf.add(s);
      }
    };

    // A tutor's own students, read once however many targets a bulk alert names.
    let ownStudents: Promise<Set<string>> | null = null;
    const managesStudent = (studentId: string): Promise<boolean> => {
      if (targets.length === 1) return tutorManagesStudent(supabase, user.id, studentId);
      ownStudents ??= (async () => {
        const db = adminClient ?? supabase;
        const { data: links } = await db.from('batch_tutors').select('batch_id').eq('tutor_id', user.id);
        const batchIds = ((links || []) as Array<{ batch_id: string }>).map((l) => l.batch_id);
        if (!batchIds.length) return new Set<string>();
        return new Set(await allIds((from, to) => db.from('enrollments').select('student_id').eq('is_active', true).in('batch_id', batchIds).order('student_id').range(from, to), 'student_id'));
      })();
      return ownStudents.then((set) => set.has(studentId));
    };

    for (const target of targets) {
      if (target === 'all') {
        // All students (admins can do this)
        if (profile.role !== 'admin') {
          return NextResponse.json(
            { error: 'Only admins can send to all users' },
            { status: 403 }
          );
        }
        addStudents(await allIds((from, to) => supabase.from('profiles').select('id').eq('role', 'student').order('id').range(from, to), 'id'), false);
      } else if (target.startsWith('batch:')) {
        // Batch students
        const batchId = sanitizeUUID(target.replace('batch:', ''));
        if (!batchId) {
          return NextResponse.json({ error: 'Invalid batch' }, { status: 400 });
        }

        // Verify tutor has access to this batch
        if (profile.role === 'tutor') {
          const { data: tutorBatch } = await supabase
            .from('batch_tutors')
            .select('id')
            .eq('tutor_id', user.id)
            .eq('batch_id', batchId)
            .maybeSingle();

          if (!tutorBatch) {
            return NextResponse.json(
              { error: 'You do not have access to this batch' },
              { status: 403 }
            );
          }
        }

        addStudents(await allIds((from, to) => supabase.from('enrollments').select('student_id').eq('batch_id', batchId).eq('is_active', true).order('student_id').range(from, to), 'student_id'), true);
      } else if (target.startsWith('student:')) {
        // Single student
        const studentId = sanitizeUUID(target.replace('student:', ''));
        if (!studentId) {
          return NextResponse.json({ error: 'Invalid student' }, { status: 400 });
        }
        if (profile.role === 'tutor' && !(await managesStudent(studentId))) {
          return NextResponse.json({ error: 'This student is not in your batches' }, { status: 403 });
        }
        addStudents([studentId], true);
      } else if (target.startsWith('family:')) {
        // Student + linked parents who accept notifications (absentee alerts, report cards)
        const studentId = sanitizeUUID(target.replace('family:', ''));
        if (!studentId || !adminClient) {
          return NextResponse.json({ error: 'Invalid student' }, { status: 400 });
        }
        if (profile.role === 'tutor' && !(await managesStudent(studentId))) {
          return NextResponse.json({ error: 'This student is not in your batches' }, { status: 403 });
        }
        ids.add(studentId);
        parentsOf.add(studentId);
      } else if (target.startsWith('role:')) {
        // Users by role (admin only)
        if (profile.role !== 'admin') {
          return NextResponse.json(
            { error: 'Only admins can send to roles' },
            { status: 403 }
          );
        }

        const role = target.replace('role:', '');
        for (const id of await allIds((from, to) => supabase.from('profiles').select('id').eq('role', role as never).order('id').range(from, to), 'id')) ids.add(id);
      }
    }

    if (parentsOf.size && adminClient) {
      for (const parent of await linkedParents(adminClient, [...parentsOf])) ids.add(parent);
    }
    const recipientIds = [...ids];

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

    // Create notifications in bulk (500 rows per insert keeps each statement small for large audiences)
    const createdAt = new Date().toISOString();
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
      created_at: createdAt
    }));

    for (let i = 0; i < notifications.length; i += 500) {
      const { error } = await supabase
        .from('notifications')
        .insert(notifications.slice(i, i + 500));

      if (error) {
        console.error('Error creating notifications:', error);
        return NextResponse.json(
          { error: 'Failed to send notifications' },
          { status: 500 }
        );
      }
    }

    // Push (batched lookups, Expo 100 per request, bounded pools)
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

    // Email goes out after the response (Gmail is slow: ~1 s a message).
    const emailQueued = wantsEmail && isPaymentReminderMailerConfigured() && !!adminClient;
    if (emailQueued) {
      const category = categoryFor(type || 'announcement', resolvedLink, priority);
      runAfterResponse(() =>
        emailRecipients(adminClient, recipientIds, [...emailParentsOf], { title: sanitizedTitle, message: sanitizedMessage, category, link: resolvedLink })
      );
    }

    // Composer sends are kept for the sender's history; alerts fired by other screens are not announcements.
    if (body.announce === true && adminClient) {
      const { error: historyError } = await adminClient.from('announcements').insert({
        sender_id: user.id,
        sender_name: profile.full_name,
        sender_role: profile.role,
        title: sanitizedTitle,
        message: sanitizedMessage,
        recipients: targets,
        audience_label: typeof body.audienceLabel === 'string' ? sanitizeInput(body.audienceLabel).slice(0, 200) : null,
        type: type || 'announcement',
        priority: priority || 'normal',
        include_parents: includeParents,
        emailed: emailQueued,
        recipient_count: recipientIds.length,
      });
      // 20261001_announcements.sql not applied yet: the send itself already succeeded.
      if (historyError) console.warn('[notifications/send] history not saved:', historyError.message);
    }

    return NextResponse.json({
      success: true,
      message: `Notification sent to ${recipientIds.length} recipient(s)`,
      recipientCount: recipientIds.length,
      pushSent,
      pushFailed,
      ...(wantsEmail ? { emailQueued } : {}),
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
    const requested = parseInt(searchParams.get('limit') || '20');
    const limit = Number.isFinite(requested) ? Math.min(Math.max(requested, 1), 100) : 20;

    let query = supabase
      .from('notifications')
      .select('*')
      .eq('user_id', user.id)
      .order('created_at', { ascending: false })
      .limit(limit);

    if (unreadOnly) {
      query = query.eq('read', false);
    }

    // Independent: list + unread count in parallel.
    const [{ data: notifications, error }, { count }] = await Promise.all([
      query,
      supabase
        .from('notifications')
        .select('id', { count: 'exact', head: true })
        .eq('user_id', user.id)
        .eq('read', false),
    ]);

    if (error) {
      console.error('Error fetching notifications:', error);
      return NextResponse.json(
        { error: 'Failed to fetch notifications' },
        { status: 500 }
      );
    }

    return addPrivateCacheHeaders(NextResponse.json({
      notifications: notifications || [],
      unreadCount: count || 0
    }));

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
      // Mark specific notifications as read (bounded: one statement, no giant URL)
      await supabase
        .from('notifications')
        .update({ read: true })
        .eq('user_id', user.id)
        .in('id', notificationIds.slice(0, 500));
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
