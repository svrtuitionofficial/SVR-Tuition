-- Online quizzes (server-graded, feeds marks) + Doubt Desk. Idempotent. Apply via Supabase SQL Editor.

-- ============================================
-- 1. QUIZZES
-- ============================================
-- questions: [{ prompt, options: text[], correctIndex int, points int, explanation? }]
CREATE TABLE IF NOT EXISTS public.quizzes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    exam_id UUID REFERENCES public.exams(id) ON DELETE SET NULL,
    title TEXT NOT NULL CHECK (length(trim(title)) > 0),
    description TEXT,
    questions JSONB NOT NULL CHECK (jsonb_typeof(questions) = 'array' AND jsonb_array_length(questions) > 0),
    duration_minutes INTEGER NOT NULL DEFAULT 15 CHECK (duration_minutes BETWEEN 1 AND 180),
    max_score INTEGER NOT NULL DEFAULT 0,
    is_published BOOLEAN NOT NULL DEFAULT true,
    created_by UUID NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_quizzes_batch ON public.quizzes(batch_id);
CREATE INDEX IF NOT EXISTS idx_quizzes_created_by ON public.quizzes(created_by);

CREATE TABLE IF NOT EXISTS public.quiz_submissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    quiz_id UUID NOT NULL REFERENCES public.quizzes(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    answers JSONB NOT NULL DEFAULT '[]'::jsonb,
    score INTEGER,
    max_score INTEGER,
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    submitted_at TIMESTAMPTZ,
    UNIQUE (quiz_id, student_id)
);
CREATE INDEX IF NOT EXISTS idx_quiz_submissions_student ON public.quiz_submissions(student_id);

ALTER TABLE public.quizzes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_submissions ENABLE ROW LEVEL SECURITY;

-- Students never read quizzes directly (answer key lives there); they go through the RPCs below.
DROP POLICY IF EXISTS "Staff view batch quizzes" ON public.quizzes;
CREATE POLICY "Staff view batch quizzes" ON public.quizzes
    FOR SELECT USING (
        public.get_auth_role() = 'admin'
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = quizzes.batch_id AND bt.tutor_id = (select auth.uid()))
    );

DROP POLICY IF EXISTS "Tutors create batch quizzes" ON public.quizzes;
CREATE POLICY "Tutors create batch quizzes" ON public.quizzes
    FOR INSERT WITH CHECK (
        created_by = (select auth.uid()) AND (
            public.get_auth_role() = 'admin'
            OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = quizzes.batch_id AND bt.tutor_id = (select auth.uid()))
        )
    );

DROP POLICY IF EXISTS "Owners manage quizzes" ON public.quizzes;
CREATE POLICY "Owners manage quizzes" ON public.quizzes
    FOR UPDATE USING (created_by = (select auth.uid()) OR public.get_auth_role() = 'admin')
    WITH CHECK (created_by = (select auth.uid()) OR public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Owners delete quizzes" ON public.quizzes;
CREATE POLICY "Owners delete quizzes" ON public.quizzes
    FOR DELETE USING (created_by = (select auth.uid()) OR public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "View quiz submissions" ON public.quiz_submissions;
CREATE POLICY "View quiz submissions" ON public.quiz_submissions
    FOR SELECT USING (
        student_id = (select auth.uid())
        OR public.get_auth_role() = 'admin'
        OR EXISTS (
            SELECT 1 FROM public.quizzes q JOIN public.batch_tutors bt ON bt.batch_id = q.batch_id
            WHERE q.id = quiz_submissions.quiz_id AND bt.tutor_id = (select auth.uid())
        )
    );

-- Score total + linked exam row so auto-graded scores land in marks / results / analytics.
CREATE OR REPLACE FUNCTION public.quizzes_before_insert()
RETURNS TRIGGER AS $$
BEGIN
    NEW.max_score := (
        SELECT COALESCE(SUM(GREATEST(COALESCE((q->>'points')::int, 1), 1)), 0)
        FROM jsonb_array_elements(NEW.questions) q
    );
    IF NEW.exam_id IS NULL THEN
        INSERT INTO public.exams (name, description, batch_id, category, exam_date, total_marks, created_by)
        VALUES (NEW.title, 'Online quiz (auto-graded)', NEW.batch_id, 'tuition', (now() AT TIME ZONE 'Asia/Kolkata')::date, NEW.max_score, NEW.created_by)
        RETURNING id INTO NEW.exam_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_quizzes_before_insert ON public.quizzes;
CREATE TRIGGER trg_quizzes_before_insert BEFORE INSERT ON public.quizzes
    FOR EACH ROW EXECUTE FUNCTION public.quizzes_before_insert();

-- Deleting an unattempted quiz also removes its empty exam row.
CREATE OR REPLACE FUNCTION public.quizzes_after_delete()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.exam_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.marks WHERE exam_id = OLD.exam_id) THEN
        DELETE FROM public.exams WHERE id = OLD.exam_id;
    END IF;
    RETURN OLD;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_quizzes_after_delete ON public.quizzes;
CREATE TRIGGER trg_quizzes_after_delete AFTER DELETE ON public.quizzes
    FOR EACH ROW EXECUTE FUNCTION public.quizzes_after_delete();

-- Quizzes visible to the calling student (published, active enrollment) with their attempt state.
CREATE OR REPLACE FUNCTION public.student_quizzes()
RETURNS TABLE (
    id UUID, batch_id UUID, batch_name TEXT, title TEXT, description TEXT, duration_minutes INTEGER,
    max_score INTEGER, question_count INTEGER, created_at TIMESTAMPTZ, started_at TIMESTAMPTZ, submitted_at TIMESTAMPTZ, score INTEGER
) AS $$
    SELECT q.id, q.batch_id, b.name, q.title, q.description, q.duration_minutes, q.max_score,
           jsonb_array_length(q.questions), q.created_at, s.started_at, s.submitted_at, s.score
    FROM public.quizzes q
    JOIN public.enrollments e ON e.batch_id = q.batch_id AND e.student_id = (select auth.uid()) AND e.is_active
    JOIN public.batches b ON b.id = q.batch_id
    LEFT JOIN public.quiz_submissions s ON s.quiz_id = q.id AND s.student_id = (select auth.uid())
    WHERE q.is_published
    ORDER BY q.created_at DESC
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public;

-- Start (or resume) an attempt. Answer key/explanations are stripped until the attempt is submitted.
CREATE OR REPLACE FUNCTION public.student_quiz_open(p_quiz_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    q public.quizzes;
    s public.quiz_submissions;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_published;
    IF NOT FOUND OR NOT EXISTS (
        SELECT 1 FROM public.enrollments WHERE batch_id = q.batch_id AND student_id = v_uid AND is_active
    ) THEN
        RAISE EXCEPTION 'Quiz not found';
    END IF;

    INSERT INTO public.quiz_submissions (quiz_id, student_id) VALUES (q.id, v_uid)
    ON CONFLICT (quiz_id, student_id) DO NOTHING;
    SELECT * INTO s FROM public.quiz_submissions WHERE quiz_id = q.id AND student_id = v_uid;

    RETURN jsonb_build_object(
        'id', q.id, 'title', q.title, 'description', q.description,
        'duration_minutes', q.duration_minutes, 'max_score', q.max_score,
        'started_at', s.started_at, 'submitted_at', s.submitted_at, 'score', s.score, 'answers', s.answers,
        'server_now', now(),
        'questions', CASE WHEN s.submitted_at IS NULL
            THEN (SELECT jsonb_agg(x - 'correctIndex' - 'explanation' ORDER BY i) FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i))
            ELSE q.questions END
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Grade server-side, lock the attempt, and upsert the score into marks. Retrying after submit is a no-op.
CREATE OR REPLACE FUNCTION public.student_quiz_submit(p_quiz_id UUID, p_answers JSONB)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    q public.quizzes;
    s public.quiz_submissions;
    v_score INTEGER;
BEGIN
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'array' THEN
        RAISE EXCEPTION 'Invalid answers';
    END IF;
    SELECT * INTO s FROM public.quiz_submissions WHERE quiz_id = p_quiz_id AND student_id = v_uid FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Start the quiz first';
    END IF;
    IF s.submitted_at IS NULL THEN
        SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id;
        SELECT COALESCE(SUM(CASE WHEN (p_answers ->> (t.i - 1)::int) = (t.x ->> 'correctIndex')
                                 THEN GREATEST(COALESCE((t.x ->> 'points')::int, 1), 1) ELSE 0 END), 0)
          INTO v_score
          FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i);

        UPDATE public.quiz_submissions
           SET answers = p_answers, score = v_score, max_score = q.max_score, submitted_at = now()
         WHERE id = s.id;

        IF q.exam_id IS NOT NULL THEN
            INSERT INTO public.marks (exam_id, student_id, score, remarks, graded_by)
            VALUES (q.exam_id, v_uid, v_score, 'Auto-graded online quiz', q.created_by)
            ON CONFLICT (exam_id, student_id) DO UPDATE SET score = EXCLUDED.score;
        END IF;
    END IF;
    RETURN public.student_quiz_open(p_quiz_id);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

REVOKE ALL ON FUNCTION public.student_quizzes() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.student_quiz_open(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.student_quiz_submit(UUID, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.student_quizzes() TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_quiz_open(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.student_quiz_submit(UUID, JSONB) TO authenticated;

-- ============================================
-- 2. DOUBT DESK
-- ============================================
CREATE TABLE IF NOT EXISTS public.doubts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    subject TEXT,
    chapter TEXT,
    question TEXT NOT NULL CHECK (length(trim(question)) > 0),
    attachment_url TEXT,
    attachment_name TEXT,
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
    first_response_at TIMESTAMPTZ,
    resolved_at TIMESTAMPTZ,
    resolved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_doubts_batch_status ON public.doubts(batch_id, status);
CREATE INDEX IF NOT EXISTS idx_doubts_student ON public.doubts(student_id);

CREATE TABLE IF NOT EXISTS public.doubt_replies (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    doubt_id UUID NOT NULL REFERENCES public.doubts(id) ON DELETE CASCADE,
    sender_id UUID NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
    text TEXT,
    attachment_url TEXT,
    attachment_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (length(trim(COALESCE(text, ''))) > 0 OR attachment_url IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS idx_doubt_replies_doubt ON public.doubt_replies(doubt_id, created_at);

ALTER TABLE public.doubts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.doubt_replies ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "View doubts" ON public.doubts;
CREATE POLICY "View doubts" ON public.doubts
    FOR SELECT USING (
        student_id = (select auth.uid())
        OR public.get_auth_role() = 'admin'
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = doubts.batch_id AND bt.tutor_id = (select auth.uid()))
    );

DROP POLICY IF EXISTS "Students ask doubts" ON public.doubts;
CREATE POLICY "Students ask doubts" ON public.doubts
    FOR INSERT WITH CHECK (
        student_id = (select auth.uid())
        AND status = 'open'
        AND EXISTS (SELECT 1 FROM public.enrollments e WHERE e.batch_id = doubts.batch_id AND e.student_id = (select auth.uid()) AND e.is_active)
    );

DROP POLICY IF EXISTS "Resolve doubts" ON public.doubts;
CREATE POLICY "Resolve doubts" ON public.doubts
    FOR UPDATE USING (
        student_id = (select auth.uid())
        OR public.get_auth_role() = 'admin'
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = doubts.batch_id AND bt.tutor_id = (select auth.uid()))
    );

DROP POLICY IF EXISTS "Admins delete doubts" ON public.doubts;
CREATE POLICY "Admins delete doubts" ON public.doubts
    FOR DELETE USING (public.get_auth_role() = 'admin' OR (student_id = (select auth.uid()) AND first_response_at IS NULL));

-- Reply visibility piggybacks on doubts RLS (the subquery runs as the caller).
DROP POLICY IF EXISTS "View doubt replies" ON public.doubt_replies;
CREATE POLICY "View doubt replies" ON public.doubt_replies
    FOR SELECT USING (EXISTS (SELECT 1 FROM public.doubts d WHERE d.id = doubt_replies.doubt_id));

DROP POLICY IF EXISTS "Post doubt replies" ON public.doubt_replies;
CREATE POLICY "Post doubt replies" ON public.doubt_replies
    FOR INSERT WITH CHECK (
        sender_id = (select auth.uid())
        AND EXISTS (SELECT 1 FROM public.doubts d WHERE d.id = doubt_replies.doubt_id)
    );

-- SLA clock: first staff reply stamps first_response_at. A student follow-up notifies the batch tutors (in-app).
CREATE OR REPLACE FUNCTION public.doubt_replies_after_insert()
RETURNS TRIGGER AS $$
DECLARE
    d public.doubts;
BEGIN
    SELECT * INTO d FROM public.doubts WHERE id = NEW.doubt_id;
    IF d.student_id = NEW.sender_id THEN
        INSERT INTO public.notifications (user_id, sender_id, sender_name, title, message, type, priority, related_id, link)
        SELECT bt.tutor_id, NEW.sender_id, p.full_name, 'Doubt follow-up',
               left(COALESCE(NULLIF(trim(NEW.text), ''), 'Sent an attachment'), 300), 'class', 'normal', d.id, '/tutor/doubts/' || d.id
          FROM public.batch_tutors bt
          LEFT JOIN public.profiles p ON p.id = NEW.sender_id
         WHERE bt.batch_id = d.batch_id;
    ELSIF d.first_response_at IS NULL THEN
        UPDATE public.doubts SET first_response_at = NEW.created_at WHERE id = d.id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_doubt_replies_after_insert ON public.doubt_replies;
CREATE TRIGGER trg_doubt_replies_after_insert AFTER INSERT ON public.doubt_replies
    FOR EACH ROW EXECUTE FUNCTION public.doubt_replies_after_insert();

-- New doubt: in-app notification to every tutor of the batch (students cannot insert notifications).
CREATE OR REPLACE FUNCTION public.doubts_after_insert()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO public.notifications (user_id, sender_id, sender_name, title, message, type, priority, related_id, link)
    SELECT bt.tutor_id, NEW.student_id, p.full_name,
           'New doubt' || COALESCE(': ' || NULLIF(trim(NEW.subject), ''), ''),
           left(NEW.question, 300), 'class', 'normal', NEW.id, '/tutor/doubts'
      FROM public.batch_tutors bt
      LEFT JOIN public.profiles p ON p.id = NEW.student_id
     WHERE bt.batch_id = NEW.batch_id;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_doubts_after_insert ON public.doubts;
CREATE TRIGGER trg_doubts_after_insert AFTER INSERT ON public.doubts
    FOR EACH ROW EXECUTE FUNCTION public.doubts_after_insert();

-- notifications.link is used for deep links; make sure the column exists on older databases.
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS link TEXT;
