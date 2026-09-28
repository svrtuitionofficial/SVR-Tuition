-- Batch leaderboards (tests and quizzes ranked separately). Idempotent. Apply via Supabase SQL Editor.
-- Requires 20260912_quizzes_doubts.sql + 20260914_quiz_assign_timer.sql.
--
-- Students cannot read classmates' marks / quiz submissions under RLS, so the ranking is aggregated here.
-- Callers: students actively enrolled in the batch, their linked parents, the batch's tutors, admins.
-- No new tables (nothing to put RLS on): read-only SECURITY DEFINER function over existing tables.

CREATE INDEX IF NOT EXISTS idx_quizzes_exam ON public.quizzes(exam_id);
CREATE INDEX IF NOT EXISTS idx_quiz_submissions_quiz ON public.quiz_submissions(quiz_id);

-- p_kind: 'tests'   = marks on the batch's exams (score / total_marks), exam_date in range; exams created
--                     for online quizzes are excluded so a quiz never counts twice.
--         'quizzes' = graded submissions of the batch's whole-batch quizzes (student_ids IS NULL; personal
--                     revision quizzes are left out), submitted (IST date) in range.
-- p_from / p_to: inclusive IST dates; NULL p_from = all time (then no previous period).
-- prev_avg / prev_attempts: the same student over the equal-length window right before p_from (for "Most improved").
-- Ranks are dense: equal average and equal attempts share a rank.
-- display_name: full name for staff; first name + last initial for students and parents.
CREATE OR REPLACE FUNCTION public.batch_leaderboard(p_batch UUID, p_kind TEXT, p_from DATE DEFAULT NULL, p_to DATE DEFAULT NULL)
RETURNS TABLE (
    rank INTEGER, student_id UUID, display_name TEXT, avg_percent NUMERIC, attempts INTEGER,
    best_percent NUMERIC, prev_avg NUMERIC, prev_attempts INTEGER, is_me BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT := public.get_auth_role()::text;
    v_staff BOOLEAN;
    v_to DATE := COALESCE(p_to, (now() AT TIME ZONE 'Asia/Kolkata')::date);
    v_prev_from DATE;
    v_prev_to DATE;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    IF p_kind IS NULL OR p_kind NOT IN ('tests', 'quizzes') THEN RAISE EXCEPTION 'Invalid leaderboard kind' USING ERRCODE = '22023'; END IF;

    -- COALESCE: a caller without a profile row has a NULL role, and NOT NULL would skip the RAISE below.
    v_staff := COALESCE(v_role = 'admin'
        OR (v_role = 'tutor' AND EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = p_batch AND bt.tutor_id = v_uid)), false);
    IF NOT v_staff AND NOT EXISTS (
        SELECT 1 FROM public.enrollments e
         WHERE e.batch_id = p_batch AND e.is_active
           AND (e.student_id = v_uid
                OR EXISTS (SELECT 1 FROM public.parent_student ps WHERE ps.parent_id = v_uid AND ps.student_id = e.student_id))
    ) THEN
        RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501';
    END IF;

    IF p_from IS NOT NULL AND v_to >= p_from THEN
        v_prev_to := p_from - 1;
        v_prev_from := p_from - (v_to - p_from + 1);
    END IF;

    RETURN QUERY
    WITH members AS (
        SELECT e.student_id AS sid FROM public.enrollments e WHERE e.batch_id = p_batch AND e.is_active
    ),
    scores AS (
        SELECT m.student_id AS sid, x.exam_date AS day,
               m.score::numeric * 100 / COALESCE(NULLIF(x.total_marks, 0), 100) AS pct
          FROM public.marks m
          JOIN public.exams x ON x.id = m.exam_id
         WHERE p_kind = 'tests'
           AND x.batch_id = p_batch
           AND COALESCE(x.description, '') <> 'Online quiz (auto-graded)'
           AND NOT EXISTS (SELECT 1 FROM public.quizzes q WHERE q.exam_id = x.id)
           AND m.score IS NOT NULL
        UNION ALL
        SELECT s.student_id, (s.submitted_at AT TIME ZONE 'Asia/Kolkata')::date,
               s.score::numeric * 100 / NULLIF(COALESCE(NULLIF(s.max_score, 0), q.max_score), 0)
          FROM public.quiz_submissions s
          JOIN public.quizzes q ON q.id = s.quiz_id
         WHERE p_kind = 'quizzes'
           AND q.batch_id = p_batch
           AND q.student_ids IS NULL
           AND s.submitted_at IS NOT NULL
           AND s.score IS NOT NULL
    ),
    cur AS (
        SELECT sc.sid, avg(sc.pct) AS avg_pct, count(*)::int AS n, max(sc.pct) AS best
          FROM scores sc
         WHERE sc.pct IS NOT NULL
           AND (p_from IS NULL OR sc.day >= p_from) AND (p_to IS NULL OR sc.day <= p_to)
         GROUP BY sc.sid
    ),
    prev AS (
        SELECT sc.sid, avg(sc.pct) AS avg_pct, count(*)::int AS n
          FROM scores sc
         WHERE v_prev_from IS NOT NULL AND sc.pct IS NOT NULL
           AND sc.day BETWEEN v_prev_from AND v_prev_to
         GROUP BY sc.sid
    )
    SELECT dense_rank() OVER (ORDER BY round(c.avg_pct, 1) DESC, c.n DESC)::int,
           c.sid,
           CASE
               WHEN v_staff THEN COALESCE(NULLIF(trim(p.full_name), ''), split_part(p.email, '@', 1))
               WHEN NULLIF(trim(p.full_name), '') IS NULL THEN 'Student'
               WHEN array_length(regexp_split_to_array(trim(p.full_name), '\s+'), 1) = 1 THEN trim(p.full_name)
               ELSE split_part(trim(p.full_name), ' ', 1) || ' '
                    || upper(left((regexp_split_to_array(trim(p.full_name), '\s+'))[array_length(regexp_split_to_array(trim(p.full_name), '\s+'), 1)], 1)) || '.'
           END,
           round(c.avg_pct, 1),
           c.n,
           round(c.best, 1),
           round(pv.avg_pct, 1),
           COALESCE(pv.n, 0),
           c.sid = v_uid
      FROM cur c
      JOIN members mb ON mb.sid = c.sid
      JOIN public.profiles p ON p.id = c.sid
      LEFT JOIN prev pv ON pv.sid = c.sid
     ORDER BY 1, 3;
END;
$$;

REVOKE ALL ON FUNCTION public.batch_leaderboard(UUID, TEXT, DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.batch_leaderboard(UUID, TEXT, DATE, DATE) TO authenticated;

NOTIFY pgrst, 'reload schema';
