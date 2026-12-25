-- ==============================================================================
-- Migration: Advisor Security Hardening & Duplicate Index Cleanup
-- Description:
--   1. Pins search_path on 7 functions flagged by Supabase security advisor.
--   2. Revokes anon/PUBLIC EXECUTE on SECURITY DEFINER trigger & auth-only helper
--      functions (intentionally public RPCs public_toppers, verify_certificate,
--      and check_referral_code are left untouched).
--   3. Drops 16 redundant duplicate indexes on Staging while preserving the
--      canonical index names present in Production (SVR_Tution).
-- ==============================================================================

-- 1. Pin search_path on mutable functions
ALTER FUNCTION public.audit_trim(jsonb) SET search_path = public, pg_temp;
ALTER FUNCTION public.learning_int(text) SET search_path = public, pg_temp;
ALTER FUNCTION public.learning_num(text) SET search_path = public, pg_temp;
ALTER FUNCTION public.learning_uuid(text) SET search_path = public, pg_temp;
ALTER FUNCTION public.quiz_points_for(numeric) SET search_path = public, pg_temp;
ALTER FUNCTION public.streak_display(integer, date, integer, date) SET search_path = public, pg_temp;
ALTER FUNCTION public.update_daily_analytics() SET search_path = public, pg_temp;

-- 2. Revoke PUBLIC/anon EXECUTE on non-public SECURITY DEFINER trigger & helper functions
REVOKE ALL ON FUNCTION public.finance_touch_updated_at() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_leave_request_update() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_tutor_payment_update() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_payment_audit() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.revision_quiz_schedules_touch() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.has_message_with(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.has_message_with(uuid) TO authenticated;

-- 3. Drop redundant duplicate indexes (keep Production's canonical index name for each)
DROP INDEX IF EXISTS public.idx_attendance_batch_id;
DROP INDEX IF EXISTS public.idx_attendance_student;
DROP INDEX IF EXISTS public.idx_batch_tutors_batch_id;
DROP INDEX IF EXISTS public.idx_batch_tutors_tutor_id;
DROP INDEX IF EXISTS public.idx_doubts_created;
DROP INDEX IF EXISTS public.idx_enrollments_batch_id;
DROP INDEX IF EXISTS public.idx_enrollments_student;
DROP INDEX IF EXISTS public.idx_marks_exam;
DROP INDEX IF EXISTS public.idx_marks_student;
DROP INDEX IF EXISTS public.idx_messages_receiver;
DROP INDEX IF EXISTS public.idx_messages_sender;
DROP INDEX IF EXISTS public.idx_notifications_user;
DROP INDEX IF EXISTS public.idx_payments_student;
DROP INDEX IF EXISTS public.idx_quiz_submissions_quiz;
DROP INDEX IF EXISTS public.idx_quizzes_exam;
DROP INDEX IF EXISTS public.idx_test_papers_type;
