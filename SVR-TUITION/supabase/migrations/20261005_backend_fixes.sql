-- Backend fixes (2026-10-05). Idempotent. Apply via the Supabase SQL Editor (as postgres).
--
--  1. update_daily_analytics(): "today" is the IST day, not the server's UTC CURRENT_DATE (between 00:00 and
--     05:30 IST the row was written for yesterday and timestamps were bucketed by UTC day).
--  2. payments joins the supabase_realtime publication (live fee status in the apps).
--  3. payments.month must be 1..12 (NULL still allowed). NOT VALID: existing rows are not checked, new writes are.

-- 1. ----------------------------------------------------------------------------------------------------------
-- Re-created from 20260920_mobile_parity_fixes.sql:333; only the date handling changed.
CREATE OR REPLACE FUNCTION public.update_daily_analytics()
RETURNS void AS $$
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
$$ LANGUAGE plpgsql;

-- 2. ----------------------------------------------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
       AND NOT EXISTS (
           SELECT 1 FROM pg_publication_tables
           WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'payments'
       ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.payments;
    END IF;
END $$;

-- 3. ----------------------------------------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'payments_month_range' AND conrelid = 'public.payments'::regclass
    ) THEN
        ALTER TABLE public.payments
            ADD CONSTRAINT payments_month_range CHECK (month BETWEEN 1 AND 12) NOT VALID;
    END IF;
END $$;
