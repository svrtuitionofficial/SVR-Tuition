-- admin_overview() (2026-10-03): every headline number of the admin dashboard / analytics in one round trip.
-- Idempotent. Apply via the Supabase SQL Editor (as postgres).
--
--  * Callers: web `src/lib/admin-overview.ts` (dashboard + analytics) and the Flutter app
--    (`lib/screens/admin/analytics_screen.dart`, `fetchAdminOverview`). Both fall back to the per-table
--    queries while this function is not deployed (PGRST202 / 42883), so the apps work before this runs.
--  * JSON keys are the contract — keep them stable:
--      today, students_total, students_active, tutors_total, tutors_active, parents_total,
--      batches_total, batches_active, month_revenue, pending_count, pending_amount,
--      attendance_today {total, present, late, absent}, enrollments_7d, homework_7d
--  * Amounts are paise (as stored in payments.amount). "This month" is the IST calendar month: a payment
--    counts when its (month, year) is the current month OR its paid_at falls inside it, status = 'paid'
--    (same predicate as the dashboard's pre-RPC query).
--  * SECURITY DEFINER so the counts cover every table regardless of per-row policies, guarded by an admin
--    check (get_auth_role()).

CREATE OR REPLACE FUNCTION public.admin_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_today        date        := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_month_start  date        := date_trunc('month', (now() AT TIME ZONE 'Asia/Kolkata'))::date;
    v_next_month   date;
    v_month        int;
    v_year         int;
    v_start_ts     timestamptz;
    v_next_ts      timestamptz;
    v_week_ago     timestamptz := now() - interval '7 days';
    v_attendance   jsonb;
    v_result       jsonb;
BEGIN
    IF public.get_auth_role() IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'admin_overview: admin only' USING ERRCODE = '42501';
    END IF;

    v_next_month := (v_month_start + interval '1 month')::date;
    v_month      := EXTRACT(MONTH FROM v_month_start)::int;
    v_year       := EXTRACT(YEAR  FROM v_month_start)::int;
    v_start_ts   := (v_month_start::text || ' 00:00:00+05:30')::timestamptz;
    v_next_ts    := (v_next_month::text  || ' 00:00:00+05:30')::timestamptz;

    SELECT jsonb_build_object(
        'total',   COUNT(*),
        'present', COUNT(*) FILTER (WHERE a.status = 'present'),
        'late',    COUNT(*) FILTER (WHERE a.status = 'late'),
        'absent',  COUNT(*) FILTER (WHERE a.status = 'absent')
    )
    INTO v_attendance
    FROM public.attendance a
    WHERE a.date = v_today;

    SELECT jsonb_build_object(
        'today',            v_today,
        'students_total',   (SELECT COUNT(*) FROM public.profiles WHERE role = 'student'),
        'students_active',  (SELECT COUNT(*) FROM public.profiles WHERE role = 'student' AND is_active = true),
        'tutors_total',     (SELECT COUNT(*) FROM public.profiles WHERE role = 'tutor'),
        'tutors_active',    (SELECT COUNT(*) FROM public.profiles WHERE role = 'tutor' AND is_active = true),
        'parents_total',    (SELECT COUNT(*) FROM public.profiles WHERE role = 'parent' AND is_active = true),
        'batches_total',    (SELECT COUNT(*) FROM public.batches),
        'batches_active',   (SELECT COUNT(*) FROM public.batches WHERE is_active = true),
        'month_revenue',    (SELECT COALESCE(SUM(p.amount), 0) FROM public.payments p
                             WHERE p.status = 'paid'
                               AND ((p.month = v_month AND p.year = v_year)
                                    OR (p.paid_at >= v_start_ts AND p.paid_at < v_next_ts))),
        'pending_count',    (SELECT COUNT(*) FROM public.payments WHERE status = 'pending'),
        'pending_amount',   (SELECT COALESCE(SUM(amount), 0) FROM public.payments WHERE status = 'pending'),
        'attendance_today', v_attendance,
        'enrollments_7d',   (SELECT COUNT(*) FROM public.enrollments WHERE enrolled_at >= v_week_ago),
        'homework_7d',      (SELECT COUNT(*) FROM public.homework_submissions WHERE submitted_at >= v_week_ago)
    )
    INTO v_result;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_overview() TO authenticated;

COMMENT ON FUNCTION public.admin_overview() IS
    'Admin dashboard headline numbers (students/tutors/parents/batches counts, month revenue, pending dues, today''s attendance, 7-day enrollments and homework). Admin only.';
