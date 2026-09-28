-- Student leave requests (student / parent apply, tutor of the student's batch or admin approves).
-- Idempotent. Apply via Supabase SQL Editor.

CREATE TABLE IF NOT EXISTS public.leave_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    requested_by UUID NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,
    reason TEXT NOT NULL CHECK (length(trim(reason)) BETWEEN 3 AND 500),
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
    reviewed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reviewed_at TIMESTAMPTZ,
    review_note TEXT CHECK (review_note IS NULL OR length(review_note) <= 500),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (end_date >= start_date AND end_date - start_date <= 60)
);
CREATE INDEX IF NOT EXISTS idx_leave_requests_student_dates ON public.leave_requests(student_id, start_date, end_date);
CREATE INDEX IF NOT EXISTS idx_leave_requests_status ON public.leave_requests(status, created_at DESC);

ALTER TABLE public.leave_requests ENABLE ROW LEVEL SECURITY;

-- Who "manages" a student: admin, or a tutor of one of the student's active batches.
CREATE OR REPLACE FUNCTION public.can_manage_student(p_student UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT public.get_auth_role() = 'admin'
        OR (public.get_auth_role() = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = p_student AND e.is_active = true AND bt.tutor_id = auth.uid()
        ));
$$;

-- Who "owns" a student's requests: the student, or a linked parent.
CREATE OR REPLACE FUNCTION public.is_student_or_parent_of(p_student UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT auth.uid() = p_student
        OR EXISTS (SELECT 1 FROM public.parent_student ps WHERE ps.parent_id = auth.uid() AND ps.student_id = p_student);
$$;

DROP POLICY IF EXISTS "View leave requests" ON public.leave_requests;
CREATE POLICY "View leave requests" ON public.leave_requests
    FOR SELECT USING (public.is_student_or_parent_of(student_id) OR public.can_manage_student(student_id));

DROP POLICY IF EXISTS "Apply for leave" ON public.leave_requests;
CREATE POLICY "Apply for leave" ON public.leave_requests
    FOR INSERT WITH CHECK (
        requested_by = auth.uid()
        AND status = 'pending'
        AND reviewed_by IS NULL AND reviewed_at IS NULL AND review_note IS NULL
        AND public.is_student_or_parent_of(student_id)
    );

DROP POLICY IF EXISTS "Update leave requests" ON public.leave_requests;
CREATE POLICY "Update leave requests" ON public.leave_requests
    FOR UPDATE USING (public.is_student_or_parent_of(student_id) OR public.can_manage_student(student_id))
    WITH CHECK (public.is_student_or_parent_of(student_id) OR public.can_manage_student(student_id));

-- Transition guard (RLS cannot compare OLD with NEW):
--   requester side: may only cancel a pending request, nothing else changes;
--   managers: may approve/reject a pending request (stamped with themselves) or cancel an approved one.
CREATE OR REPLACE FUNCTION public.guard_leave_request_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN NEW; -- service role
    END IF;
    IF NEW.student_id IS DISTINCT FROM OLD.student_id OR NEW.requested_by IS DISTINCT FROM OLD.requested_by
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
        RAISE EXCEPTION 'Leave request owner cannot change' USING ERRCODE = '42501';
    END IF;
    IF public.can_manage_student(OLD.student_id) THEN
        -- Reviewers decide; they do not rewrite what the family asked for.
        IF NEW.start_date IS DISTINCT FROM OLD.start_date OR NEW.end_date IS DISTINCT FROM OLD.end_date
           OR NEW.reason IS DISTINCT FROM OLD.reason THEN
            RAISE EXCEPTION 'Leave dates and reason are set by the requester' USING ERRCODE = '42501';
        END IF;
        IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
            NEW.reviewed_by := OLD.reviewed_by; -- no forging who reviewed / when
            NEW.reviewed_at := OLD.reviewed_at;
        ELSE
            IF NOT ((OLD.status = 'pending' AND NEW.status IN ('approved', 'rejected'))
                    OR (OLD.status = 'approved' AND NEW.status = 'cancelled')) THEN
                RAISE EXCEPTION 'Invalid leave status change' USING ERRCODE = '42501';
            END IF;
            NEW.reviewed_by := auth.uid();
            NEW.reviewed_at := now();
        END IF;
        RETURN NEW;
    END IF;
    -- Student / parent
    IF NOT (OLD.status = 'pending' AND NEW.status = 'cancelled')
       OR NEW.start_date IS DISTINCT FROM OLD.start_date OR NEW.end_date IS DISTINCT FROM OLD.end_date
       OR NEW.reason IS DISTINCT FROM OLD.reason OR NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
       OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at OR NEW.review_note IS DISTINCT FROM OLD.review_note THEN
        RAISE EXCEPTION 'You can only cancel a pending leave request' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_leave_request_update ON public.leave_requests;
CREATE TRIGGER guard_leave_request_update
    BEFORE UPDATE ON public.leave_requests
    FOR EACH ROW EXECUTE FUNCTION public.guard_leave_request_update();

-- Explicit privileges (recent migrations do not rely on default ACLs). No DELETE: requests are cancelled, not removed.
GRANT SELECT, INSERT, UPDATE ON public.leave_requests TO authenticated;
REVOKE ALL ON FUNCTION public.can_manage_student(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_student_or_parent_of(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_student(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_student_or_parent_of(UUID) TO authenticated;

NOTIFY pgrst, 'reload schema';
