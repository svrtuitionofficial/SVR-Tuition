-- Weekly revision quizzes: a per-batch schedule (tutor picks day/time), and one personal quiz per student per week
-- built by the backend (src/app/api/revision-quizzes/generate.ts, service role) from last week's missed questions.
-- Generated quizzes are ordinary rows in public.quizzes (student_ids = {student}), so the existing student RPCs serve
-- them and keep the answer key hidden until submit. Idempotent. Apply via Supabase SQL Editor.
-- Requires 20260912_quizzes_doubts.sql and 20260914_quiz_assign_timer.sql.

-- ============================================
-- 1. SCHEDULE (one row per batch)
-- ============================================
CREATE TABLE IF NOT EXISTS public.revision_quiz_schedules (
    batch_id UUID PRIMARY KEY REFERENCES public.batches(id) ON DELETE CASCADE,
    weekday SMALLINT NOT NULL DEFAULT 0 CHECK (weekday BETWEEN 0 AND 6), -- 0 = Sunday (IST)
    time_ist TEXT NOT NULL DEFAULT '10:00' CHECK (time_ist ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
    duration_minutes INTEGER NOT NULL DEFAULT 20 CHECK (duration_minutes BETWEEN 1 AND 180),
    question_count INTEGER NOT NULL DEFAULT 10 CHECK (question_count BETWEEN 1 AND 50),
    enabled BOOLEAN NOT NULL DEFAULT true,
    updated_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.revision_quiz_schedules ENABLE ROW LEVEL SECURITY;

-- Server clock + real editor: a run only counts when it falls after the last save.
CREATE OR REPLACE FUNCTION public.revision_quiz_schedules_touch()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at := now();
    NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_revision_quiz_schedules_touch ON public.revision_quiz_schedules;
CREATE TRIGGER trg_revision_quiz_schedules_touch BEFORE INSERT OR UPDATE ON public.revision_quiz_schedules
    FOR EACH ROW EXECUTE FUNCTION public.revision_quiz_schedules_touch();

DROP POLICY IF EXISTS "View revision schedules" ON public.revision_quiz_schedules;
CREATE POLICY "View revision schedules" ON public.revision_quiz_schedules
    FOR SELECT USING (
        public.get_auth_role() = 'admin'
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_schedules.batch_id AND bt.tutor_id = (select auth.uid()))
        OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.batch_id = revision_quiz_schedules.batch_id AND e.student_id = (select auth.uid()) AND e.is_active)
    );

DROP POLICY IF EXISTS "Staff manage revision schedules" ON public.revision_quiz_schedules;
CREATE POLICY "Staff manage revision schedules" ON public.revision_quiz_schedules
    FOR ALL USING (
        public.get_auth_role() = 'admin'
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_schedules.batch_id AND bt.tutor_id = (select auth.uid()))
    ) WITH CHECK (
        public.get_auth_role() = 'admin'
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_schedules.batch_id AND bt.tutor_id = (select auth.uid()))
    );

-- ============================================
-- 2. RUNS (one row per student per week; the UNIQUE key is the duplicate guard)
-- ============================================
CREATE TABLE IF NOT EXISTS public.revision_quiz_runs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    week_start DATE NOT NULL, -- Monday (IST) of the week the scheduled run falls in
    quiz_id UUID REFERENCES public.quizzes(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (batch_id, student_id, week_start)
);
CREATE INDEX IF NOT EXISTS idx_revision_quiz_runs_quiz ON public.revision_quiz_runs(quiz_id);
CREATE INDEX IF NOT EXISTS idx_revision_quiz_runs_student ON public.revision_quiz_runs(student_id);

ALTER TABLE public.revision_quiz_runs ENABLE ROW LEVEL SECURITY;

-- Read-only for people; only the service role (backend) writes runs.
DROP POLICY IF EXISTS "View revision runs" ON public.revision_quiz_runs;
CREATE POLICY "View revision runs" ON public.revision_quiz_runs
    FOR SELECT USING (
        student_id = (select auth.uid())
        OR public.get_auth_role() = 'admin'
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = revision_quiz_runs.batch_id AND bt.tutor_id = (select auth.uid()))
    );

-- Personal revision quizzes would flood the tutor's "My Tests" list (one per student per week). Hide them from direct
-- reads; tutors follow them through the shared weekly exam in Results, students through the SECURITY DEFINER RPCs.
DROP POLICY IF EXISTS "Hide personal revision quizzes" ON public.quizzes;
CREATE POLICY "Hide personal revision quizzes" ON public.quizzes
    AS RESTRICTIVE FOR SELECT USING (
        NOT EXISTS (SELECT 1 FROM public.revision_quiz_runs r WHERE r.quiz_id = quizzes.id)
    );

-- ============================================
-- 3. NO PER-SUBMISSION TUTOR PINGS FOR PERSONAL REVISION QUIZZES
-- ============================================
-- Same as 20260914_quiz_assign_timer.sql, except a quiz linked to a revision run skips the tutor notification: one
-- personal quiz per student per week would otherwise ping every batch tutor N times a week with a link to a list
-- that hides the quiz. Grading and the marks row are unchanged, so Results still shows the shared weekly exam.
CREATE OR REPLACE FUNCTION public.quiz_finalize_attempt(p_sub_id UUID, p_answers JSONB, p_timed_out BOOLEAN)
RETURNS VOID AS $$
DECLARE
    s public.quiz_submissions;
    q public.quizzes;
    v_score NUMERIC := 0;
    v_name TEXT;
BEGIN
    SELECT * INTO s FROM public.quiz_submissions WHERE id = p_sub_id FOR UPDATE;
    IF NOT FOUND OR s.submitted_at IS NOT NULL THEN RETURN; END IF;
    SELECT * INTO q FROM public.quizzes WHERE id = s.quiz_id;
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'array' THEN p_answers := '[]'::jsonb; END IF;

    SELECT COALESCE(SUM(CASE WHEN (p_answers ->> (t.i - 1)::int) = (t.x ->> 'correctIndex')
                             THEN GREATEST(COALESCE((t.x ->> 'points')::numeric, 1), 1) ELSE 0 END), 0)
      INTO v_score
      FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i);

    UPDATE public.quiz_submissions
       SET answers = p_answers, score = v_score, max_score = q.max_score, submitted_at = now(), timed_out = p_timed_out
     WHERE id = p_sub_id;

    -- Land the score in marks so Results / report cards pick it up.
    IF q.exam_id IS NULL THEN
        INSERT INTO public.exams (name, description, batch_id, category, exam_date, total_marks, created_by)
        VALUES (q.title, 'Online quiz (auto-graded)', q.batch_id, 'tuition', (now() AT TIME ZONE 'Asia/Kolkata')::date, q.max_score, q.created_by)
        RETURNING id INTO q.exam_id;
        UPDATE public.quizzes SET exam_id = q.exam_id WHERE id = q.id;
    END IF;
    INSERT INTO public.marks (exam_id, student_id, score, remarks, graded_by)
    VALUES (q.exam_id, s.student_id, v_score, 'Auto-graded online quiz', q.created_by)
    ON CONFLICT (exam_id, student_id) DO UPDATE SET score = EXCLUDED.score;

    -- Personal revision quizzes: tutors follow them through the shared weekly exam in Results, not per submission.
    IF EXISTS (SELECT 1 FROM public.revision_quiz_runs r WHERE r.quiz_id = q.id) THEN RETURN; END IF;

    -- Tell the batch tutors (and the quiz author) in-app.
    SELECT COALESCE(NULLIF(trim(full_name), ''), email, 'Student') INTO v_name FROM public.profiles WHERE id = s.student_id;
    INSERT INTO public.notifications (user_id, sender_id, sender_name, title, message, type, priority, related_id, link)
    SELECT t.tutor_id, s.student_id, v_name,
           CASE WHEN p_timed_out THEN 'Quiz time ended' ELSE 'Quiz submitted' END,
           v_name || CASE WHEN p_timed_out THEN ' ran out of time on "' ELSE ' submitted "' END || q.title || '" · '
             || v_score::text || '/' || q.max_score::text,
           'test', CASE WHEN p_timed_out THEN 'high' ELSE 'normal' END, q.id, '/tutor/quiz-builder'
      FROM (SELECT bt.tutor_id FROM public.batch_tutors bt WHERE bt.batch_id = q.batch_id
            UNION SELECT q.created_by) t
     WHERE t.tutor_id IS NOT NULL;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;
REVOKE ALL ON FUNCTION public.quiz_finalize_attempt(UUID, JSONB, BOOLEAN) FROM PUBLIC, anon, authenticated;
