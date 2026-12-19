set local lock_timeout = '2s';
set local statement_timeout = '25s';
set local search_path = public, pg_catalog;
-- Trigger invocation does not require direct API execution grants.
revoke execute on function public.guard_tutor_payment_update(),
    public.log_payment_audit(),
    public.finance_touch_updated_at(),
    public.guard_leave_request_update(),
    public.revision_quiz_schedules_touch() from public, anon, authenticated;
revoke execute on function public.has_message_with(uuid), public.update_daily_analytics() from public, anon;
alter function public.learning_uuid(text) set search_path = pg_catalog, pg_temp;
alter function public.learning_int(text) set search_path = pg_catalog, pg_temp;
alter function public.learning_num(text) set search_path = pg_catalog, pg_temp;
alter function public.quiz_points_for(numeric) set search_path = pg_catalog, pg_temp;
alter function public.streak_display(integer,date,integer,date) set search_path = pg_catalog, pg_temp;
alter function public.audit_trim(jsonb) set search_path = pg_catalog, pg_temp;

-- Keep invoker rights and the same IST day boundaries.
CREATE OR REPLACE FUNCTION public.update_daily_analytics()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
    ist_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    day_start timestamptz := ist_today::timestamp AT TIME ZONE 'Asia/Kolkata';
    day_end timestamptz := (ist_today + 1)::timestamp AT TIME ZONE 'Asia/Kolkata';
BEGIN
    INSERT INTO analytics_daily (
        date,
        total_students,
        active_students,
        total_tutors,
        active_tutors,
        total_batches,
        active_batches,
        attendance_rate,
        payments_collected,
        payments_pending,
        new_enrollments,
        homework_submitted,
        tests_taken,
        messages_sent
    )
    SELECT
        ist_today,
        people.students, people.active_students, people.tutors, people.active_tutors,
        classes.total, classes.active,
        (SELECT ROUND(AVG(CASE WHEN status = 'present' THEN 100 ELSE 0 END), 2)
         FROM attendance WHERE date = ist_today),
        (SELECT COALESCE(SUM(amount), 0) FROM payments
         WHERE status = 'paid' AND paid_at >= day_start AND paid_at < day_end),
        (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE status = 'pending'),
        (SELECT COUNT(*) FROM enrollments WHERE enrolled_at >= day_start AND enrolled_at < day_end),
        (SELECT COUNT(*) FROM homework_submissions WHERE submitted_at >= day_start AND submitted_at < day_end),
        (SELECT COUNT(*) FROM test_submissions WHERE submitted_at >= day_start AND submitted_at < day_end),
        (SELECT COUNT(*) FROM messages WHERE created_at >= day_start AND created_at < day_end)
    FROM (
        SELECT count(*) FILTER (WHERE role = 'student') students,
               count(*) FILTER (WHERE role = 'student' AND is_active) active_students,
               count(*) FILTER (WHERE role = 'tutor') tutors,
               count(*) FILTER (WHERE role = 'tutor' AND is_active) active_tutors
        FROM public.profiles
    ) people
    CROSS JOIN (
        SELECT count(*) total, count(*) FILTER (WHERE is_active) active FROM public.batches
    ) classes
    ON CONFLICT (date) DO UPDATE SET
        total_students = EXCLUDED.total_students,
        active_students = EXCLUDED.active_students,
        total_tutors = EXCLUDED.total_tutors,
        active_tutors = EXCLUDED.active_tutors,
        total_batches = EXCLUDED.total_batches,
        active_batches = EXCLUDED.active_batches,
        attendance_rate = EXCLUDED.attendance_rate,
        payments_collected = EXCLUDED.payments_collected,
        payments_pending = EXCLUDED.payments_pending,
        new_enrollments = EXCLUDED.new_enrollments,
        homework_submitted = EXCLUDED.homework_submitted,
        tests_taken = EXCLUDED.tests_taken,
        messages_sent = EXCLUDED.messages_sent;
END;
$function$
;
