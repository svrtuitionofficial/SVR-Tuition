-- 2026-09-30: RLS performance. Idempotent, re-runnable. Apply via Supabase SQL Editor (as postgres) AFTER
-- 20260930_perf_indexes.sql (and after every 20260927-20260929 feature migration + 20260930_attendance_late.sql).
--
-- WHAT THIS DOES
--  A. Policy helper functions that only read are marked STABLE if the database still has them VOLATILE.
--     public.get_auth_role() is STABLE in its latest definition (20260329_fix_profiles_rls_recursion.sql,
--     schema.sql) but VOLATILE in 20260327_fix_profiles_rls_final.sql / _nuclear.sql; a database last built from
--     those re-runs it per row and blocks initplan hoisting. ALTER FUNCTION ... STABLE changes only the volatility
--     marker: body, return type, SECURITY DEFINER, search_path, owner and grants stay exactly as they are.
--     An IMMUTABLE helper (storage_path_student) is never touched.
--  B. Hot policies are rewritten in place with ALTER POLICY so auth.uid() / auth.role() / public.get_auth_role()
--     run once per statement as an InitPlan ("(select auth.uid())", Supabase lint auth_rls_initplan) instead of
--     once per row. ALTER POLICY keeps the name, command, PERMISSIVE/RESTRICTIVE and TO-roles untouched; only
--     the USING / WITH CHECK expressions are replaced, with the latest repo definition plus the wrapping (logic
--     unchanged, table names schema-qualified). pg_temp.svr_policy() alters a policy only when it exists on the
--     table with the expected command, so a policy that was never applied (or was dropped) is skipped, never
--     re-created.
--  C. statement_timeout is NOT changed: Supabase already sets role-level defaults for anon / authenticated.
--     Check with: SELECT rolname, rolconfig FROM pg_roles WHERE rolname IN ('anon', 'authenticated', 'authenticator');
--
-- REWRITTEN (table: policy  [latest definition it reproduces])
--   notifications: "Users view own notifications" [20260327_fix_test_papers_rls], "Users update own notifications",
--     "Staff insert notifications" [20260327_fix_notifications_rls], "Users can view their own notifications",
--     "Users can update their own notifications", "Tutors and admins can create notifications" [20260327_new_features;
--     only if present], "Tutors and admins can insert notifications" [20260830_production_sync]
--   messages: "Users can view own messages", "Users can send messages", "Users can update own messages" [schema.sql],
--     "Admins view all messages" [20260920]
--   attendance: "Users can view relevant attendance" [schema.sql], "Parents can view linked student attendance"
--     [production_migration.sql], "Admins manage attendance" [20260929_attendance_scope; still admin-only, no tutor
--     write policy is created]
--   payments: "Users can view relevant payments", "Admins can manage payments" [schema.sql], "Parents can view linked
--     student payments" [production_migration.sql], "Tutors can view batch student payments", "Tutors can record
--     batch student payments" [20260911], "Tutors can update batch student payments" [20260927]
--   enrollments: "Users can view relevant enrollments", "Admins can manage enrollments" [schema.sql]
--   marks: "Users can view relevant marks", "Tutors and admins can manage marks" [schema.sql], "Parents can view
--     linked student marks" [production_migration.sql]
--   homework_submissions: "Users can view relevant submissions", "Students can submit homework", "Students can update
--     own submissions", "Tutors and admins can manage submissions" [schema.sql]
--   test_submissions: "Students can view/insert/update own test submissions", "Admins can manage all test submissions"
--     [schema.sql], "Tutors can view test submissions", "Tutors can grade test submissions" [20260329]
--   quiz_submissions: "View quiz submissions" [20260912]
--   quizzes: "Staff view batch quizzes", "Tutors create batch quizzes", "Owners manage quizzes", "Owners delete quizzes" [20260912]
--   doubts: "View doubts", "Resolve doubts", "Admins delete doubts" [20260912]
--   profiles: "Profiles select own", "Profiles update own", "Profiles insert self or admin" [20260329]
--   homework: "Users can view homework" [20260403], "Admins manage homework", "Tutors manage own batch homework" [20260920]
--   exams: "Admins manage exams", "Tutors manage own batch exams" [20260920]
--   test_papers: "Admins manage test papers", "Tutors manage own batch test papers" [20260920]
--   tuition_timings: "Authenticated users can view tuition timings" [20260829], "Tutors manage own batch tuition timings" [20260920]
--   batch_materials: "Admins manage batch materials", "Tutors manage own batch materials" [20260911]
--   leave_requests: "Apply for leave" [20260929]
--   report_card_sends: "View report card sends", "Staff record WhatsApp report cards", "Admin manages report card sends" [20260929]
--   revision_quiz_schedules / revision_quiz_runs: "View revision schedules", "Staff manage revision schedules",
--     "View revision runs" [20260929]
--   expenses / other_income / expense_budgets: "Admins manage ..." [20260929_finance]
--   payment_audit: "Admins can view payment audit" [20260928]
--   question_paper_folders / question_paper_assignments: "Admins manage question paper folders/assignments" [20260920]
--   push_subscriptions: "Service role can manage push subscriptions" [schema.sql / 20260830]
--
-- SKIPPED (reason)
--   Already wrapped in their latest definition: notifications "Users can view/update own notifications";
--     messages "Participants purge expired messages"; doubts "Students ask doubts"; doubt_replies (both);
--     parent_student, batch_tutors, batches, chat_timers, offline_queue_sync_logs, database_maintenance_log;
--     profiles "select students for staff" / "select all for admin" / "update all for admin" / "delete admin only";
--     question_paper_assignments "Students view own ..."; tuition_timings "Admins can manage all tuition timings".
--   Row-dependent helper calls (is_parent_of(x), is_parent_of_batch(x), teaches_my_batch(x), is_tutor_of_batch(x),
--     can_manage_student(x), is_student_or_parent_of(x), can_access_student_files(x)) take a column of the row, so
--     they cannot be hoisted without changing the policy; only the auth.uid()/get_auth_role() parts around them are.
--   test_papers "Users can view test papers": schema.sql and 20260327_fix_test_papers_rls.sql disagree (the migration
--     adds is_active and student_id clauses); a schema.sql re-run would have reverted it, so the live text is ambiguous.
--   files, live_classes, live_class_attendance, fee_status, admin_actions: 20260327_new_features.sql references tables
--     that do not exist (batch_students, parent_students), so it cannot have applied as written; live state unknown.
--   profiles policies from the unordered root scripts supabase_fixes.sql / supabase_performance.sql ("Users can view
--     own profile", "(jwt)" variants): 20260329 drops every profiles policy, so whether they exist is unknown.
--   class_qr_codes, attendance_checkins: 20260929_class_qr.sql is being edited concurrently; left to that change.
--   storage.objects policies: owned by supabase_storage_admin; left to a storage-specific change.
--   Cold audit tables from production_migration.sql (attendance_history, marks_history, payment_events, file_uploads,
--     export_jobs, access_logs, analytics_daily, chat_settings, chat_windows, file_limits): low traffic; their role
--     checks are uncorrelated EXISTS subqueries that Postgres already runs once as an InitPlan.
--   Dropped on purpose, not re-created: attendance "Tutors and admins can manage attendance" / "Tutors manage own batch
--     attendance" (20260929_attendance_scope), payments "Tutors can edit/delete own recent payments" (20260927),
--     homework / test_papers / exams / tuition_timings "Tutors (and admins) can manage ..." (20260920).

-- ============================================================================================================
-- A. Helper volatility
-- ============================================================================================================
DO $$
DECLARE
    fn text;
BEGIN
    FOREACH fn IN ARRAY ARRAY[
        'public.get_auth_role()',
        'public.is_parent_of(uuid)',
        'public.is_parent_of_batch(uuid)',
        'public.teaches_my_batch(uuid)',
        'public.is_tutor_of_batch(uuid)',
        'public.can_access_student_files(text)',
        'public.can_manage_student(uuid)',
        'public.is_student_or_parent_of(uuid)'
    ] LOOP
        IF to_regprocedure(fn) IS NOT NULL
           AND (SELECT p.provolatile FROM pg_proc p WHERE p.oid = to_regprocedure(fn)) = 'v' THEN
            EXECUTE format('ALTER FUNCTION %s STABLE', fn);
            RAISE NOTICE 'marked STABLE: %', fn;
        END IF;
    END LOOP;
END
$$;

-- ============================================================================================================
-- B. Policy rewrites
-- ============================================================================================================
CREATE OR REPLACE FUNCTION pg_temp.svr_policy(
    p_table  text,
    p_policy text,
    p_cmd    text,   -- expected pg_policies.cmd: SELECT | INSERT | UPDATE | DELETE | ALL
    p_using  text,   -- NULL = leave USING as is
    p_check  text    -- NULL = leave WITH CHECK as is
) RETURNS text
LANGUAGE plpgsql AS $fn$
DECLARE
    v_cmd text;
    v_sql text;
BEGIN
    SELECT pol.cmd INTO v_cmd
      FROM pg_policies pol
     WHERE pol.schemaname = 'public' AND pol.tablename = p_table AND pol.policyname = p_policy;
    IF NOT FOUND THEN
        RETURN format('skip %s."%s": not present', p_table, p_policy);
    END IF;
    IF v_cmd <> p_cmd THEN
        RETURN format('skip %s."%s": is FOR %s, expected %s', p_table, p_policy, v_cmd, p_cmd);
    END IF;
    v_sql := format('ALTER POLICY %I ON public.%I', p_policy, p_table);
    IF p_using IS NOT NULL THEN
        v_sql := v_sql || ' USING (' || p_using || ')';
    END IF;
    IF p_check IS NOT NULL THEN
        v_sql := v_sql || ' WITH CHECK (' || p_check || ')';
    END IF;
    EXECUTE v_sql;
    RETURN format('ok %s."%s"', p_table, p_policy);
END
$fn$;

-- notifications ------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('notifications', 'Tutors and admins can insert notifications', 'INSERT', NULL,
    $c$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
       OR (select auth.role()) = 'service_role'$c$);
SELECT pg_temp.svr_policy('notifications', 'Users view own notifications', 'SELECT',
    $u$user_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('notifications', 'Users update own notifications', 'UPDATE',
    $u$user_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('notifications', 'Staff insert notifications', 'INSERT', NULL,
    $c$(select public.get_auth_role()) IN ('admin', 'tutor')$c$);
SELECT pg_temp.svr_policy('notifications', 'Users can view their own notifications', 'SELECT',
    $u$user_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('notifications', 'Users can update their own notifications', 'UPDATE',
    $u$user_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('notifications', 'Tutors and admins can create notifications', 'INSERT', NULL,
    $c$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))$c$);

-- messages -----------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('messages', 'Users can view own messages', 'SELECT',
    $u$sender_id = (select auth.uid()) OR receiver_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('messages', 'Users can send messages', 'INSERT', NULL,
    $c$sender_id = (select auth.uid())$c$);
SELECT pg_temp.svr_policy('messages', 'Users can update own messages', 'UPDATE',
    $u$sender_id = (select auth.uid()) OR receiver_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('messages', 'Admins view all messages', 'SELECT',
    $u$(select public.get_auth_role()) = 'admin'$u$, NULL);

-- attendance ---------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('attendance', 'Users can view relevant attendance', 'SELECT',
    $u$student_id = (select auth.uid())
       OR EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))$u$, NULL);
SELECT pg_temp.svr_policy('attendance', 'Parents can view linked student attendance', 'SELECT',
    $u$EXISTS (SELECT 1 FROM public.parent_student ps
               WHERE ps.parent_id = (select auth.uid()) AND ps.student_id = attendance.student_id)$u$, NULL);
SELECT pg_temp.svr_policy('attendance', 'Admins manage attendance', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);

-- payments -----------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('payments', 'Users can view relevant payments', 'SELECT',
    $u$student_id = (select auth.uid())
       OR EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role = 'admin')$u$, NULL);
SELECT pg_temp.svr_policy('payments', 'Admins can manage payments', 'ALL',
    $u$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role = 'admin')$u$, NULL);
SELECT pg_temp.svr_policy('payments', 'Parents can view linked student payments', 'SELECT',
    $u$EXISTS (SELECT 1 FROM public.parent_student ps
               WHERE ps.parent_id = (select auth.uid()) AND ps.student_id = payments.student_id)$u$, NULL);
SELECT pg_temp.svr_policy('payments', 'Tutors can view batch student payments', 'SELECT',
    $u$(select public.get_auth_role()) = 'tutor' AND EXISTS (
           SELECT 1 FROM public.enrollments e
           JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
           WHERE e.student_id = payments.student_id
             AND e.is_active = true
             AND bt.tutor_id = (select auth.uid())
       )$u$, NULL);
SELECT pg_temp.svr_policy('payments', 'Tutors can record batch student payments', 'INSERT', NULL,
    $c$(select public.get_auth_role()) = 'tutor'
       AND paid_by = (select auth.uid())
       AND verified_by IS NULL
       AND EXISTS (
           SELECT 1 FROM public.enrollments e
           JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
           WHERE e.student_id = payments.student_id
             AND e.is_active = true
             AND bt.tutor_id = (select auth.uid())
       )$c$);
SELECT pg_temp.svr_policy('payments', 'Tutors can update batch student payments', 'UPDATE',
    $u$(select public.get_auth_role()) = 'tutor' AND EXISTS (
           SELECT 1 FROM public.enrollments e
           JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
           WHERE e.student_id = payments.student_id
             AND e.is_active = true
             AND bt.tutor_id = (select auth.uid())
       )$u$,
    $c$(select public.get_auth_role()) = 'tutor' AND status IN ('paid', 'pending', 'failed') AND EXISTS (
           SELECT 1 FROM public.enrollments e
           JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
           WHERE e.student_id = payments.student_id
             AND e.is_active = true
             AND bt.tutor_id = (select auth.uid())
       )$c$);

-- enrollments --------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('enrollments', 'Users can view relevant enrollments', 'SELECT',
    $u$student_id = (select auth.uid())
       OR EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))$u$, NULL);
SELECT pg_temp.svr_policy('enrollments', 'Admins can manage enrollments', 'ALL',
    $u$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role = 'admin')$u$, NULL);

-- marks --------------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('marks', 'Users can view relevant marks', 'SELECT',
    $u$student_id = (select auth.uid())
       OR EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))$u$, NULL);
SELECT pg_temp.svr_policy('marks', 'Tutors and admins can manage marks', 'ALL',
    $u$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))$u$, NULL);
SELECT pg_temp.svr_policy('marks', 'Parents can view linked student marks', 'SELECT',
    $u$EXISTS (SELECT 1 FROM public.parent_student ps
               WHERE ps.parent_id = (select auth.uid()) AND ps.student_id = marks.student_id)$u$, NULL);

-- homework_submissions -----------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('homework_submissions', 'Users can view relevant submissions', 'SELECT',
    $u$student_id = (select auth.uid())
       OR EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))$u$, NULL);
SELECT pg_temp.svr_policy('homework_submissions', 'Students can submit homework', 'INSERT', NULL,
    $c$student_id = (select auth.uid())$c$);
SELECT pg_temp.svr_policy('homework_submissions', 'Students can update own submissions', 'UPDATE',
    $u$student_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('homework_submissions', 'Tutors and admins can manage submissions', 'ALL',
    $u$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))$u$, NULL);

-- test_submissions ---------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('test_submissions', 'Students can view own test submissions', 'SELECT',
    $u$student_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('test_submissions', 'Students can insert own test submissions', 'INSERT', NULL,
    $c$student_id = (select auth.uid())$c$);
SELECT pg_temp.svr_policy('test_submissions', 'Students can update own test submissions', 'UPDATE',
    $u$student_id = (select auth.uid()) AND grade IS NULL$u$, NULL);
SELECT pg_temp.svr_policy('test_submissions', 'Tutors can view test submissions', 'SELECT',
    $u$EXISTS (
           SELECT 1
           FROM public.test_papers tp
           LEFT JOIN public.batch_tutors bt ON bt.batch_id = tp.batch_id
           WHERE tp.id = test_submissions.test_paper_id
             AND (bt.tutor_id = (select auth.uid()) OR tp.uploaded_by = (select auth.uid()))
       )$u$, NULL);
SELECT pg_temp.svr_policy('test_submissions', 'Tutors can grade test submissions', 'UPDATE',
    $u$EXISTS (
           SELECT 1
           FROM public.test_papers tp
           LEFT JOIN public.batch_tutors bt ON bt.batch_id = tp.batch_id
           WHERE tp.id = test_submissions.test_paper_id
             AND (bt.tutor_id = (select auth.uid()) OR tp.uploaded_by = (select auth.uid()))
       )$u$, NULL);
SELECT pg_temp.svr_policy('test_submissions', 'Admins can manage all test submissions', 'ALL',
    $u$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role = 'admin')$u$, NULL);

-- quiz_submissions / quizzes -----------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('quiz_submissions', 'View quiz submissions', 'SELECT',
    $u$student_id = (select auth.uid())
       OR (select public.get_auth_role()) = 'admin'
       OR EXISTS (
           SELECT 1 FROM public.quizzes q JOIN public.batch_tutors bt ON bt.batch_id = q.batch_id
           WHERE q.id = quiz_submissions.quiz_id AND bt.tutor_id = (select auth.uid())
       )$u$, NULL);
SELECT pg_temp.svr_policy('quizzes', 'Staff view batch quizzes', 'SELECT',
    $u$(select public.get_auth_role()) = 'admin'
       OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = quizzes.batch_id AND bt.tutor_id = (select auth.uid()))$u$, NULL);
SELECT pg_temp.svr_policy('quizzes', 'Tutors create batch quizzes', 'INSERT', NULL,
    $c$created_by = (select auth.uid()) AND (
           (select public.get_auth_role()) = 'admin'
           OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = quizzes.batch_id AND bt.tutor_id = (select auth.uid()))
       )$c$);
SELECT pg_temp.svr_policy('quizzes', 'Owners manage quizzes', 'UPDATE',
    $u$created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin'$u$,
    $c$created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('quizzes', 'Owners delete quizzes', 'DELETE',
    $u$created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin'$u$, NULL);

-- doubts -------------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('doubts', 'View doubts', 'SELECT',
    $u$student_id = (select auth.uid())
       OR (select public.get_auth_role()) = 'admin'
       OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = doubts.batch_id AND bt.tutor_id = (select auth.uid()))$u$, NULL);
SELECT pg_temp.svr_policy('doubts', 'Resolve doubts', 'UPDATE',
    $u$student_id = (select auth.uid())
       OR (select public.get_auth_role()) = 'admin'
       OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = doubts.batch_id AND bt.tutor_id = (select auth.uid()))$u$, NULL);
SELECT pg_temp.svr_policy('doubts', 'Admins delete doubts', 'DELETE',
    $u$(select public.get_auth_role()) = 'admin' OR (student_id = (select auth.uid()) AND first_response_at IS NULL)$u$, NULL);

-- profiles (every PostgREST embed like sender:profiles(full_name) evaluates these per joined row) ---------------
SELECT pg_temp.svr_policy('profiles', 'Profiles select own', 'SELECT',
    $u$id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('profiles', 'Profiles update own', 'UPDATE',
    $u$id = (select auth.uid())$u$,
    $c$id = (select auth.uid())$c$);
SELECT pg_temp.svr_policy('profiles', 'Profiles insert self or admin', 'INSERT', NULL,
    $c$(select auth.uid()) = id OR (SELECT public.get_auth_role()) = 'admin'$c$);

-- homework -----------------------------------------------------------------------------------------------------
-- Inner unqualified student_id / batch_id / is_active bind to enrollments, exactly as in 20260403.
SELECT pg_temp.svr_policy('homework', 'Users can view homework', 'SELECT',
    $u$EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
       OR (
           student_id IS NULL AND
           EXISTS (
               SELECT 1
               FROM public.enrollments
               WHERE student_id = (select auth.uid())
                 AND batch_id = homework.batch_id
                 AND is_active = true
           )
       )
       OR student_id = (select auth.uid())$u$, NULL);
SELECT pg_temp.svr_policy('homework', 'Admins manage homework', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('homework', 'Tutors manage own batch homework', 'ALL',
    $u$(select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(homework.batch_id)$u$,
    $c$(select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(homework.batch_id)$c$);

-- exams --------------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('exams', 'Admins manage exams', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('exams', 'Tutors manage own batch exams', 'ALL',
    $u$(select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(exams.batch_id)$u$,
    $c$(select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(exams.batch_id)$c$);

-- test_papers --------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('test_papers', 'Admins manage test papers', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('test_papers', 'Tutors manage own batch test papers', 'ALL',
    $u$(select public.get_auth_role()) = 'tutor' AND (
           public.is_tutor_of_batch(test_papers.batch_id)
           OR (test_papers.batch_id IS NULL AND test_papers.uploaded_by = (select auth.uid()))
       )$u$,
    $c$(select public.get_auth_role()) = 'tutor' AND (
           public.is_tutor_of_batch(test_papers.batch_id)
           OR (test_papers.batch_id IS NULL AND test_papers.uploaded_by = (select auth.uid()))
       )$c$);

-- tuition_timings ----------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('tuition_timings', 'Authenticated users can view tuition timings', 'SELECT',
    $u$(select auth.role()) = 'authenticated'$u$, NULL);
SELECT pg_temp.svr_policy('tuition_timings', 'Tutors manage own batch tuition timings', 'ALL',
    $u$(select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(tuition_timings.batch_id)$u$,
    $c$(select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(tuition_timings.batch_id)$c$);

-- batch_materials ----------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('batch_materials', 'Admins manage batch materials', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$, NULL);
SELECT pg_temp.svr_policy('batch_materials', 'Tutors manage own batch materials', 'ALL',
    $u$(select public.get_auth_role()) = 'tutor' AND EXISTS (
           SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = batch_materials.batch_id AND bt.tutor_id = (select auth.uid())
       )$u$,
    $c$(select public.get_auth_role()) = 'tutor' AND uploaded_by = (select auth.uid()) AND EXISTS (
           SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = batch_materials.batch_id AND bt.tutor_id = (select auth.uid())
       )$c$);

-- leave_requests -----------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('leave_requests', 'Apply for leave', 'INSERT', NULL,
    $c$requested_by = (select auth.uid())
       AND status = 'pending'
       AND reviewed_by IS NULL AND reviewed_at IS NULL AND review_note IS NULL
       AND public.is_student_or_parent_of(student_id)$c$);

-- report_card_sends --------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('report_card_sends', 'View report card sends', 'SELECT',
    $u$(select public.get_auth_role()) = 'admin'
       OR student_id = (select auth.uid())
       OR EXISTS (SELECT 1 FROM public.parent_student ps WHERE ps.student_id = report_card_sends.student_id AND ps.parent_id = (select auth.uid()))
       OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
           SELECT 1 FROM public.enrollments e
           JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
           WHERE e.student_id = report_card_sends.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
       ))$u$, NULL);
SELECT pg_temp.svr_policy('report_card_sends', 'Staff record WhatsApp report cards', 'INSERT', NULL,
    $c$channel = 'whatsapp'
       AND status = 'sent'
       AND sent_by = (select auth.uid())
       AND (
           (select public.get_auth_role()) = 'admin'
           OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
               SELECT 1 FROM public.enrollments e
               JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
               WHERE e.student_id = report_card_sends.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
           ))
       )$c$);
SELECT pg_temp.svr_policy('report_card_sends', 'Admin manages report card sends', 'DELETE',
    $u$(select public.get_auth_role()) = 'admin'$u$, NULL);

-- revision quizzes ---------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('revision_quiz_schedules', 'View revision schedules', 'SELECT',
    $u$(select public.get_auth_role()) = 'admin'
       OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_schedules.batch_id AND bt.tutor_id = (select auth.uid()))
       OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.batch_id = revision_quiz_schedules.batch_id AND e.student_id = (select auth.uid()) AND e.is_active)$u$, NULL);
SELECT pg_temp.svr_policy('revision_quiz_schedules', 'Staff manage revision schedules', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'
       OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_schedules.batch_id AND bt.tutor_id = (select auth.uid()))$u$,
    $c$(select public.get_auth_role()) = 'admin'
       OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_schedules.batch_id AND bt.tutor_id = (select auth.uid()))$c$);
SELECT pg_temp.svr_policy('revision_quiz_runs', 'View revision runs', 'SELECT',
    $u$student_id = (select auth.uid())
       OR (select public.get_auth_role()) = 'admin'
       OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_runs.batch_id AND bt.tutor_id = (select auth.uid()))$u$, NULL);

-- admin-only tables ------------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('expenses', 'Admins manage expenses', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('other_income', 'Admins manage other income', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('expense_budgets', 'Admins manage expense budgets', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('payment_audit', 'Admins can view payment audit', 'SELECT',
    $u$(select public.get_auth_role()) = 'admin'$u$, NULL);
SELECT pg_temp.svr_policy('question_paper_folders', 'Admins manage question paper folders', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);
SELECT pg_temp.svr_policy('question_paper_assignments', 'Admins manage question paper assignments', 'ALL',
    $u$(select public.get_auth_role()) = 'admin'$u$,
    $c$(select public.get_auth_role()) = 'admin'$c$);

-- push_subscriptions -------------------------------------------------------------------------------------------
SELECT pg_temp.svr_policy('push_subscriptions', 'Service role can manage push subscriptions', 'ALL',
    $u$(select auth.role()) = 'service_role'$u$, NULL);

DROP FUNCTION IF EXISTS pg_temp.svr_policy(text, text, text, text, text);

-- Verify (as postgres): policies still calling auth.uid()/get_auth_role() per row on public tables
--   SELECT tablename, policyname, cmd FROM pg_policies
--    WHERE schemaname = 'public'
--      AND (   (qual       ~ 'auth\.(uid|role)\(\)|get_auth_role\(\)' AND qual       !~* '\(\s*select\s+(auth\.(uid|role)|public\.get_auth_role)')
--           OR (with_check ~ 'auth\.(uid|role)\(\)|get_auth_role\(\)' AND with_check !~* '\(\s*select\s+(auth\.(uid|role)|public\.get_auth_role)'))
--    ORDER BY 1, 2;
-- (rough filter: the remaining rows are the SKIPPED ones listed at the top.)

NOTIFY pgrst, 'reload schema';
