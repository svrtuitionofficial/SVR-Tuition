-- Fee approval rules (2026-09-27). Idempotent. Apply via Supabase SQL Editor after 20260911_tutor_fee_entry.sql.
--
--  * A fee counts as paid only once approved. Admin OR a tutor of the student's batch may approve/reject a
--    pending submission (pending -> paid | failed), stamped with verified_by = the approver.
--  * Tutors may record cash/offline fees (unchanged INSERT policy) and edit any fee entry of their batch
--    students, of any age, including verified ones.
--  * Admin keeps full control: moving an entry to another student, marking a settled entry failed/refunded,
--    and deleting are admin-only (tutor DELETE policy removed).

-- 1. Tutor UPDATE: any entry of a student actively enrolled in one of the tutor's batches.
DROP POLICY IF EXISTS "Tutors can edit own recent payments" ON public.payments;
DROP POLICY IF EXISTS "Tutors can update batch student payments" ON public.payments;
CREATE POLICY "Tutors can update batch student payments" ON public.payments
    FOR UPDATE USING (
        public.get_auth_role() = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = payments.student_id
              AND e.is_active = true
              AND bt.tutor_id = (select auth.uid())
        )
    ) WITH CHECK (
        public.get_auth_role() = 'tutor' AND status IN ('paid', 'pending', 'failed') AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = payments.student_id
              AND e.is_active = true
              AND bt.tutor_id = (select auth.uid())
        )
    );

-- 2. Tutors no longer delete: corrections are edits; removal is an admin decision.
DROP POLICY IF EXISTS "Tutors can delete own recent payments" ON public.payments;

-- 3. Transition guard (RLS cannot compare OLD with NEW). Applies to tutor sessions only: admin and the
--    service role (API side-writes) pass through untouched.
CREATE OR REPLACE FUNCTION public.guard_tutor_payment_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF public.get_auth_role() IS DISTINCT FROM 'tutor' THEN
        RETURN NEW;
    END IF;

    IF NEW.student_id IS DISTINCT FROM OLD.student_id OR NEW.paid_by IS DISTINCT FROM OLD.paid_by THEN
        RAISE EXCEPTION 'Only admin can move a fee entry to another student' USING ERRCODE = '42501';
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
        -- Approve / reject a pending submission, and nothing else.
        IF NOT (OLD.status = 'pending' AND NEW.status IN ('paid', 'failed')) THEN
            RAISE EXCEPTION 'Tutors can only approve or reject pending payments' USING ERRCODE = '42501';
        END IF;
        IF NEW.verified_by IS DISTINCT FROM auth.uid() THEN
            RAISE EXCEPTION 'An approval must be stamped with the approving tutor' USING ERRCODE = '42501';
        END IF;
    ELSIF NEW.verified_by IS DISTINCT FROM OLD.verified_by OR NEW.verified_at IS DISTINCT FROM OLD.verified_at THEN
        RAISE EXCEPTION 'Only an approval may change verification' USING ERRCODE = '42501';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_tutor_payment_update ON public.payments;
CREATE TRIGGER guard_tutor_payment_update
    BEFORE UPDATE ON public.payments
    FOR EACH ROW EXECUTE FUNCTION public.guard_tutor_payment_update();
