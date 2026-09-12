-- Migration: 20260912_quizzes_doubts.sql
-- Description: Interactive Quizzes and Doubt Resolution Desk (tables, triggers, indexes, RLS, RPCs)

-- ============================================================================
-- 1. QUIZZES TABLE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.quizzes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id uuid NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
  exam_id uuid REFERENCES public.exams(id) ON DELETE SET NULL,
  title text NOT NULL,
  description text,
  questions jsonb NOT NULL DEFAULT '[]'::jsonb,
  duration_minutes integer NOT NULL DEFAULT 15 CHECK (duration_minutes > 0),
  max_score numeric(6,2) NOT NULL DEFAULT 0,
  is_published boolean NOT NULL DEFAULT true,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Trigger to auto-calculate max_score from questions JSON if not explicitly provided or if updated
CREATE OR REPLACE FUNCTION public.calculate_quiz_max_score()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = 'public'
AS $$
BEGIN
  IF new.questions IS NOT NULL AND jsonb_typeof(new.questions) = 'array' THEN
    SELECT coalesce(sum(coalesce((q->>'points')::numeric, 1)), 0)
    INTO new.max_score
    FROM jsonb_array_elements(new.questions) AS q;
  END IF;
  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS trg_calculate_quiz_max_score ON public.quizzes;
CREATE TRIGGER trg_calculate_quiz_max_score
  BEFORE INSERT OR UPDATE OF questions ON public.quizzes
  FOR EACH ROW EXECUTE FUNCTION public.calculate_quiz_max_score();

-- Foreign key & sorting indexes
CREATE INDEX IF NOT EXISTS idx_quizzes_batch_id ON public.quizzes(batch_id);
CREATE INDEX IF NOT EXISTS idx_quizzes_created_by ON public.quizzes(created_by);
CREATE INDEX IF NOT EXISTS idx_quizzes_created_at ON public.quizzes(created_at DESC);

-- ============================================================================
-- 2. QUIZ SUBMISSIONS TABLE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.quiz_submissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  quiz_id uuid NOT NULL REFERENCES public.quizzes(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  answers jsonb NOT NULL DEFAULT '[]'::jsonb,
  score numeric(6,2),
  max_score numeric(6,2),
  started_at timestamptz NOT NULL DEFAULT now(),
  submitted_at timestamptz,
  CONSTRAINT uq_quiz_submissions_quiz_student UNIQUE (quiz_id, student_id)
);

-- Foreign key indexes
CREATE INDEX IF NOT EXISTS idx_quiz_submissions_quiz_id ON public.quiz_submissions(quiz_id);
CREATE INDEX IF NOT EXISTS idx_quiz_submissions_student_id ON public.quiz_submissions(student_id);

-- ============================================================================
-- 3. DOUBTS TABLE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.doubts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  batch_id uuid NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
  subject text,
  chapter text,
  question text NOT NULL,
  attachment_url text,
  attachment_name text,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
  first_response_at timestamptz,
  resolved_at timestamptz,
  resolved_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Foreign key & status indexes
CREATE INDEX IF NOT EXISTS idx_doubts_student_id ON public.doubts(student_id);
CREATE INDEX IF NOT EXISTS idx_doubts_batch_id ON public.doubts(batch_id);
CREATE INDEX IF NOT EXISTS idx_doubts_status ON public.doubts(status);
CREATE INDEX IF NOT EXISTS idx_doubts_created_at ON public.doubts(created_at DESC);

-- ============================================================================
-- 4. DOUBT REPLIES TABLE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.doubt_replies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  doubt_id uuid NOT NULL REFERENCES public.doubts(id) ON DELETE CASCADE,
  sender_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  text text,
  attachment_url text,
  attachment_name text,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Trigger to record first_response_at on doubts when staff replies
CREATE OR REPLACE FUNCTION public.on_doubt_reply_inserted()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = 'public'
AS $$
DECLARE
  doubt_student uuid;
BEGIN
  SELECT student_id INTO doubt_student FROM public.doubts WHERE id = new.doubt_id;
  IF doubt_student IS NOT NULL AND new.sender_id <> doubt_student THEN
    UPDATE public.doubts
    SET first_response_at = coalesce(first_response_at, new.created_at)
    WHERE id = new.doubt_id AND first_response_at IS NULL;
  END IF;
  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS trg_on_doubt_reply_inserted ON public.doubt_replies;
CREATE TRIGGER trg_on_doubt_reply_inserted
  AFTER INSERT ON public.doubt_replies
  FOR EACH ROW EXECUTE FUNCTION public.on_doubt_reply_inserted();

-- Foreign key & order indexes
CREATE INDEX IF NOT EXISTS idx_doubt_replies_doubt_id ON public.doubt_replies(doubt_id);
CREATE INDEX IF NOT EXISTS idx_doubt_replies_sender_id ON public.doubt_replies(sender_id);
CREATE INDEX IF NOT EXISTS idx_doubt_replies_created_at ON public.doubt_replies(created_at ASC);

-- ============================================================================
-- 5. ROW LEVEL SECURITY (RLS) & GRANTS
-- ============================================================================
ALTER TABLE public.quizzes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.doubts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.doubt_replies ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.quizzes TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.quiz_submissions TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.doubts TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.doubt_replies TO authenticated;

REVOKE ALL ON public.quizzes FROM anon;
REVOKE ALL ON public.quiz_submissions FROM anon;
REVOKE ALL ON public.doubts FROM anon;
REVOKE ALL ON public.doubt_replies FROM anon;

-- Policies for QUIZZES
DROP POLICY IF EXISTS "Authenticated users view quizzes" ON public.quizzes;
CREATE POLICY "Authenticated users view quizzes"
ON public.quizzes FOR SELECT
TO authenticated
USING (
  public.get_auth_role() = 'admin'::user_role
  OR EXISTS (
    SELECT 1 FROM public.batch_tutors bt
    WHERE bt.batch_id = quizzes.batch_id AND bt.tutor_id = (SELECT auth.uid())
  )
  OR (
    is_published = true AND EXISTS (
      SELECT 1 FROM public.enrollments e
      WHERE e.batch_id = quizzes.batch_id AND e.student_id = (SELECT auth.uid()) AND e.is_active = true
    )
  )
);

DROP POLICY IF EXISTS "Tutors and admins manage quizzes" ON public.quizzes;
CREATE POLICY "Tutors and admins manage quizzes"
ON public.quizzes FOR ALL
TO authenticated
USING (
  public.get_auth_role() = 'admin'::user_role
  OR (
    public.get_auth_role() = 'tutor'::user_role
    AND EXISTS (
      SELECT 1 FROM public.batch_tutors bt
      WHERE bt.batch_id = quizzes.batch_id AND bt.tutor_id = (SELECT auth.uid())
    )
  )
)
WITH CHECK (
  public.get_auth_role() = 'admin'::user_role
  OR (
    public.get_auth_role() = 'tutor'::user_role
    AND EXISTS (
      SELECT 1 FROM public.batch_tutors bt
      WHERE bt.batch_id = quizzes.batch_id AND bt.tutor_id = (SELECT auth.uid())
    )
  )
);

-- Policies for QUIZ SUBMISSIONS
DROP POLICY IF EXISTS "Students and staff view submissions" ON public.quiz_submissions;
CREATE POLICY "Students and staff view submissions"
ON public.quiz_submissions FOR SELECT
TO authenticated
USING (
  student_id = (SELECT auth.uid())
  OR public.get_auth_role() = 'admin'::user_role
  OR EXISTS (
    SELECT 1 FROM public.quizzes q
    JOIN public.batch_tutors bt ON bt.batch_id = q.batch_id
    WHERE q.id = quiz_submissions.quiz_id AND bt.tutor_id = (SELECT auth.uid())
  )
);

DROP POLICY IF EXISTS "Students can insert own submission" ON public.quiz_submissions;
CREATE POLICY "Students can insert own submission"
ON public.quiz_submissions FOR INSERT
TO authenticated
WITH CHECK (
  student_id = (SELECT auth.uid())
);

DROP POLICY IF EXISTS "Students can update own submission" ON public.quiz_submissions;
CREATE POLICY "Students can update own submission"
ON public.quiz_submissions FOR UPDATE
TO authenticated
USING (
  student_id = (SELECT auth.uid())
)
WITH CHECK (
  student_id = (SELECT auth.uid())
);

-- Policies for DOUBTS
DROP POLICY IF EXISTS "Users view relevant doubts" ON public.doubts;
CREATE POLICY "Users view relevant doubts"
ON public.doubts FOR SELECT
TO authenticated
USING (
  student_id = (SELECT auth.uid())
  OR public.get_auth_role() = 'admin'::user_role
  OR EXISTS (
    SELECT 1 FROM public.batch_tutors bt
    WHERE bt.batch_id = doubts.batch_id AND bt.tutor_id = (SELECT auth.uid())
  )
);

DROP POLICY IF EXISTS "Students insert doubts" ON public.doubts;
CREATE POLICY "Students insert doubts"
ON public.doubts FOR INSERT
TO authenticated
WITH CHECK (
  student_id = (SELECT auth.uid())
  AND EXISTS (
    SELECT 1 FROM public.enrollments e
    WHERE e.batch_id = doubts.batch_id AND e.student_id = (SELECT auth.uid()) AND e.is_active = true
  )
);

DROP POLICY IF EXISTS "Students and staff update doubts" ON public.doubts;
CREATE POLICY "Students and staff update doubts"
ON public.doubts FOR UPDATE
TO authenticated
USING (
  student_id = (SELECT auth.uid())
  OR public.get_auth_role() = 'admin'::user_role
  OR EXISTS (
    SELECT 1 FROM public.batch_tutors bt
    WHERE bt.batch_id = doubts.batch_id AND bt.tutor_id = (SELECT auth.uid())
  )
)
WITH CHECK (
  student_id = (SELECT auth.uid())
  OR public.get_auth_role() = 'admin'::user_role
  OR EXISTS (
    SELECT 1 FROM public.batch_tutors bt
    WHERE bt.batch_id = doubts.batch_id AND bt.tutor_id = (SELECT auth.uid())
  )
);

-- Policies for DOUBT REPLIES
DROP POLICY IF EXISTS "Users view replies on accessible doubts" ON public.doubt_replies;
CREATE POLICY "Users view replies on accessible doubts"
ON public.doubt_replies FOR SELECT
TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.doubts d
    WHERE d.id = doubt_replies.doubt_id
    AND (
      d.student_id = (SELECT auth.uid())
      OR public.get_auth_role() = 'admin'::user_role
      OR EXISTS (
        SELECT 1 FROM public.batch_tutors bt
        WHERE bt.batch_id = d.batch_id AND bt.tutor_id = (SELECT auth.uid())
      )
    )
  )
);

DROP POLICY IF EXISTS "Users insert replies on accessible doubts" ON public.doubt_replies;
CREATE POLICY "Users insert replies on accessible doubts"
ON public.doubt_replies FOR INSERT
TO authenticated
WITH CHECK (
  sender_id = (SELECT auth.uid())
  AND EXISTS (
    SELECT 1 FROM public.doubts d
    WHERE d.id = doubt_replies.doubt_id
    AND (
      d.student_id = (SELECT auth.uid())
      OR public.get_auth_role() = 'admin'::user_role
      OR EXISTS (
        SELECT 1 FROM public.batch_tutors bt
        WHERE bt.batch_id = d.batch_id AND bt.tutor_id = (SELECT auth.uid())
      )
    )
  )
);

-- ============================================================================
-- 6. RPC FUNCTIONS
-- ============================================================================

-- Function 1: student_quizzes()
CREATE OR REPLACE FUNCTION public.student_quizzes()
RETURNS TABLE (
  id uuid,
  batch_id uuid,
  batch_name text,
  title text,
  description text,
  duration_minutes integer,
  max_score numeric,
  question_count integer,
  created_at timestamptz,
  started_at timestamptz,
  submitted_at timestamptz,
  score numeric
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = 'public'
STABLE
AS $$
  SELECT
    q.id,
    q.batch_id,
    b.name AS batch_name,
    q.title,
    q.description,
    q.duration_minutes,
    q.max_score,
    CASE WHEN jsonb_typeof(q.questions) = 'array' THEN jsonb_array_length(q.questions) ELSE 0 END AS question_count,
    q.created_at,
    qs.started_at,
    qs.submitted_at,
    qs.score
  FROM public.quizzes q
  JOIN public.batches b ON b.id = q.batch_id
  JOIN public.enrollments e ON e.batch_id = q.batch_id AND e.student_id = (SELECT auth.uid()) AND e.is_active = true
  LEFT JOIN public.quiz_submissions qs ON qs.quiz_id = q.id AND qs.student_id = (SELECT auth.uid())
  WHERE q.is_published = true
  ORDER BY q.created_at DESC;
$$;

-- Function 2: student_quiz_open(p_quiz_id uuid)
CREATE OR REPLACE FUNCTION public.student_quiz_open(p_quiz_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_user_id uuid;
  v_quiz public.quizzes%ROWTYPE;
  v_sub public.quiz_submissions%ROWTYPE;
  v_questions jsonb;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING errcode = '42501';
  END IF;

  SELECT * INTO v_quiz FROM public.quizzes WHERE id = p_quiz_id;
  IF v_quiz.id IS NULL THEN
    RAISE EXCEPTION 'Quiz not found' USING errcode = 'P0002';
  END IF;

  IF NOT (
    public.get_auth_role() IN ('admin'::user_role, 'tutor'::user_role)
    OR EXISTS (
      SELECT 1 FROM public.enrollments e
      WHERE e.batch_id = v_quiz.batch_id AND e.student_id = v_user_id AND e.is_active = true
    )
  ) THEN
    RAISE EXCEPTION 'Not enrolled in this batch' USING errcode = '42501';
  END IF;

  SELECT * INTO v_sub FROM public.quiz_submissions WHERE quiz_id = p_quiz_id AND student_id = v_user_id;
  IF v_sub.id IS NULL THEN
    INSERT INTO public.quiz_submissions (quiz_id, student_id, started_at, answers)
    VALUES (p_quiz_id, v_user_id, now(), '[]'::jsonb)
    RETURNING * INTO v_sub;
  END IF;

  IF v_sub.submitted_at IS NOT NULL THEN
    v_questions := v_quiz.questions;
  ELSE
    SELECT jsonb_agg(
      jsonb_build_object(
        'prompt', elem->>'prompt',
        'options', elem->'options',
        'points', coalesce((elem->>'points')::numeric, 1)
      )
    )
    INTO v_questions
    FROM jsonb_array_elements(v_quiz.questions) AS elem;
    IF v_questions IS NULL THEN
      v_questions := '[]'::jsonb;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'id', v_quiz.id,
    'title', v_quiz.title,
    'description', v_quiz.description,
    'duration_minutes', v_quiz.duration_minutes,
    'max_score', v_quiz.max_score,
    'started_at', v_sub.started_at,
    'submitted_at', v_sub.submitted_at,
    'score', v_sub.score,
    'answers', v_sub.answers,
    'server_now', clock_timestamp(),
    'questions', v_questions
  );
END;
$$;

-- Function 3: student_quiz_submit(p_quiz_id uuid, p_answers jsonb)
CREATE OR REPLACE FUNCTION public.student_quiz_submit(p_quiz_id uuid, p_answers jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_user_id uuid;
  v_quiz public.quizzes%ROWTYPE;
  v_sub public.quiz_submissions%ROWTYPE;
  v_score numeric := 0;
  v_idx int;
  v_len int;
  v_elem jsonb;
  v_correct int;
  v_chosen int;
  v_points numeric;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING errcode = '42501';
  END IF;

  SELECT * INTO v_quiz FROM public.quizzes WHERE id = p_quiz_id;
  IF v_quiz.id IS NULL THEN
    RAISE EXCEPTION 'Quiz not found' USING errcode = 'P0002';
  END IF;

  SELECT * INTO v_sub FROM public.quiz_submissions WHERE quiz_id = p_quiz_id AND student_id = v_user_id;
  IF v_sub.id IS NULL THEN
    RAISE EXCEPTION 'Quiz attempt has not been started' USING errcode = 'P0002';
  END IF;

  IF v_sub.submitted_at IS NOT NULL THEN
    RETURN public.student_quiz_open(p_quiz_id);
  END IF;

  v_len := jsonb_array_length(v_quiz.questions);
  FOR v_idx IN 0..(v_len - 1) LOOP
    v_elem := v_quiz.questions->v_idx;
    v_correct := (v_elem->>'correctIndex')::int;
    v_points := coalesce((v_elem->>'points')::numeric, 1);
    IF p_answers IS NOT NULL AND jsonb_typeof(p_answers) = 'array' AND jsonb_array_length(p_answers) > v_idx THEN
      v_chosen := (p_answers->>v_idx)::int;
      IF v_chosen IS NOT NULL AND v_chosen = v_correct THEN
        v_score := v_score + v_points;
      END IF;
    END IF;
  END LOOP;

  UPDATE public.quiz_submissions
  SET
    answers = coalesce(p_answers, '[]'::jsonb),
    score = v_score,
    max_score = v_quiz.max_score,
    submitted_at = now()
  WHERE quiz_id = p_quiz_id AND student_id = v_user_id;

  RETURN public.student_quiz_open(p_quiz_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.student_quizzes() TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_quiz_open(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_quiz_submit(uuid, jsonb) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.student_quizzes() FROM public, anon;
REVOKE EXECUTE ON FUNCTION public.student_quiz_open(uuid) FROM public, anon;
REVOKE EXECUTE ON FUNCTION public.student_quiz_submit(uuid, jsonb) FROM public, anon;
