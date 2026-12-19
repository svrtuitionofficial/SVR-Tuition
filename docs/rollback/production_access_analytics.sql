begin;
set local lock_timeout='2s';
set local search_path=public, pg_catalog;
CREATE OR REPLACE FUNCTION public.update_daily_analytics()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
    ist_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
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
        (SELECT COUNT(*) FROM profiles WHERE role = 'student'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'student' AND is_active = true),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor' AND is_active = true),
        (SELECT COUNT(*) FROM batches),
        (SELECT COUNT(*) FROM batches WHERE is_active = true),
        (SELECT ROUND(AVG(CASE WHEN status = 'present' THEN 100 ELSE 0 END), 2)
         FROM attendance WHERE date = ist_today),
        (SELECT COALESCE(SUM(amount), 0) FROM payments
         WHERE status = 'paid' AND (paid_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE status = 'pending'),
        (SELECT COUNT(*) FROM enrollments WHERE (enrolled_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COUNT(*) FROM homework_submissions WHERE (submitted_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COUNT(*) FROM test_submissions WHERE (submitted_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COUNT(*) FROM messages WHERE (created_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today)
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
alter function public.learning_uuid(text) reset search_path;
alter function public.learning_int(text) reset search_path;
alter function public.learning_num(text) reset search_path;
alter function public.quiz_points_for(numeric) reset search_path;
alter function public.streak_display(integer,date,integer,date) reset search_path;
alter function public.audit_trim(jsonb) reset search_path;
grant execute on function public.guard_tutor_payment_update(),
    public.log_payment_audit(),
    public.finance_touch_updated_at(),
    public.guard_leave_request_update(),
    public.revision_quiz_schedules_touch() to public, anon, authenticated;
grant execute on function public.has_message_with(uuid) to anon;
grant execute on function public.update_daily_analytics() to public, anon;
commit;
