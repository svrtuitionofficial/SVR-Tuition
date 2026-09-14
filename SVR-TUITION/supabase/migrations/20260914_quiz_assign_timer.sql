-- Quiz builder v2: assign to selected students, server-side answer autosave, timer enforcement,
-- timed-out finalisation, tutor overview + in-app notifications to tutors. Idempotent. Apply via Supabase SQL Editor.
-- Requires 20260912_quizzes_doubts.sql.

ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS student_ids UUID[]; -- NULL = whole batch
ALTER TABLE public.quiz_submissions ADD COLUMN IF NOT EXISTS timed_out BOOLEAN NOT NULL DEFAULT false;

-- Students never write quiz_submissions directly (score column lives there); the RPCs below do it.
DROP POLICY IF EXISTS "Students can insert own submission" ON public.quiz_submissions;
DROP POLICY IF EXISTS "Students can update own submission" ON public.quiz_submissions;

-- ============================================
-- Grade + lock one attempt. Internal (not granted). Idempotent per attempt.
-- ============================================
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

-- ============================================
-- Student RPCs
-- ============================================
DROP FUNCTION IF EXISTS public.student_quizzes();
CREATE FUNCTION public.student_quizzes()
RETURNS TABLE (
    id UUID, batch_id UUID, batch_name TEXT, title TEXT, description TEXT, duration_minutes INTEGER,
    max_score NUMERIC, question_count INTEGER, created_at TIMESTAMPTZ, started_at TIMESTAMPTZ, submitted_at TIMESTAMPTZ,
    score NUMERIC, timed_out BOOLEAN
) AS $$
    SELECT q.id, q.batch_id, b.name, q.title, q.description, q.duration_minutes, q.max_score::numeric,
           jsonb_array_length(q.questions), q.created_at, s.started_at, s.submitted_at, s.score::numeric, COALESCE(s.timed_out, false)
    FROM public.quizzes q
    JOIN public.enrollments e ON e.batch_id = q.batch_id AND e.student_id = (select auth.uid()) AND e.is_active
    JOIN public.batches b ON b.id = q.batch_id
    LEFT JOIN public.quiz_submissions s ON s.quiz_id = q.id AND s.student_id = (select auth.uid())
    WHERE q.is_published AND (q.student_ids IS NULL OR (select auth.uid()) = ANY (q.student_ids))
    ORDER BY q.created_at DESC
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public;

-- Start (or resume) an attempt. Expired attempts are finalised with the autosaved answers before returning.
CREATE OR REPLACE FUNCTION public.student_quiz_open(p_quiz_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    q public.quizzes;
    s public.quiz_submissions;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_published;
    IF NOT FOUND
       OR NOT EXISTS (SELECT 1 FROM public.enrollments WHERE batch_id = q.batch_id AND student_id = v_uid AND is_active)
       OR NOT (q.student_ids IS NULL OR v_uid = ANY (q.student_ids)) THEN
        RAISE EXCEPTION 'Quiz not found';
    END IF;

    INSERT INTO public.quiz_submissions (quiz_id, student_id) VALUES (q.id, v_uid)
    ON CONFLICT (quiz_id, student_id) DO NOTHING;
    SELECT * INTO s FROM public.quiz_submissions WHERE quiz_id = q.id AND student_id = v_uid;

    IF s.submitted_at IS NULL AND now() > s.started_at + make_interval(mins => q.duration_minutes) + interval '20 seconds' THEN
        PERFORM public.quiz_finalize_attempt(s.id, s.answers, true);
        SELECT * INTO s FROM public.quiz_submissions WHERE id = s.id;
    END IF;

    RETURN jsonb_build_object(
        'id', q.id, 'title', q.title, 'description', q.description,
        'duration_minutes', q.duration_minutes, 'max_score', q.max_score,
        'started_at', s.started_at, 'submitted_at', s.submitted_at, 'score', s.score, 'answers', s.answers,
        'timed_out', s.timed_out, 'server_now', now(),
        'questions', CASE WHEN s.submitted_at IS NULL
            THEN (SELECT jsonb_agg(x - 'correctIndex' - 'explanation' ORDER BY i) FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i))
            ELSE q.questions END
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Autosave answers mid-attempt so a closed app / dead battery still gets graded when the clock runs out.
CREATE OR REPLACE FUNCTION public.student_quiz_save(p_quiz_id UUID, p_answers JSONB)
RETURNS VOID AS $$
BEGIN
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'array' THEN RAISE EXCEPTION 'Invalid answers'; END IF;
    UPDATE public.quiz_submissions SET answers = p_answers
     WHERE quiz_id = p_quiz_id AND student_id = auth.uid() AND submitted_at IS NULL;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Submit: grades server-side; a submit after the deadline (+20 s network grace) is recorded as timed out.
CREATE OR REPLACE FUNCTION public.student_quiz_submit(p_quiz_id UUID, p_answers JSONB)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    q public.quizzes;
    s public.quiz_submissions;
BEGIN
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'array' THEN RAISE EXCEPTION 'Invalid answers'; END IF;
    SELECT * INTO s FROM public.quiz_submissions WHERE quiz_id = p_quiz_id AND student_id = v_uid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Start the quiz first'; END IF;
    IF s.submitted_at IS NULL THEN
        SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id;
        PERFORM public.quiz_finalize_attempt(s.id, p_answers,
            now() > s.started_at + make_interval(mins => q.duration_minutes) + interval '20 seconds');
    END IF;
    RETURN public.student_quiz_open(p_quiz_id);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ============================================
-- Tutor overview: one row per assigned student per quiz (plus anyone who attempted).
-- Finalises expired in-progress attempts first, so "time ended" shows without the student reopening the app.
-- ============================================
CREATE OR REPLACE FUNCTION public.tutor_quiz_overview(p_quiz_ids UUID[])
RETURNS TABLE (
    quiz_id UUID, student_id UUID, student_name TEXT,
    started_at TIMESTAMPTZ, submitted_at TIMESTAMPTZ, score NUMERIC, timed_out BOOLEAN
) AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_ids UUID[];
    r RECORD;
BEGIN
    IF public.get_auth_role() NOT IN ('admin', 'tutor') THEN RAISE EXCEPTION 'Not allowed'; END IF;
    SELECT array_agg(q.id) INTO v_ids FROM public.quizzes q
     WHERE q.id = ANY (p_quiz_ids)
       AND (public.get_auth_role() = 'admin' OR q.created_by = v_uid
            OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = q.batch_id AND bt.tutor_id = v_uid));
    IF v_ids IS NULL THEN RETURN; END IF;

    FOR r IN SELECT s.id, s.answers FROM public.quiz_submissions s JOIN public.quizzes q ON q.id = s.quiz_id
              WHERE s.quiz_id = ANY (v_ids) AND s.submitted_at IS NULL
                AND now() > s.started_at + make_interval(mins => q.duration_minutes) + interval '20 seconds'
    LOOP
        PERFORM public.quiz_finalize_attempt(r.id, r.answers, true);
    END LOOP;

    RETURN QUERY
    SELECT q.id, p.id, COALESCE(NULLIF(trim(p.full_name), ''), p.email),
           s.started_at, s.submitted_at, s.score::numeric, COALESCE(s.timed_out, false)
      FROM public.quizzes q
      JOIN LATERAL (
          SELECT e.student_id FROM public.enrollments e
           WHERE e.batch_id = q.batch_id AND e.is_active AND (q.student_ids IS NULL OR e.student_id = ANY (q.student_ids))
          UNION
          SELECT s2.student_id FROM public.quiz_submissions s2 WHERE s2.quiz_id = q.id
      ) a ON true
      JOIN public.profiles p ON p.id = a.student_id
      LEFT JOIN public.quiz_submissions s ON s.quiz_id = q.id AND s.student_id = a.student_id
     WHERE q.id = ANY (v_ids)
     ORDER BY q.id, s.submitted_at DESC NULLS LAST, 3;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

REVOKE ALL ON FUNCTION public.student_quizzes() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.student_quiz_open(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.student_quiz_save(UUID, JSONB) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.student_quiz_submit(UUID, JSONB) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.tutor_quiz_overview(UUID[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.student_quizzes() TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_quiz_open(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_quiz_save(UUID, JSONB) TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_quiz_submit(UUID, JSONB) TO authenticated;
GRANT EXECUTE ON FUNCTION public.tutor_quiz_overview(UUID[]) TO authenticated;
