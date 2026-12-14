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

    -- Older web clients sent the option index directly. Flutter uses a choice object.
    SELECT COALESCE(jsonb_object_agg(answer.key,
             CASE WHEN jsonb_typeof(answer.value) = 'number'
                  THEN jsonb_build_object('choice', answer.value)
                  ELSE answer.value END), '{}'::jsonb)
      INTO p_answers
      FROM jsonb_each(p_answers) AS answer;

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
