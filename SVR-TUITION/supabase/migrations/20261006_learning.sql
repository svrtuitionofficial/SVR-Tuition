-- v4.0 Learning: Syllabus tracker (T3), chapter tagging + topic mastery (T4), progress insights (S5), mock tests (S7).
-- Idempotent. Apply via Supabase SQL Editor.
-- Requires 20260912_quizzes_doubts.sql, 20260914_quiz_assign_timer.sql, 20260920_mobile_parity_fixes.sql
-- (is_tutor_of_batch / is_parent_of / is_parent_of_batch helpers).
--
-- Additive only: existing quizzes, quiz_submissions and their RPCs are untouched. Mock tests are rows in
-- public.quizzes with is_mock = true; they are kept unpublished (so student_quizzes / student_quiz_open never serve
-- them), hidden from direct quizzes reads by a RESTRICTIVE policy (so the quiz builder never lists or grades them),
-- and their attempts live in public.mock_attempts, graded only by the SECURITY DEFINER RPCs below.

-- ==========================================================================================
-- 0. Helpers
-- ==========================================================================================
-- Text -> uuid without throwing on junk (question jsonb is client-written).
CREATE OR REPLACE FUNCTION public.learning_uuid(p text)
RETURNS uuid LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN p::uuid END
$$;

-- Text -> int without throwing (answers / correctIndex are client-written jsonb).
CREATE OR REPLACE FUNCTION public.learning_int(p text)
RETURNS INTEGER LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p ~ '^-?\d{1,9}$' THEN p::int END
$$;

-- Text -> numeric without throwing.
CREATE OR REPLACE FUNCTION public.learning_num(p text)
RETURNS NUMERIC LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p ~ '^-?\d{1,9}(\.\d{1,6})?$' THEN p::numeric END
$$;

-- ==========================================================================================
-- 1. SYLLABUS CHAPTERS (T3)
-- ==========================================================================================
CREATE TABLE IF NOT EXISTS public.syllabus_chapters (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    subject TEXT CHECK (subject IS NULL OR length(subject) <= 80),
    chapter_no INTEGER CHECK (chapter_no IS NULL OR chapter_no BETWEEN 0 AND 9999),
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 200),
    planned_start DATE,
    planned_end DATE,
    covered_at DATE,
    covered_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    notes TEXT CHECK (notes IS NULL OR length(notes) <= 2000),
    sort INTEGER NOT NULL DEFAULT 0,
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT syllabus_planned_range CHECK (planned_start IS NULL OR planned_end IS NULL OR planned_end >= planned_start)
);
CREATE INDEX IF NOT EXISTS idx_syllabus_chapters_batch ON public.syllabus_chapters(batch_id, sort);
-- Tutor dashboard "behind schedule" lookup.
CREATE INDEX IF NOT EXISTS idx_syllabus_chapters_due ON public.syllabus_chapters(planned_end) WHERE covered_at IS NULL;

ALTER TABLE public.syllabus_chapters ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "View syllabus chapters" ON public.syllabus_chapters;
CREATE POLICY "View syllabus chapters" ON public.syllabus_chapters
    FOR SELECT TO authenticated USING (
        public.get_auth_role() = 'admin'
        OR public.is_tutor_of_batch(batch_id)
        OR EXISTS (SELECT 1 FROM public.enrollments e
                    WHERE e.batch_id = syllabus_chapters.batch_id AND e.student_id = (select auth.uid()) AND e.is_active)
        OR public.is_parent_of_batch(batch_id)
    );

DROP POLICY IF EXISTS "Staff write syllabus chapters" ON public.syllabus_chapters;
CREATE POLICY "Staff write syllabus chapters" ON public.syllabus_chapters
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin' OR public.is_tutor_of_batch(batch_id))
    WITH CHECK (public.get_auth_role() = 'admin' OR public.is_tutor_of_batch(batch_id));

-- covered_by / updated_at are stamped server-side.
CREATE OR REPLACE FUNCTION public.syllabus_chapters_stamp()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at := now();
    IF NEW.covered_at IS NULL THEN
        NEW.covered_by := NULL;
    ELSIF TG_OP = 'INSERT' OR OLD.covered_at IS NULL OR OLD.covered_at <> NEW.covered_at THEN
        NEW.covered_by := auth.uid();
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = public;

DROP TRIGGER IF EXISTS trg_syllabus_chapters_stamp ON public.syllabus_chapters;
CREATE TRIGGER trg_syllabus_chapters_stamp BEFORE INSERT OR UPDATE ON public.syllabus_chapters
    FOR EACH ROW EXECUTE FUNCTION public.syllabus_chapters_stamp();

-- Reorder in one round trip. SECURITY INVOKER: RLS decides which rows the caller may move.
CREATE OR REPLACE FUNCTION public.syllabus_reorder(p_batch_id UUID, p_ids UUID[])
RETURNS VOID AS $$
    UPDATE public.syllabus_chapters c
       SET sort = o.ord::int - 1
      FROM unnest(p_ids) WITH ORDINALITY o(id, ord)
     WHERE c.id = o.id AND c.batch_id = p_batch_id AND c.sort IS DISTINCT FROM o.ord::int - 1;
$$ LANGUAGE sql SECURITY INVOKER SET search_path = public;

REVOKE ALL ON FUNCTION public.syllabus_reorder(UUID, UUID[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.syllabus_reorder(UUID, UUID[]) TO authenticated;

-- ==========================================================================================
-- 2. CHAPTER TAGS (T4)
-- ==========================================================================================
-- Exams: one chapter (tutors already update exams of their batches through RLS).
ALTER TABLE public.exams ADD COLUMN IF NOT EXISTS chapter_id UUID REFERENCES public.syllabus_chapters(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_exams_chapter ON public.exams(chapter_id) WHERE chapter_id IS NOT NULL;

-- Quiz questions carry an optional "chapter_id" key inside quizzes.questions (absence = untagged). Only the quiz owner
-- may UPDATE quizzes through RLS, so tagging goes through this RPC, which lets every tutor of the batch tag.
-- p_tags: jsonb array aligned with questions; each element a chapter uuid string or null (= remove tag).
CREATE OR REPLACE FUNCTION public.learning_tag_quiz(p_quiz_id UUID, p_tags JSONB)
RETURNS VOID AS $$
DECLARE
    q public.quizzes;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id FOR UPDATE;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid() OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Quiz not found';
    END IF;
    IF p_tags IS NULL OR jsonb_typeof(p_tags) <> 'array' OR jsonb_array_length(p_tags) <> jsonb_array_length(q.questions) THEN
        RAISE EXCEPTION 'Tags must match the question count';
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(p_tags) t(v)
         WHERE t.v IS NOT NULL AND NOT EXISTS (
             SELECT 1 FROM public.syllabus_chapters c WHERE c.id = public.learning_uuid(t.v) AND c.batch_id = q.batch_id)
    ) THEN
        RAISE EXCEPTION 'Pick chapters from this batch''s syllabus';
    END IF;
    UPDATE public.quizzes
       SET questions = (
           SELECT jsonb_agg(
                      CASE WHEN jsonb_typeof(x) <> 'object' THEN x
                           WHEN p_tags -> (i - 1)::int IS NULL OR jsonb_typeof(p_tags -> (i - 1)::int) = 'null' THEN x - 'chapter_id'
                           ELSE jsonb_set(x, '{chapter_id}', p_tags -> (i - 1)::int) END
                      ORDER BY i)
             FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i))
     WHERE id = q.id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

REVOKE ALL ON FUNCTION public.learning_tag_quiz(UUID, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.learning_tag_quiz(UUID, JSONB) TO authenticated;

-- ==========================================================================================
-- 3. MOCK TESTS (S7) — columns on quizzes + attempts table
-- ==========================================================================================
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS is_mock BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS sections JSONB;             -- [{ "name": text, "count": int }] contiguous over questions
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS negative_marking NUMERIC NOT NULL DEFAULT 0; -- marks deducted per wrong answer
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS shuffle BOOLEAN NOT NULL DEFAULT false;      -- shuffle within sections, per student
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS opens_at TIMESTAMPTZ;
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS closes_at TIMESTAMPTZ;
DO $$ BEGIN
    ALTER TABLE public.quizzes ADD CONSTRAINT quizzes_negative_marking_range CHECK (negative_marking >= 0 AND negative_marking <= 100);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
    ALTER TABLE public.quizzes ADD CONSTRAINT quizzes_mock_window CHECK (opens_at IS NULL OR closes_at IS NULL OR closes_at > opens_at);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE INDEX IF NOT EXISTS idx_quizzes_mock ON public.quizzes(batch_id, created_at DESC) WHERE is_mock;

-- Mocks are never "published" quizzes: the regular quiz RPCs (no negative marking, no windows) must not serve them.
CREATE OR REPLACE FUNCTION public.quizzes_mock_guard()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.is_mock THEN NEW.is_published := false; END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = public;

DROP TRIGGER IF EXISTS trg_quizzes_mock_guard ON public.quizzes;
CREATE TRIGGER trg_quizzes_mock_guard BEFORE INSERT OR UPDATE ON public.quizzes
    FOR EACH ROW EXECUTE FUNCTION public.quizzes_mock_guard();

-- Quiz builder / question bank read quizzes directly: keep mocks out of those lists (they have their own screens/RPCs).
DROP POLICY IF EXISTS "Hide mock tests from quiz reads" ON public.quizzes;
CREATE POLICY "Hide mock tests from quiz reads" ON public.quizzes
    AS RESTRICTIVE FOR SELECT USING (NOT is_mock);

-- answers: { "<question index>": { "choice": int|null, "time": seconds, "review": bool } } keyed by ORIGINAL index.
CREATE TABLE IF NOT EXISTS public.mock_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    quiz_id UUID NOT NULL REFERENCES public.quizzes(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deadline_at TIMESTAMPTZ NOT NULL,
    submitted_at TIMESTAMPTZ,
    auto_submitted BOOLEAN NOT NULL DEFAULT false,
    question_order INTEGER[] NOT NULL DEFAULT '{}',
    answers JSONB NOT NULL DEFAULT '{}'::jsonb,
    score NUMERIC,
    max_score NUMERIC,
    correct INTEGER,
    wrong INTEGER,
    unattempted INTEGER,
    UNIQUE (quiz_id, student_id)
);
CREATE INDEX IF NOT EXISTS idx_mock_attempts_student ON public.mock_attempts(student_id);
CREATE INDEX IF NOT EXISTS idx_mock_attempts_quiz_score ON public.mock_attempts(quiz_id, score DESC) WHERE submitted_at IS NOT NULL;

ALTER TABLE public.mock_attempts ENABLE ROW LEVEL SECURITY;
-- Read-only through RLS; every write goes through the RPCs (score lives here).
DROP POLICY IF EXISTS "View mock attempts" ON public.mock_attempts;
CREATE POLICY "View mock attempts" ON public.mock_attempts
    FOR SELECT TO authenticated USING (
        student_id = (select auth.uid())
        OR public.get_auth_role() = 'admin'
        OR public.is_parent_of(student_id)
        OR EXISTS (SELECT 1 FROM public.quizzes q WHERE q.id = mock_attempts.quiz_id AND public.is_tutor_of_batch(q.batch_id))
    );

-- Per-student question order: sections stay contiguous; shuffled inside each section when p_shuffle.
CREATE OR REPLACE FUNCTION public.mock_build_order(p_n INTEGER, p_sections JSONB, p_shuffle BOOLEAN)
RETURNS INTEGER[] AS $$
DECLARE
    v_out INTEGER[] := '{}';
    v_start INTEGER := 0;
    v_cnt INTEGER;
    s JSONB;
BEGIN
    IF p_sections IS NOT NULL AND jsonb_typeof(p_sections) = 'array' THEN
        FOR s IN SELECT * FROM jsonb_array_elements(p_sections) LOOP
            v_cnt := LEAST(GREATEST(COALESCE(public.learning_int(s ->> 'count'), 0), 0), p_n - v_start);
            v_out := v_out || ARRAY(SELECT g FROM generate_series(v_start, v_start + v_cnt - 1) g
                                    ORDER BY CASE WHEN p_shuffle THEN random() ELSE g END);
            v_start := v_start + v_cnt;
        END LOOP;
    END IF;
    IF v_start < p_n THEN
        v_out := v_out || ARRAY(SELECT g FROM generate_series(v_start, p_n - 1) g ORDER BY CASE WHEN p_shuffle THEN random() ELSE g END);
    END IF;
    RETURN v_out;
END;
$$ LANGUAGE plpgsql VOLATILE SET search_path = public;

-- Grade + lock one mock attempt. Internal (not granted). Idempotent per attempt.
-- Score = sum(points of correct) - negative_marking * wrong. Unanswered = no penalty.
CREATE OR REPLACE FUNCTION public.mock_finalize(p_attempt_id UUID, p_answers JSONB, p_auto BOOLEAN)
RETURNS VOID AS $$
DECLARE
    a public.mock_attempts;
    q public.quizzes;
    v_correct INTEGER;
    v_wrong INTEGER;
    v_un INTEGER;
    v_earned NUMERIC;
    v_max NUMERIC;
    v_score NUMERIC;
BEGIN
    SELECT * INTO a FROM public.mock_attempts WHERE id = p_attempt_id FOR UPDATE;
    IF NOT FOUND OR a.submitted_at IS NOT NULL THEN RETURN; END IF;
    SELECT * INTO q FROM public.quizzes WHERE id = a.quiz_id;
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'object' THEN p_answers := a.answers; END IF;

    SELECT count(*) FILTER (WHERE g.ch IS NOT NULL AND g.ch = g.ci),
           count(*) FILTER (WHERE g.ch IS NOT NULL AND g.ch IS DISTINCT FROM g.ci),
           count(*) FILTER (WHERE g.ch IS NULL),
           COALESCE(sum(g.pts) FILTER (WHERE g.ch IS NOT NULL AND g.ch = g.ci), 0),
           COALESCE(sum(g.pts), 0)
      INTO v_correct, v_wrong, v_un, v_earned, v_max
      FROM (
          SELECT GREATEST(COALESCE(public.learning_num(t.x ->> 'points'), 1), 1) AS pts,
                 public.learning_int(t.x ->> 'correctIndex') AS ci,
                 public.learning_int(p_answers -> (t.i - 1)::text ->> 'choice') AS ch
            FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i)
      ) g;

    v_score := v_earned - q.negative_marking * v_wrong;

    UPDATE public.mock_attempts
       SET answers = p_answers, submitted_at = now(), auto_submitted = p_auto,
           score = v_score, max_score = v_max, correct = v_correct, wrong = v_wrong, unattempted = v_un
     WHERE id = a.id;

    -- Results / report cards / insights read marks (integer column, never negative).
    IF q.exam_id IS NOT NULL THEN
        INSERT INTO public.marks (exam_id, student_id, score, remarks, graded_by)
        VALUES (q.exam_id, a.student_id, GREATEST(round(v_score), 0), 'Mock test (auto-graded)', q.created_by)
        ON CONFLICT (exam_id, student_id) DO UPDATE SET score = EXCLUDED.score, remarks = EXCLUDED.remarks;
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;
REVOKE ALL ON FUNCTION public.mock_finalize(UUID, JSONB, BOOLEAN) FROM PUBLIC, anon, authenticated;

-- Create or edit a mock test (tutor of the batch / admin). Questions, sections, duration, marking and shuffle are
-- locked once any student has started; title, notes and the window stay editable.
CREATE OR REPLACE FUNCTION public.mock_save_test(
    p_id UUID, p_batch_id UUID, p_title TEXT, p_description TEXT, p_questions JSONB, p_sections JSONB,
    p_duration INTEGER, p_negative NUMERIC, p_shuffle BOOLEAN, p_opens_at TIMESTAMPTZ, p_closes_at TIMESTAMPTZ,
    p_student_ids UUID[] DEFAULT NULL)
RETURNS UUID AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT := public.get_auth_role();
    q public.quizzes;
    v_n INTEGER;
    v_sec_total INTEGER;
    v_id UUID;
    v_max INTEGER;
BEGIN
    IF v_role NOT IN ('admin', 'tutor') OR NOT (v_role = 'admin' OR public.is_tutor_of_batch(p_batch_id)) THEN
        RAISE EXCEPTION 'Not allowed for this batch';
    END IF;
    IF p_title IS NULL OR length(trim(p_title)) = 0 OR length(p_title) > 200 THEN RAISE EXCEPTION 'Enter a title'; END IF;
    IF p_questions IS NULL OR jsonb_typeof(p_questions) <> 'array' OR jsonb_array_length(p_questions) = 0 THEN
        RAISE EXCEPTION 'Add at least one question';
    END IF;
    v_n := jsonb_array_length(p_questions);
    IF v_n > 300 THEN RAISE EXCEPTION 'Max 300 questions'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_questions) x
                WHERE CASE WHEN jsonb_typeof(x) <> 'object' OR COALESCE(jsonb_typeof(x -> 'options'), '') <> 'array' THEN true
                           ELSE length(trim(COALESCE(x ->> 'prompt', ''))) = 0
                                OR jsonb_array_length(x -> 'options') < 2
                                OR (x ? 'points' AND public.learning_int(x ->> 'points') IS NULL) -- quizzes_before_insert casts points to int
                                OR COALESCE(public.learning_int(x ->> 'correctIndex'), -1) NOT BETWEEN 0 AND jsonb_array_length(x -> 'options') - 1
                      END) THEN
        RAISE EXCEPTION 'Every question needs text, 2+ options and a correct answer';
    END IF;
    IF p_sections IS NOT NULL AND jsonb_typeof(p_sections) = 'array' AND jsonb_array_length(p_sections) > 0 THEN
        SELECT COALESCE(sum(GREATEST(COALESCE(public.learning_int(s ->> 'count'), 0), 0)), 0) INTO v_sec_total FROM jsonb_array_elements(p_sections) s;
        IF v_sec_total <> v_n THEN RAISE EXCEPTION 'Sections cover % questions but the test has %', v_sec_total, v_n; END IF;
    ELSE
        p_sections := NULL;
    END IF;
    IF p_duration IS NULL OR p_duration NOT BETWEEN 1 AND 180 THEN RAISE EXCEPTION 'Duration must be 1-180 minutes'; END IF;
    IF p_negative IS NULL OR p_negative < 0 OR p_negative > 100 THEN RAISE EXCEPTION 'Negative marking must be 0-100'; END IF;
    IF p_opens_at IS NOT NULL AND p_closes_at IS NOT NULL AND p_closes_at <= p_opens_at THEN
        RAISE EXCEPTION 'The window must close after it opens';
    END IF;
    SELECT COALESCE(sum(GREATEST(COALESCE(public.learning_num(x ->> 'points'), 1), 1)), 0)::int INTO v_max FROM jsonb_array_elements(p_questions) x;

    IF p_id IS NULL THEN
        INSERT INTO public.quizzes (batch_id, title, description, questions, duration_minutes, created_by, student_ids,
                                    is_mock, is_published, sections, negative_marking, shuffle, opens_at, closes_at)
        VALUES (p_batch_id, trim(p_title), NULLIF(trim(COALESCE(p_description, '')), ''), p_questions, p_duration, v_uid, p_student_ids,
                true, false, p_sections, p_negative, COALESCE(p_shuffle, false), p_opens_at, p_closes_at)
        RETURNING * INTO q;
        -- quizzes_before_insert created the exam row: label it as a mock and date it on the window.
        UPDATE public.exams
           SET description = 'Mock test (auto-graded)',
               exam_date = COALESCE((p_opens_at AT TIME ZONE 'Asia/Kolkata')::date, exam_date)
         WHERE id = q.exam_id;
        RETURN q.id;
    END IF;

    SELECT * INTO q FROM public.quizzes WHERE id = p_id AND is_mock FOR UPDATE;
    IF NOT FOUND OR NOT (v_role = 'admin' OR q.created_by = v_uid OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;
    IF q.batch_id <> p_batch_id THEN RAISE EXCEPTION 'A mock test cannot move to another batch'; END IF;
    IF EXISTS (SELECT 1 FROM public.mock_attempts WHERE quiz_id = q.id) THEN
        UPDATE public.quizzes
           SET title = trim(p_title), description = NULLIF(trim(COALESCE(p_description, '')), ''),
               opens_at = p_opens_at, closes_at = p_closes_at
         WHERE id = q.id;
        -- Extending the window must not leave attempts that started under the old one with a shorter deadline.
        UPDATE public.mock_attempts a
           SET deadline_at = LEAST(a.started_at + make_interval(mins => q.duration_minutes), COALESCE(p_closes_at, 'infinity'::timestamptz))
         WHERE a.quiz_id = q.id AND a.submitted_at IS NULL;
        UPDATE public.exams SET name = trim(p_title) WHERE id = q.exam_id;
    ELSE
        UPDATE public.quizzes
           SET title = trim(p_title), description = NULLIF(trim(COALESCE(p_description, '')), ''),
               questions = p_questions, max_score = v_max, duration_minutes = p_duration, student_ids = p_student_ids,
               sections = p_sections, negative_marking = p_negative, shuffle = COALESCE(p_shuffle, false),
               opens_at = p_opens_at, closes_at = p_closes_at
         WHERE id = q.id;
        UPDATE public.exams SET name = trim(p_title), total_marks = v_max,
               exam_date = COALESCE((p_opens_at AT TIME ZONE 'Asia/Kolkata')::date, exam_date)
         WHERE id = q.exam_id;
    END IF;
    RETURN q.id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

CREATE OR REPLACE FUNCTION public.mock_delete_test(p_id UUID)
RETURNS VOID AS $$
DECLARE
    q public.quizzes;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_id AND is_mock;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid()) THEN
        RAISE EXCEPTION 'Only the tutor who created this mock test (or an admin) can delete it';
    END IF;
    DELETE FROM public.quizzes WHERE id = q.id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Tutor / admin list with live attempt counts.
CREATE OR REPLACE FUNCTION public.mock_tutor_list()
RETURNS TABLE (
    id UUID, batch_id UUID, batch_name TEXT, title TEXT, description TEXT, duration_minutes INTEGER,
    question_count INTEGER, max_score NUMERIC, negative_marking NUMERIC, shuffle BOOLEAN, sections JSONB,
    opens_at TIMESTAMPTZ, closes_at TIMESTAMPTZ, created_at TIMESTAMPTZ, created_by UUID, student_ids UUID[],
    assigned INTEGER, started INTEGER, submitted INTEGER, avg_score NUMERIC, top_score NUMERIC
) AS $$
DECLARE
    v_role TEXT := public.get_auth_role();
BEGIN
    IF v_role NOT IN ('admin', 'tutor') THEN RAISE EXCEPTION 'Not allowed'; END IF;
    RETURN QUERY
    SELECT q.id, q.batch_id, b.name, q.title, q.description, q.duration_minutes, jsonb_array_length(q.questions),
           q.max_score::numeric, q.negative_marking, q.shuffle, q.sections, q.opens_at, q.closes_at, q.created_at,
           q.created_by, q.student_ids,
           COALESCE(cardinality(q.student_ids),
                    (SELECT count(*)::int FROM public.enrollments e WHERE e.batch_id = q.batch_id AND e.is_active)),
           st.started, st.submitted, st.avg_score, st.top_score
      FROM public.quizzes q
      JOIN public.batches b ON b.id = q.batch_id
      LEFT JOIN LATERAL (
          SELECT count(*)::int AS started, count(*) FILTER (WHERE a.submitted_at IS NOT NULL)::int AS submitted,
                 avg(a.score) FILTER (WHERE a.submitted_at IS NOT NULL) AS avg_score,
                 max(a.score) FILTER (WHERE a.submitted_at IS NOT NULL) AS top_score
            FROM public.mock_attempts a WHERE a.quiz_id = q.id
      ) st ON true
     WHERE q.is_mock AND (v_role = 'admin' OR public.is_tutor_of_batch(q.batch_id) OR q.created_by = auth.uid())
     ORDER BY COALESCE(q.opens_at, q.created_at) DESC
     LIMIT 100;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Full mock (with key) for the tutor editor.
CREATE OR REPLACE FUNCTION public.mock_tutor_get(p_id UUID)
RETURNS JSONB AS $$
DECLARE
    q public.quizzes;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_id AND is_mock;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid() OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;
    RETURN jsonb_build_object(
        'id', q.id, 'batch_id', q.batch_id, 'title', q.title, 'description', q.description, 'questions', q.questions,
        'sections', q.sections, 'duration_minutes', q.duration_minutes, 'negative_marking', q.negative_marking,
        'shuffle', q.shuffle, 'opens_at', q.opens_at, 'closes_at', q.closes_at, 'student_ids', to_jsonb(q.student_ids),
        'locked', EXISTS (SELECT 1 FROM public.mock_attempts WHERE quiz_id = q.id));
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- One row per assigned student (plus anyone who attempted). Finalises expired attempts first.
CREATE OR REPLACE FUNCTION public.mock_tutor_results(p_quiz_id UUID)
RETURNS TABLE (
    student_id UUID, student_name TEXT, started_at TIMESTAMPTZ, deadline_at TIMESTAMPTZ, submitted_at TIMESTAMPTZ,
    auto_submitted BOOLEAN, score NUMERIC, max_score NUMERIC, correct INTEGER, wrong INTEGER, unattempted INTEGER
) AS $$
DECLARE
    q public.quizzes;
    r RECORD;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_mock;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid() OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;
    FOR r IN SELECT a.id, a.answers FROM public.mock_attempts a
              WHERE a.quiz_id = q.id AND a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds'
    LOOP
        PERFORM public.mock_finalize(r.id, r.answers, true);
    END LOOP;
    RETURN QUERY
    SELECT p.id, COALESCE(NULLIF(trim(p.full_name), ''), p.email), a.started_at, a.deadline_at, a.submitted_at,
           COALESCE(a.auto_submitted, false), a.score, a.max_score, a.correct, a.wrong, a.unattempted
      FROM (
          SELECT e.student_id FROM public.enrollments e
           WHERE e.batch_id = q.batch_id AND e.is_active AND (q.student_ids IS NULL OR e.student_id = ANY (q.student_ids))
          UNION
          SELECT a2.student_id FROM public.mock_attempts a2 WHERE a2.quiz_id = q.id
      ) s
      JOIN public.profiles p ON p.id = s.student_id
      LEFT JOIN public.mock_attempts a ON a.quiz_id = q.id AND a.student_id = s.student_id
     ORDER BY a.score DESC NULLS LAST, 2;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Student list: assigned mocks with window + attempt state.
CREATE OR REPLACE FUNCTION public.mock_student_list()
RETURNS TABLE (
    id UUID, batch_id UUID, batch_name TEXT, title TEXT, description TEXT, duration_minutes INTEGER,
    question_count INTEGER, max_score NUMERIC, negative_marking NUMERIC, sections JSONB,
    opens_at TIMESTAMPTZ, closes_at TIMESTAMPTZ, created_at TIMESTAMPTZ,
    started_at TIMESTAMPTZ, deadline_at TIMESTAMPTZ, submitted_at TIMESTAMPTZ, score NUMERIC, server_now TIMESTAMPTZ
) AS $$
    SELECT q.id, q.batch_id, b.name, q.title, q.description, q.duration_minutes, jsonb_array_length(q.questions),
           q.max_score::numeric, q.negative_marking, q.sections, q.opens_at, q.closes_at, q.created_at,
           a.started_at, a.deadline_at, a.submitted_at, a.score, now()
      FROM public.quizzes q
      JOIN public.enrollments e ON e.batch_id = q.batch_id AND e.student_id = (select auth.uid()) AND e.is_active
      JOIN public.batches b ON b.id = q.batch_id
      LEFT JOIN public.mock_attempts a ON a.quiz_id = q.id AND a.student_id = (select auth.uid())
     WHERE q.is_mock AND (q.student_ids IS NULL OR (select auth.uid()) = ANY (q.student_ids))
     ORDER BY COALESCE(q.opens_at, q.created_at) DESC
     LIMIT 100
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public;

-- Start or resume. Time is server-authoritative: deadline = min(start + duration, window close), fixed at start.
-- The answer key and explanations are never sent while attempting.
CREATE OR REPLACE FUNCTION public.mock_open(p_quiz_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    q public.quizzes;
    a public.mock_attempts;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_mock;
    IF NOT FOUND
       OR NOT EXISTS (SELECT 1 FROM public.enrollments WHERE batch_id = q.batch_id AND student_id = v_uid AND is_active)
       OR NOT (q.student_ids IS NULL OR v_uid = ANY (q.student_ids)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;

    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = q.id AND student_id = v_uid;
    IF NOT FOUND THEN
        IF q.opens_at IS NOT NULL AND now() < q.opens_at THEN
            RAISE EXCEPTION 'This mock test opens on %', to_char(q.opens_at AT TIME ZONE 'Asia/Kolkata', 'DD Mon, HH12:MI AM');
        END IF;
        IF q.closes_at IS NOT NULL AND now() >= q.closes_at THEN
            RAISE EXCEPTION 'The window for this mock test has closed';
        END IF;
        INSERT INTO public.mock_attempts (quiz_id, student_id, deadline_at, question_order)
        VALUES (q.id, v_uid,
                LEAST(now() + make_interval(mins => q.duration_minutes), COALESCE(q.closes_at, 'infinity'::timestamptz)),
                public.mock_build_order(jsonb_array_length(q.questions), q.sections, q.shuffle))
        ON CONFLICT (quiz_id, student_id) DO NOTHING;
        SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = q.id AND student_id = v_uid;
    END IF;

    IF a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds' THEN
        PERFORM public.mock_finalize(a.id, a.answers, true);
        SELECT * INTO a FROM public.mock_attempts WHERE id = a.id;
    END IF;

    RETURN jsonb_build_object(
        'id', q.id, 'title', q.title, 'description', q.description, 'duration_minutes', q.duration_minutes,
        'negative_marking', q.negative_marking, 'sections', q.sections, 'max_score', q.max_score,
        'started_at', a.started_at, 'deadline_at', a.deadline_at, 'submitted_at', a.submitted_at,
        'server_now', now(), 'answers', a.answers, 'order', to_jsonb(a.question_order),
        'questions', CASE WHEN a.submitted_at IS NULL
            THEN (SELECT jsonb_agg(CASE WHEN jsonb_typeof(x) = 'object' THEN x - 'correctIndex' - 'explanation' ELSE x END ORDER BY i)
                    FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i))
            ELSE '[]'::jsonb END
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Autosave (every answer change). After the deadline (+20 s network grace) the stored answers are graded instead.
CREATE OR REPLACE FUNCTION public.mock_save(p_quiz_id UUID, p_answers JSONB)
RETURNS JSONB AS $$
DECLARE
    a public.mock_attempts;
BEGIN
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'object' THEN RAISE EXCEPTION 'Invalid answers'; END IF;
    IF length(p_answers::text) > 200000 THEN RAISE EXCEPTION 'Answers too large'; END IF;
    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = p_quiz_id AND student_id = auth.uid();
    IF NOT FOUND THEN RAISE EXCEPTION 'Start the mock test first'; END IF;
    IF a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds' THEN
        PERFORM public.mock_finalize(a.id, a.answers, true);
        RETURN jsonb_build_object('submitted', true, 'server_now', now());
    END IF;
    IF a.submitted_at IS NOT NULL THEN RETURN jsonb_build_object('submitted', true, 'server_now', now()); END IF;
    UPDATE public.mock_attempts SET answers = p_answers WHERE id = a.id AND submitted_at IS NULL;
    RETURN jsonb_build_object('submitted', false, 'server_now', now(), 'deadline_at', a.deadline_at);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Result payload. Key / explanations / per-question verdicts only once the window has closed (or for staff),
-- so early finishers cannot leak answers to classmates still writing. Scores of all submitted attempts are returned
-- anonymised so the app can compute rank / percentile / topper / average.
CREATE OR REPLACE FUNCTION public.mock_result(p_quiz_id UUID, p_student_id UUID DEFAULT NULL)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_sid UUID := COALESCE(p_student_id, auth.uid());
    q public.quizzes;
    a public.mock_attempts;
    v_staff BOOLEAN;
    v_key BOOLEAN;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_mock;
    IF NOT FOUND THEN RAISE EXCEPTION 'Mock test not found'; END IF;
    v_staff := public.get_auth_role() = 'admin' OR q.created_by = v_uid OR public.is_tutor_of_batch(q.batch_id);
    IF NOT (v_sid = v_uid OR v_staff OR public.is_parent_of(v_sid)) THEN RAISE EXCEPTION 'Not allowed'; END IF;

    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = q.id AND student_id = v_sid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Not attempted yet'; END IF;
    IF a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds' THEN
        PERFORM public.mock_finalize(a.id, a.answers, true);
        SELECT * INTO a FROM public.mock_attempts WHERE id = a.id;
    END IF;
    IF a.submitted_at IS NULL THEN RAISE EXCEPTION 'The result is ready once the test is submitted'; END IF;
    v_key := v_staff OR q.closes_at IS NULL OR now() >= q.closes_at;

    RETURN jsonb_build_object(
        'quiz_id', q.id, 'title', q.title, 'student_id', v_sid,
        'student_name', (SELECT COALESCE(NULLIF(trim(full_name), ''), email) FROM public.profiles WHERE id = v_sid),
        'duration_minutes', q.duration_minutes, 'negative_marking', q.negative_marking, 'sections', q.sections,
        'started_at', a.started_at, 'submitted_at', a.submitted_at, 'auto_submitted', a.auto_submitted,
        'score', a.score, 'max_score', a.max_score, 'correct', a.correct, 'wrong', a.wrong, 'unattempted', a.unattempted,
        'answers', a.answers, 'order', to_jsonb(a.question_order), 'closes_at', q.closes_at, 'key_visible', v_key,
        'questions', CASE WHEN v_key THEN q.questions
            ELSE (SELECT jsonb_agg(CASE WHEN jsonb_typeof(x) = 'object' THEN x - 'correctIndex' - 'explanation' ELSE x END ORDER BY i)
                    FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i)) END,
        'scores', (SELECT COALESCE(jsonb_agg(s.score ORDER BY s.score DESC), '[]'::jsonb)
                     FROM (SELECT m.score FROM public.mock_attempts m
                            WHERE m.quiz_id = q.id AND m.submitted_at IS NOT NULL ORDER BY m.score DESC LIMIT 5000) s)
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Submit (manual or the client's auto-submit at 0:00). Past the grace window the autosaved answers are graded.
CREATE OR REPLACE FUNCTION public.mock_submit(p_quiz_id UUID, p_answers JSONB, p_auto BOOLEAN DEFAULT false)
RETURNS JSONB AS $$
DECLARE
    a public.mock_attempts;
BEGIN
    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = p_quiz_id AND student_id = auth.uid();
    IF NOT FOUND THEN RAISE EXCEPTION 'Start the mock test first'; END IF;
    IF a.submitted_at IS NULL THEN
        IF now() > a.deadline_at + interval '20 seconds' THEN
            PERFORM public.mock_finalize(a.id, a.answers, true);
        ELSE
            IF p_answers IS NOT NULL AND (jsonb_typeof(p_answers) <> 'object' OR length(p_answers::text) > 200000) THEN
                RAISE EXCEPTION 'Invalid answers';
            END IF;
            PERFORM public.mock_finalize(a.id, COALESCE(p_answers, a.answers), COALESCE(p_auto, false) OR now() >= a.deadline_at);
        END IF;
    END IF;
    RETURN public.mock_result(p_quiz_id, NULL);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ==========================================================================================
-- 4. MASTERY (T4) — per student per chapter, earned vs possible
-- ==========================================================================================
-- Sources: marked exams tagged with a chapter (score / total_marks), online quiz questions (per-question correctness,
-- question tag else the quiz's exam tag) and mock test questions. Exams that belong to a quiz / mock are counted per
-- question only, never twice. Internal (not granted).
CREATE OR REPLACE FUNCTION public.learning_mastery_rows(p_batch_ids UUID[], p_student_ids UUID[])
RETURNS TABLE (student_id UUID, chapter_id UUID, earned NUMERIC, possible NUMERIC)
AS $$
    WITH ch AS (SELECT c.id FROM public.syllabus_chapters c WHERE c.batch_id = ANY (p_batch_ids)),
    qs AS (
        SELECT q.id AS quiz_id, q.is_mock, t.i, t.x ->> 'correctIndex' AS ci,
               GREATEST(COALESCE(public.learning_num(t.x ->> 'points'), 1), 1) AS pts,
               COALESCE(public.learning_uuid(t.x ->> 'chapter_id'), qe.chapter_id) AS chapter_id
          FROM public.quizzes q
          LEFT JOIN public.exams qe ON qe.id = q.exam_id
          CROSS JOIN LATERAL jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i)
         WHERE q.batch_id = ANY (p_batch_ids) AND jsonb_typeof(t.x) = 'object'
    ),
    parts AS (
        SELECT m.student_id, e.chapter_id, m.score::numeric AS earned, e.total_marks::numeric AS possible
          FROM public.exams e
          JOIN public.marks m ON m.exam_id = e.id
         WHERE e.chapter_id IN (SELECT id FROM ch) AND COALESCE(e.total_marks, 0) > 0
           AND m.student_id = ANY (p_student_ids)
           AND NOT EXISTS (SELECT 1 FROM public.quizzes qz WHERE qz.exam_id = e.id)
        UNION ALL
        SELECT s.student_id, qs.chapter_id,
               CASE WHEN (s.answers ->> (qs.i - 1)::int) = qs.ci THEN qs.pts ELSE 0 END, qs.pts
          FROM qs
          JOIN public.quiz_submissions s ON s.quiz_id = qs.quiz_id AND s.submitted_at IS NOT NULL
         WHERE NOT qs.is_mock AND qs.chapter_id IN (SELECT id FROM ch) AND s.student_id = ANY (p_student_ids)
           AND jsonb_typeof(s.answers) = 'array'
        UNION ALL
        SELECT a.student_id, qs.chapter_id,
               CASE WHEN (a.answers -> (qs.i - 1)::text ->> 'choice') = qs.ci THEN qs.pts ELSE 0 END, qs.pts
          FROM qs
          JOIN public.mock_attempts a ON a.quiz_id = qs.quiz_id AND a.submitted_at IS NOT NULL
         WHERE qs.is_mock AND qs.chapter_id IN (SELECT id FROM ch) AND a.student_id = ANY (p_student_ids)
    )
    SELECT parts.student_id, parts.chapter_id, sum(parts.earned), sum(parts.possible)
      FROM parts
     GROUP BY parts.student_id, parts.chapter_id
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public;
REVOKE ALL ON FUNCTION public.learning_mastery_rows(UUID[], UUID[]) FROM PUBLIC, anon, authenticated;

-- Heatmap payload for one batch (tutor of the batch / admin).
CREATE OR REPLACE FUNCTION public.learning_batch_mastery(p_batch_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_students UUID[];
BEGIN
    IF NOT (public.get_auth_role() = 'admin' OR public.is_tutor_of_batch(p_batch_id)) THEN RAISE EXCEPTION 'Not allowed'; END IF;
    SELECT COALESCE(array_agg(e.student_id), '{}') INTO v_students
      FROM public.enrollments e WHERE e.batch_id = p_batch_id AND e.is_active;
    RETURN jsonb_build_object(
        'chapters', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'subject', c.subject,
                                     'chapter_no', c.chapter_no, 'covered_at', c.covered_at) ORDER BY c.sort, c.created_at), '[]'::jsonb)
                       FROM public.syllabus_chapters c WHERE c.batch_id = p_batch_id),
        'students', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id, 'name', COALESCE(NULLIF(trim(p.full_name), ''), p.email))
                                     ORDER BY COALESCE(NULLIF(trim(p.full_name), ''), p.email)), '[]'::jsonb)
                       FROM public.profiles p WHERE p.id = ANY (v_students)),
        'cells', (SELECT COALESCE(jsonb_agg(jsonb_build_object('s', r.student_id, 'c', r.chapter_id, 'e', r.earned, 'p', r.possible)), '[]'::jsonb)
                    FROM public.learning_mastery_rows(ARRAY[p_batch_id], v_students) r WHERE r.possible > 0)
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

-- Practice pool: tagged questions for the chosen chapters from quizzes / mocks the caller can see. A chapter with the
-- same title (and subject) in another batch counts too, so a syllabus copied between batches shares one bank.
-- Returned questions are re-tagged with the chosen chapter id.
CREATE OR REPLACE FUNCTION public.learning_practice_pool(p_chapter_ids UUID[], p_limit INTEGER DEFAULT 60)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT := public.get_auth_role();
BEGIN
    IF v_role NOT IN ('admin', 'tutor') THEN RAISE EXCEPTION 'Not allowed'; END IF;
    RETURN (
        WITH sel AS (
            SELECT c.id, lower(trim(c.title)) AS t, lower(trim(COALESCE(c.subject, ''))) AS s
              FROM public.syllabus_chapters c
             WHERE c.id = ANY (p_chapter_ids) AND (v_role = 'admin' OR public.is_tutor_of_batch(c.batch_id))
        ),
        alias AS (
            SELECT c.id AS alias_id, sel.id AS target_id
              FROM public.syllabus_chapters c
              JOIN sel ON lower(trim(c.title)) = sel.t AND lower(trim(COALESCE(c.subject, ''))) = sel.s
        ),
        visible AS (
            SELECT q.id, q.questions, q.exam_id, q.created_at
              FROM public.quizzes q
             WHERE v_role = 'admin' OR q.created_by = v_uid OR public.is_tutor_of_batch(q.batch_id)
             ORDER BY q.created_at DESC
             LIMIT 400
        ),
        cand AS (
            SELECT DISTINCT ON (lower(regexp_replace(t.x ->> 'prompt', '\s+', ' ', 'g')))
                   jsonb_set(t.x, '{chapter_id}', to_jsonb(al.target_id::text)) AS q, v.created_at
              FROM visible v
              LEFT JOIN public.exams e ON e.id = v.exam_id
              CROSS JOIN LATERAL jsonb_array_elements(v.questions) t(x)
              JOIN alias al ON al.alias_id = COALESCE(public.learning_uuid(t.x ->> 'chapter_id'), e.chapter_id)
             WHERE jsonb_typeof(t.x) = 'object' AND length(trim(COALESCE(t.x ->> 'prompt', ''))) > 0
             ORDER BY lower(regexp_replace(t.x ->> 'prompt', '\s+', ' ', 'g')), v.created_at DESC
        )
        SELECT COALESCE(jsonb_agg(c.q), '[]'::jsonb)
          FROM (SELECT cand.q FROM cand ORDER BY cand.created_at DESC LIMIT GREATEST(LEAST(COALESCE(p_limit, 60), 200), 1)) c
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

-- ==========================================================================================
-- 5. PROGRESS INSIGHTS (S5) — one bounded payload for a student
-- ==========================================================================================
-- Allowed: the student, a linked parent, a tutor of one of the student's batches, an admin.
CREATE OR REPLACE FUNCTION public.learning_student_insights(p_student_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_batches UUID[];
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
    IF p_student_id IS NULL OR NOT (
        p_student_id = v_uid
        OR public.get_auth_role() = 'admin'
        OR public.is_parent_of(p_student_id)
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt JOIN public.enrollments e ON e.batch_id = bt.batch_id AND e.is_active
                    WHERE bt.tutor_id = v_uid AND e.student_id = p_student_id)
    ) THEN
        RAISE EXCEPTION 'Not allowed';
    END IF;
    SELECT COALESCE(array_agg(e.batch_id), '{}') INTO v_batches
      FROM public.enrollments e WHERE e.student_id = p_student_id AND e.is_active;

    RETURN jsonb_build_object(
        'student_id', p_student_id,
        'today', v_today,
        'batches', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'subject', b.subject) ORDER BY b.name), '[]'::jsonb)
                      FROM public.batches b WHERE b.id = ANY (v_batches)),
        -- Last 24 marked exams with class context (rank = 1 + students who scored higher).
        'exams', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.exam_date, x.created_at), '[]'::jsonb) FROM (
            SELECT e.id, e.name, e.exam_date, e.created_at, e.total_marks, e.batch_id, e.chapter_id, m.score,
                   st.class_size, st.rank, st.class_avg, st.top_score
              FROM public.marks m
              JOIN public.exams e ON e.id = m.exam_id
              CROSS JOIN LATERAL (
                  SELECT count(*)::int AS class_size,
                         (1 + count(*) FILTER (WHERE m2.score > m.score))::int AS rank,
                         round(avg(m2.score), 2) AS class_avg,
                         max(m2.score) AS top_score
                    FROM public.marks m2 WHERE m2.exam_id = e.id
              ) st
             WHERE m.student_id = p_student_id AND COALESCE(e.total_marks, 0) > 0
             ORDER BY e.exam_date DESC, e.created_at DESC
             LIMIT 24) x),
        -- Attendance per month, last 6 months (late counts as attended).
        'attendance', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.month), '[]'::jsonb) FROM (
            SELECT to_char(date_trunc('month', a.date), 'YYYY-MM') AS month,
                   count(*) FILTER (WHERE a.status::text IN ('present', 'late'))::int AS attended,
                   count(*)::int AS total
              FROM public.attendance a
             WHERE a.student_id = p_student_id AND a.date >= (date_trunc('month', v_today) - interval '5 months')::date
             GROUP BY 1) x),
        -- Homework due in the last 90 days.
        'homework', (SELECT jsonb_build_object(
                         'due', count(*)::int,
                         'on_time', count(*) FILTER (WHERE hs.submitted_at IS NOT NULL AND hs.submitted_at <= h.due_date)::int,
                         'late', count(*) FILTER (WHERE hs.submitted_at > h.due_date)::int)
                       FROM public.homework h
                       LEFT JOIN public.homework_submissions hs ON hs.homework_id = h.id AND hs.student_id = p_student_id
                      WHERE h.batch_id = ANY (v_batches) AND (h.student_id IS NULL OR h.student_id = p_student_id)
                        AND h.due_date IS NOT NULL AND h.due_date < now() AND h.due_date >= now() - interval '90 days'),
        'chapters', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', c.id, 'batch_id', c.batch_id, 'title', c.title, 'subject', c.subject,
                                     'chapter_no', c.chapter_no, 'planned_start', c.planned_start, 'planned_end', c.planned_end,
                                     'covered_at', c.covered_at, 'sort', c.sort) ORDER BY c.batch_id, c.sort, c.created_at), '[]'::jsonb)
                       FROM (SELECT * FROM public.syllabus_chapters WHERE batch_id = ANY (v_batches) ORDER BY sort LIMIT 400) c),
        'mastery', (SELECT COALESCE(jsonb_agg(jsonb_build_object('c', r.chapter_id, 'e', r.earned, 'p', r.possible)), '[]'::jsonb)
                      FROM public.learning_mastery_rows(v_batches, ARRAY[p_student_id]) r WHERE r.possible > 0)
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

-- ==========================================================================================
-- 6. Grants
-- ==========================================================================================
GRANT SELECT, INSERT, UPDATE, DELETE ON public.syllabus_chapters TO authenticated;
GRANT SELECT ON public.mock_attempts TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.mock_attempts FROM anon, authenticated;

REVOKE ALL ON FUNCTION public.mock_build_order(INTEGER, JSONB, BOOLEAN) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.mock_save_test(UUID, UUID, TEXT, TEXT, JSONB, JSONB, INTEGER, NUMERIC, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, UUID[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_delete_test(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_tutor_list() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_tutor_get(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_tutor_results(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_student_list() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_open(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_save(UUID, JSONB) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_submit(UUID, JSONB, BOOLEAN) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_result(UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.learning_batch_mastery(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.learning_practice_pool(UUID[], INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.learning_student_insights(UUID) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.mock_save_test(UUID, UUID, TEXT, TEXT, JSONB, JSONB, INTEGER, NUMERIC, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, UUID[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_delete_test(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_tutor_list() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_tutor_get(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_tutor_results(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_student_list() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_open(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_save(UUID, JSONB) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_submit(UUID, JSONB, BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_result(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.learning_batch_mastery(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.learning_practice_pool(UUID[], INTEGER) TO authenticated;
GRANT EXECUTE ON FUNCTION public.learning_student_insights(UUID) TO authenticated;

NOTIFY pgrst, 'reload schema';
