-- 2026-09-20: Mobile (RN + Flutter) parity fixes.
-- Idempotent. Apply via Supabase SQL Editor AFTER 20260919_payment_proofs_insert_scope.sql.
--
-- See README-20260920.md for what each section fixes, verification queries and rollback.
--
-- RECURSION NOTE: 20260329_fix_profiles_rls_recursion.sql removed every profiles policy that read
-- public.profiles from its own USING clause and replaced the role lookup with the SECURITY DEFINER
-- helper public.get_auth_role(). parent_student / batch_tutors / enrollments all carry an
-- "Admins can manage ..." FOR ALL policy that reads profiles, so a profiles policy that queried
-- those tables directly would re-enter profiles RLS and recurse again. Every new relationship check
-- below therefore goes through a SECURITY DEFINER helper, exactly like get_auth_role().

-- ==========================================================================================
-- 0. Relationship helpers (SECURITY DEFINER, owned by postgres so they bypass RLS)
-- ==========================================================================================

CREATE OR REPLACE FUNCTION public.is_parent_of(p_student uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT p_student IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.parent_student ps
    WHERE ps.parent_id = (select auth.uid()) AND ps.student_id = p_student
  );
$$;

-- Parent of a student actively enrolled in p_batch (batch-scoped homework / test papers).
CREATE OR REPLACE FUNCTION public.is_parent_of_batch(p_batch uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT p_batch IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.parent_student ps
    JOIN public.enrollments e ON e.student_id = ps.student_id AND e.is_active = true
    WHERE ps.parent_id = (select auth.uid()) AND e.batch_id = p_batch
  );
$$;

-- p_tutor teaches a batch the caller is actively enrolled in (student -> tutor profile visibility).
CREATE OR REPLACE FUNCTION public.teaches_my_batch(p_tutor uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT p_tutor IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.batch_tutors bt
    JOIN public.enrollments e ON e.batch_id = bt.batch_id AND e.is_active = true
    WHERE bt.tutor_id = p_tutor AND e.student_id = (select auth.uid())
  );
$$;

-- Tutor of p_batch (used by the batch-scoped write policies in section 10).
CREATE OR REPLACE FUNCTION public.is_tutor_of_batch(p_batch uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT p_batch IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.batch_tutors bt
    WHERE bt.batch_id = p_batch AND bt.tutor_id = (select auth.uid())
  );
$$;

DO $$
DECLARE fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.is_parent_of(uuid)',
    'public.is_parent_of_batch(uuid)',
    'public.teaches_my_batch(uuid)',
    'public.is_tutor_of_batch(uuid)'
  ] LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO postgres', fn);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', fn);
  END LOOP;
END $$;

-- ==========================================================================================
-- 1. Parents can read their linked children's profiles (blocker: "No Students Linked")
-- 3. Students can read the profiles of tutors who teach their batches
--    (tutor names + show_read_receipts / show_online_status in chat)
-- ==========================================================================================

DROP POLICY IF EXISTS "Profiles select linked children for parent" ON public.profiles;
CREATE POLICY "Profiles select linked children for parent" ON public.profiles
    FOR SELECT TO authenticated
    USING (public.is_parent_of(profiles.id));

DROP POLICY IF EXISTS "Profiles select my tutors for student" ON public.profiles;
CREATE POLICY "Profiles select my tutors for student" ON public.profiles
    FOR SELECT TO authenticated
    USING (public.teaches_my_batch(profiles.id));

-- ==========================================================================================
-- 2. Parent SELECT on enrollments / homework / test_papers (parent calendar was empty)
--    Mirrors the parent clauses in production_migration.sql:541-565.
-- ==========================================================================================

DROP POLICY IF EXISTS "Parents view linked student enrollments" ON public.enrollments;
CREATE POLICY "Parents view linked student enrollments" ON public.enrollments
    FOR SELECT TO authenticated
    USING (public.is_parent_of(enrollments.student_id));

DROP POLICY IF EXISTS "Parents view linked student homework" ON public.homework;
CREATE POLICY "Parents view linked student homework" ON public.homework
    FOR SELECT TO authenticated
    USING (
        CASE WHEN homework.student_id IS NULL
             THEN public.is_parent_of_batch(homework.batch_id)
             ELSE public.is_parent_of(homework.student_id)
        END
    );

-- test_papers.batch_id is nullable (20260327_enhance_test_papers.sql:8-9): an individually
-- assigned paper carries student_id instead, so both shapes need a parent clause.
DROP POLICY IF EXISTS "Parents view linked student test papers" ON public.test_papers;
CREATE POLICY "Parents view linked student test papers" ON public.test_papers
    FOR SELECT TO authenticated
    USING (
        public.is_parent_of(test_papers.student_id)
        OR public.is_parent_of_batch(test_papers.batch_id)
    );

-- ==========================================================================================
-- 4. submit_student_payment RPC — the student/parent fee-submission path in both mobile apps
--    (Flutter payment_confirmation_modal.dart, RN PaymentConfirmationModal.tsx).
--    payments has NO unique (student_id, month, year) constraint, so this selects then
--    inserts/updates instead of using ON CONFLICT. It NEVER marks a payment paid — admin
--    verification does that through /api/payments/record PATCH.
-- ==========================================================================================

CREATE OR REPLACE FUNCTION public.submit_student_payment(
    p_student_id    uuid,
    p_month         int,
    p_year          int,
    p_amount        int,
    p_transaction_id text,
    p_proof_url     text,
    p_paid_at       timestamptz,
    p_notes         text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller  uuid := (select auth.uid());
    v_id      uuid;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'Not authenticated' USING errcode = '42501';
    END IF;

    IF p_student_id IS DISTINCT FROM v_caller AND NOT public.is_parent_of(p_student_id) THEN
        RAISE EXCEPTION 'Not allowed to submit a payment for this student' USING errcode = '42501';
    END IF;

    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Payment amount must be greater than zero' USING errcode = '22023';
    END IF;

    IF p_month IS NULL OR p_month < 1 OR p_month > 12 OR p_year IS NULL OR p_year < 2000 OR p_year > 2100 THEN
        RAISE EXCEPTION 'Invalid month/year' USING errcode = '22023';
    END IF;

    SELECT id INTO v_id
    FROM public.payments
    WHERE student_id = p_student_id AND month = p_month AND year = p_year AND status = 'pending'
    ORDER BY created_at DESC
    LIMIT 1;

    IF v_id IS NULL THEN
        IF EXISTS (
            SELECT 1 FROM public.payments
            WHERE student_id = p_student_id AND month = p_month AND year = p_year AND status = 'paid'
        ) THEN
            RAISE EXCEPTION 'Fee for %/% is already marked paid', p_month, p_year USING errcode = '23505';
        END IF;

        INSERT INTO public.payments (
            student_id, amount, month, year, status, payment_method,
            transaction_id, proof_url, paid_by, notes, paid_at, reference_id
        ) VALUES (
            p_student_id, p_amount, p_month, p_year, 'pending', 'upi',
            p_transaction_id, p_proof_url, v_caller, p_notes, p_paid_at,
            'SVR' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
        )
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.payments SET
            amount         = p_amount,
            status         = 'pending',
            payment_method = 'upi',
            transaction_id = p_transaction_id,
            proof_url      = COALESCE(p_proof_url, proof_url),
            paid_by        = v_caller,
            notes          = p_notes,
            paid_at        = p_paid_at,
            updated_at     = now()
        WHERE id = v_id;
    END IF;

    RETURN v_id;
END;
$$;

ALTER FUNCTION public.submit_student_payment(uuid, int, int, int, text, text, timestamptz, text)
    OWNER TO postgres;
REVOKE ALL ON FUNCTION public.submit_student_payment(uuid, int, int, int, text, text, timestamptz, text)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_student_payment(uuid, int, int, int, text, text, timestamptz, text)
    TO authenticated;

-- ==========================================================================================
-- 5. homework.homework_type — written by src/app/api/tutor/homework/route.ts:201 and read by
--    the web + both apps, but never created.
-- ==========================================================================================

-- Default is 'study', matching the API's own fallback (tutor/homework/route.ts:99-101). 'write' would be
-- wrong here: on a database that does not yet have the column every existing row would be backfilled as
-- "submission required", turning all past homework into overdue work for every student overnight.
-- On production, where the column already exists, ADD COLUMN IF NOT EXISTS is a no-op either way.
ALTER TABLE public.homework
    ADD COLUMN IF NOT EXISTS homework_type text NOT NULL DEFAULT 'study'
    CHECK (homework_type IN ('study', 'write'));

-- ==========================================================================================
-- 6. question_paper_folders / question_paper_assignments — used by
--    src/app/api/admin/question-papers/* and src/app/api/student/question-papers/*.
--    Columns inferred from those routes. The admin routes use the USER-scoped client, so the
--    admin policies below are what makes them work at all.
--    NOTE: assignments deliberately has exactly ONE FK to profiles (student_id) so the
--    PostgREST embed `student:profiles(full_name)` in assignments/route.ts:32 is unambiguous.
-- ==========================================================================================

CREATE TABLE IF NOT EXISTS public.question_paper_folders (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    drive_folder_id text NOT NULL UNIQUE,
    name            text NOT NULL,
    description     text,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.question_paper_assignments (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    folder_id   uuid NOT NULL REFERENCES public.question_paper_folders(id) ON DELETE CASCADE,
    batch_id    uuid REFERENCES public.batches(id) ON DELETE CASCADE,
    student_id  uuid REFERENCES public.profiles(id) ON DELETE CASCADE,
    assigned_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT question_paper_assignments_one_target CHECK ((batch_id IS NULL) <> (student_id IS NULL))
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_qpa_folder_batch
    ON public.question_paper_assignments(folder_id, batch_id) WHERE batch_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS idx_qpa_folder_student
    ON public.question_paper_assignments(folder_id, student_id) WHERE student_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_qpa_assigned_at ON public.question_paper_assignments(assigned_at DESC);

ALTER TABLE public.question_paper_folders     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.question_paper_assignments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins manage question paper folders" ON public.question_paper_folders;
CREATE POLICY "Admins manage question paper folders" ON public.question_paper_folders
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

-- A folder is visible to anyone who can see at least one assignment of it (assignment RLS filters).
DROP POLICY IF EXISTS "View assigned question paper folders" ON public.question_paper_folders;
CREATE POLICY "View assigned question paper folders" ON public.question_paper_folders
    FOR SELECT TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.question_paper_assignments a
        WHERE a.folder_id = question_paper_folders.id
    ));

DROP POLICY IF EXISTS "Admins manage question paper assignments" ON public.question_paper_assignments;
CREATE POLICY "Admins manage question paper assignments" ON public.question_paper_assignments
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Students view own question paper assignments" ON public.question_paper_assignments;
CREATE POLICY "Students view own question paper assignments" ON public.question_paper_assignments
    FOR SELECT TO authenticated
    USING (
        question_paper_assignments.student_id = (select auth.uid())
        OR EXISTS (
            SELECT 1 FROM public.enrollments e
            WHERE e.batch_id = question_paper_assignments.batch_id
              AND e.student_id = (select auth.uid())
              AND e.is_active = true
        )
    );

DROP POLICY IF EXISTS "Tutors view batch question paper assignments" ON public.question_paper_assignments;
CREATE POLICY "Tutors view batch question paper assignments" ON public.question_paper_assignments
    FOR SELECT TO authenticated
    USING (public.is_tutor_of_batch(question_paper_assignments.batch_id));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.question_paper_folders     TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.question_paper_assignments TO authenticated;

-- ==========================================================================================
-- 7. Realtime: both apps subscribe to messages + notifications.
-- ==========================================================================================

DO $$
DECLARE t text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        RAISE NOTICE 'publication supabase_realtime not found; skipping';
        RETURN;
    END IF;

    FOREACH t IN ARRAY ARRAY['messages', 'notifications'] LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = t
        ) THEN
            EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t);
        END IF;
    END LOOP;
END $$;

-- ==========================================================================================
-- 8. update_daily_analytics(): payments_collected summed status = 'completed', which is not a
--    payment_status enum value ('pending','paid','failed','refunded') -> always 0.
--    Body copied verbatim from production_migration.sql:758-790 with that one predicate changed.
-- ==========================================================================================

CREATE OR REPLACE FUNCTION public.update_daily_analytics()
RETURNS void AS $$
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
        CURRENT_DATE,
        (SELECT COUNT(*) FROM profiles WHERE role = 'student'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'student' AND is_active = true),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor' AND is_active = true),
        (SELECT COUNT(*) FROM batches),
        (SELECT COUNT(*) FROM batches WHERE is_active = true),
        (SELECT ROUND(AVG(CASE WHEN status = 'present' THEN 100 ELSE 0 END), 2)
         FROM attendance WHERE date = CURRENT_DATE),
        (SELECT COALESCE(SUM(amount), 0) FROM payments
         WHERE status = 'paid' AND DATE(paid_at) = CURRENT_DATE),
        (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE status = 'pending'),
        (SELECT COUNT(*) FROM enrollments WHERE DATE(enrolled_at) = CURRENT_DATE),
        (SELECT COUNT(*) FROM homework_submissions WHERE DATE(submitted_at) = CURRENT_DATE),
        (SELECT COUNT(*) FROM test_submissions WHERE DATE(submitted_at) = CURRENT_DATE),
        (SELECT COUNT(*) FROM messages WHERE DATE(created_at) = CURRENT_DATE)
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

-- ==========================================================================================
-- 9. Admin read-only SELECT on messages (analytics "Messages sent" only saw the admin's own
--    conversations: schema.sql:609-611 scopes SELECT to sender/receiver).
-- ==========================================================================================

DROP POLICY IF EXISTS "Admins view all messages" ON public.messages;
CREATE POLICY "Admins view all messages" ON public.messages
    FOR SELECT TO authenticated
    USING (public.get_auth_role() = 'admin');

-- ==========================================================================================
-- 10. Batch-scope tutor writes on homework / test_papers / exams / tuition_timings.
--     schema.sql:522,535,577 and 20260829_add_tuition_timings.sql:65 grant FOR ALL to any
--     role IN ('admin','tutor'), so any tutor could edit or delete another tutor's content.
--     Modelled on 20260911_batch_materials.sql:23-32.
--     SAFE FOR THE WEB: every tutor create/update route goes through createAdminClient()
--     (src/lib/supabase/admin.ts), i.e. the service-role key, which bypasses RLS — see
--     src/app/api/tutor/homework/route.ts:63-68,142-157 which re-checks batch_tutors itself.
-- ==========================================================================================

-- homework
DROP POLICY IF EXISTS "Tutors and admins can manage homework" ON public.homework;
DROP POLICY IF EXISTS "Admins manage homework" ON public.homework;
CREATE POLICY "Admins manage homework" ON public.homework
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Tutors manage own batch homework" ON public.homework;
CREATE POLICY "Tutors manage own batch homework" ON public.homework
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'tutor' AND public.is_tutor_of_batch(homework.batch_id))
    WITH CHECK (public.get_auth_role() = 'tutor' AND public.is_tutor_of_batch(homework.batch_id));

-- test_papers
DROP POLICY IF EXISTS "Tutors and admins can manage test papers" ON public.test_papers;
DROP POLICY IF EXISTS "Admins manage test papers" ON public.test_papers;
CREATE POLICY "Admins manage test papers" ON public.test_papers
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

-- Individually assigned papers have batch_id NULL (20260327_enhance_test_papers.sql:8-9) — the RN
-- tutor screens create and list those by uploaded_by, so scope them to the uploading tutor.
DROP POLICY IF EXISTS "Tutors manage own batch test papers" ON public.test_papers;
CREATE POLICY "Tutors manage own batch test papers" ON public.test_papers
    FOR ALL TO authenticated
    USING (
        public.get_auth_role() = 'tutor' AND (
            public.is_tutor_of_batch(test_papers.batch_id)
            OR (test_papers.batch_id IS NULL AND test_papers.uploaded_by = (select auth.uid()))
        )
    )
    WITH CHECK (
        public.get_auth_role() = 'tutor' AND (
            public.is_tutor_of_batch(test_papers.batch_id)
            OR (test_papers.batch_id IS NULL AND test_papers.uploaded_by = (select auth.uid()))
        )
    );

-- exams
DROP POLICY IF EXISTS "Tutors and admins can manage exams" ON public.exams;
DROP POLICY IF EXISTS "Admins manage exams" ON public.exams;
CREATE POLICY "Admins manage exams" ON public.exams
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Tutors manage own batch exams" ON public.exams;
CREATE POLICY "Tutors manage own batch exams" ON public.exams
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'tutor' AND public.is_tutor_of_batch(exams.batch_id))
    WITH CHECK (public.get_auth_role() = 'tutor' AND public.is_tutor_of_batch(exams.batch_id));

-- tuition_timings: centre-wide rows (batch_id IS NULL) stay admin-write, readable by everyone
-- through the existing "Authenticated users can view tuition timings" policy.
DROP POLICY IF EXISTS "Tutors can manage tuition timings" ON public.tuition_timings;
DROP POLICY IF EXISTS "Tutors manage own batch tuition timings" ON public.tuition_timings;
CREATE POLICY "Tutors manage own batch tuition timings" ON public.tuition_timings
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'tutor' AND public.is_tutor_of_batch(tuition_timings.batch_id))
    WITH CHECK (public.get_auth_role() = 'tutor' AND public.is_tutor_of_batch(tuition_timings.batch_id));
