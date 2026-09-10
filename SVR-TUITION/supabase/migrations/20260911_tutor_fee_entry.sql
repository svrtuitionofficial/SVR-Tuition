-- Tutor fee entry: tutors record cash/GPay fee collections for students in their batches.
-- Idempotent. Apply via Supabase SQL Editor.

-- 1. Proof screenshot (GPay) column
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS proof_url TEXT;

-- 2. Tutors can see and insert payments for students enrolled in their batches.
--    Uses get_auth_role() (SECURITY DEFINER, non-recursive) like the other tutor policies.
DROP POLICY IF EXISTS "Tutors can view batch student payments" ON public.payments;
CREATE POLICY "Tutors can view batch student payments" ON public.payments
    FOR SELECT USING (
        public.get_auth_role() = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = payments.student_id
              AND e.is_active = true
              AND bt.tutor_id = (select auth.uid())
        )
    );

DROP POLICY IF EXISTS "Tutors can record batch student payments" ON public.payments;
CREATE POLICY "Tutors can record batch student payments" ON public.payments
    FOR INSERT WITH CHECK (
        public.get_auth_role() = 'tutor'
        AND paid_by = (select auth.uid())
        AND verified_by IS NULL
        AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = payments.student_id
              AND e.is_active = true
              AND bt.tutor_id = (select auth.uid())
        )
    );

-- 3. Private bucket for GPay screenshots. Path convention: <student_id>/<timestamp>-<file>
INSERT INTO storage.buckets (id, name, public)
VALUES ('payment-proofs', 'payment-proofs', false)
ON CONFLICT (id) DO UPDATE SET public = false;

DROP POLICY IF EXISTS "Staff upload payment proofs" ON storage.objects;
CREATE POLICY "Staff upload payment proofs" ON storage.objects
    FOR INSERT TO authenticated WITH CHECK (
        bucket_id = 'payment-proofs' AND public.get_auth_role() IN ('admin', 'tutor')
    );

DROP POLICY IF EXISTS "Read payment proofs" ON storage.objects;
CREATE POLICY "Read payment proofs" ON storage.objects
    FOR SELECT TO authenticated USING (
        bucket_id = 'payment-proofs' AND (
            public.get_auth_role() IN ('admin', 'tutor')
            OR (storage.foldername(name))[1] = (select auth.uid())::text
        )
    );

-- 4. Tutors may edit/undo their own unverified entries within 24h.
DROP POLICY IF EXISTS "Tutors can edit own recent payments" ON public.payments;
CREATE POLICY "Tutors can edit own recent payments" ON public.payments
    FOR UPDATE USING (
        public.get_auth_role() = 'tutor'
        AND paid_by = (select auth.uid())
        AND verified_by IS NULL
        AND created_at > now() - interval '24 hours'
    ) WITH CHECK (
        paid_by = (select auth.uid()) AND verified_by IS NULL AND status IN ('paid', 'pending')
    );

DROP POLICY IF EXISTS "Tutors can delete own recent payments" ON public.payments;
CREATE POLICY "Tutors can delete own recent payments" ON public.payments
    FOR DELETE USING (
        public.get_auth_role() = 'tutor'
        AND paid_by = (select auth.uid())
        AND verified_by IS NULL
        AND created_at > now() - interval '24 hours'
    );
