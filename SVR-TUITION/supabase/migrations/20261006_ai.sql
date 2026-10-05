-- v4.0 AI features: usage log, student answer-check history, tutor AI papers, report card remarks.
-- Written by the Next.js server (service role) for ai_usage / ai_answer_feedback; the app writes papers and remarks
-- itself under RLS. Idempotent. Apply via Supabase SQL Editor (after 20260920_mobile_parity_fixes.sql).

-- ---------------------------------------------------------------------------
-- 1. ai_usage: one row per AI call (feature, provider, latency). Admin read only.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ai_usage (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    feature TEXT NOT NULL CHECK (length(feature) <= 40),
    provider TEXT CHECK (provider IS NULL OR length(provider) <= 40),
    model TEXT CHECK (model IS NULL OR length(model) <= 120),
    ok BOOLEAN NOT NULL DEFAULT true,
    tokens INTEGER,
    latency_ms INTEGER,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ai_usage_user_feature ON public.ai_usage(user_id, feature, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_usage_created ON public.ai_usage(created_at DESC);

ALTER TABLE public.ai_usage ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Admin reads AI usage" ON public.ai_usage;
CREATE POLICY "Admin reads AI usage" ON public.ai_usage
    FOR SELECT USING ((select public.get_auth_role()) = 'admin');

-- ---------------------------------------------------------------------------
-- 2. ai_answer_feedback: a student's AI answer checks (history). Server inserts; student / parent / admin read.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ai_answer_feedback (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    subject TEXT CHECK (subject IS NULL OR length(subject) <= 80),
    chapter TEXT CHECK (chapter IS NULL OR length(chapter) <= 120),
    question TEXT CHECK (question IS NULL OR length(question) <= 4000),
    max_marks NUMERIC(6,2),
    result JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ai_answer_feedback_student ON public.ai_answer_feedback(student_id, created_at DESC);

ALTER TABLE public.ai_answer_feedback ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "View AI answer feedback" ON public.ai_answer_feedback;
CREATE POLICY "View AI answer feedback" ON public.ai_answer_feedback
    FOR SELECT USING (
        student_id = (select auth.uid())
        OR (select public.get_auth_role()) = 'admin'
        OR public.is_parent_of(ai_answer_feedback.student_id)
    );
DROP POLICY IF EXISTS "Student deletes own AI feedback" ON public.ai_answer_feedback;
CREATE POLICY "Student deletes own AI feedback" ON public.ai_answer_feedback
    FOR DELETE USING (student_id = (select auth.uid()) OR (select public.get_auth_role()) = 'admin');

-- ---------------------------------------------------------------------------
-- 3. ai_generated_papers: tutor / admin saved AI question papers (sections + answer key as JSON).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ai_generated_papers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_by UUID NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
    batch_id UUID REFERENCES public.batches(id) ON DELETE SET NULL,
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 200),
    subject TEXT CHECK (subject IS NULL OR length(subject) <= 80),
    class_level TEXT CHECK (class_level IS NULL OR length(class_level) <= 80),
    total_marks INTEGER CHECK (total_marks IS NULL OR total_marks BETWEEN 1 AND 500),
    paper JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ai_generated_papers_owner ON public.ai_generated_papers(created_by, created_at DESC);

ALTER TABLE public.ai_generated_papers ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "View AI papers" ON public.ai_generated_papers;
CREATE POLICY "View AI papers" ON public.ai_generated_papers
    FOR SELECT USING (
        created_by = (select auth.uid())
        OR (select public.get_auth_role()) = 'admin'
        OR (ai_generated_papers.batch_id IS NOT NULL AND public.is_tutor_of_batch(ai_generated_papers.batch_id))
    );
DROP POLICY IF EXISTS "Staff save AI papers" ON public.ai_generated_papers;
CREATE POLICY "Staff save AI papers" ON public.ai_generated_papers
    FOR INSERT WITH CHECK (
        created_by = (select auth.uid())
        AND (select public.get_auth_role()) IN ('admin', 'tutor')
        AND (ai_generated_papers.batch_id IS NULL OR (select public.get_auth_role()) = 'admin' OR public.is_tutor_of_batch(ai_generated_papers.batch_id))
    );
DROP POLICY IF EXISTS "Owner edits AI papers" ON public.ai_generated_papers;
CREATE POLICY "Owner edits AI papers" ON public.ai_generated_papers
    FOR UPDATE USING (created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin')
    WITH CHECK (created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin');
DROP POLICY IF EXISTS "Owner deletes AI papers" ON public.ai_generated_papers;
CREATE POLICY "Owner deletes AI papers" ON public.ai_generated_papers
    FOR DELETE USING (created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin');

-- ---------------------------------------------------------------------------
-- 4. report_card_remarks: one tutor remark per student per month (AI-drafted or typed), shown on the report
--    card once approved.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.report_card_remarks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    month SMALLINT NOT NULL CHECK (month BETWEEN 1 AND 12),
    year SMALLINT NOT NULL CHECK (year BETWEEN 2020 AND 2100),
    remark TEXT NOT NULL CHECK (length(trim(remark)) BETWEEN 1 AND 600),
    author_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ai_drafted BOOLEAN NOT NULL DEFAULT false,
    approved BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (student_id, month, year)
);
CREATE INDEX IF NOT EXISTS idx_report_card_remarks_period ON public.report_card_remarks(year, month);

CREATE OR REPLACE FUNCTION public.ai_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_report_card_remarks_updated_at ON public.report_card_remarks;
CREATE TRIGGER trg_report_card_remarks_updated_at BEFORE UPDATE ON public.report_card_remarks
    FOR EACH ROW EXECUTE FUNCTION public.ai_touch_updated_at();
DROP TRIGGER IF EXISTS trg_ai_generated_papers_updated_at ON public.ai_generated_papers;
CREATE TRIGGER trg_ai_generated_papers_updated_at BEFORE UPDATE ON public.ai_generated_papers
    FOR EACH ROW EXECUTE FUNCTION public.ai_touch_updated_at();

ALTER TABLE public.report_card_remarks ENABLE ROW LEVEL SECURITY;

-- Staff: admin, or a tutor of one of the student's active batches. Students / parents: approved remarks only.
DROP POLICY IF EXISTS "View report card remarks" ON public.report_card_remarks;
CREATE POLICY "View report card remarks" ON public.report_card_remarks
    FOR SELECT USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = report_card_remarks.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
        ))
        OR (approved AND (student_id = (select auth.uid()) OR public.is_parent_of(report_card_remarks.student_id)))
    );

DROP POLICY IF EXISTS "Staff write report card remarks" ON public.report_card_remarks;
CREATE POLICY "Staff write report card remarks" ON public.report_card_remarks
    FOR INSERT WITH CHECK (
        author_id = (select auth.uid())
        AND (
            (select public.get_auth_role()) = 'admin'
            OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
                SELECT 1 FROM public.enrollments e
                JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
                WHERE e.student_id = report_card_remarks.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
            ))
        )
    );

DROP POLICY IF EXISTS "Staff edit report card remarks" ON public.report_card_remarks;
CREATE POLICY "Staff edit report card remarks" ON public.report_card_remarks
    FOR UPDATE USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = report_card_remarks.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
        ))
    ) WITH CHECK (author_id = (select auth.uid()));

DROP POLICY IF EXISTS "Staff delete report card remarks" ON public.report_card_remarks;
CREATE POLICY "Staff delete report card remarks" ON public.report_card_remarks
    FOR DELETE USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND author_id = (select auth.uid()))
    );

NOTIFY pgrst, 'reload schema';
