-- Batch FAQ for the Doubt Desk: tutors / admins pin a doubt's answer so the whole batch can read it.
-- Columns derived from the mobile apps (lib/components/doubts/batch_faq.dart): the client selects
--   id, batch_id, doubt_id, subject, chapter, question, answer, created_at
-- inserts { question, answer, batch_id, doubt_id, subject, chapter } and updates { question, answer }.
-- One FAQ per doubt (the client maps a 23505 to "This doubt is already pinned").
-- Idempotent. Apply via Supabase SQL Editor after 20260912_quizzes_doubts.sql and 20260920_mobile_parity_fixes.sql.

CREATE TABLE IF NOT EXISTS public.doubt_faqs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    doubt_id UUID REFERENCES public.doubts(id) ON DELETE SET NULL,
    subject TEXT,
    chapter TEXT,
    question TEXT NOT NULL CHECK (length(trim(question)) > 0),
    answer TEXT NOT NULL CHECK (length(trim(answer)) > 0),
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_doubt_faqs_doubt ON public.doubt_faqs(doubt_id) WHERE doubt_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_doubt_faqs_batch_created ON public.doubt_faqs(batch_id, created_at DESC);

-- updated_at ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.doubt_faqs_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_doubt_faqs_updated_at ON public.doubt_faqs;
CREATE TRIGGER trg_doubt_faqs_updated_at BEFORE UPDATE ON public.doubt_faqs
    FOR EACH ROW EXECUTE FUNCTION public.doubt_faqs_touch_updated_at();

-- RLS ----------------------------------------------------------------------------------------------------
-- Read: admins, tutors of the batch, students actively enrolled in the batch, parents of such students.
-- Write: admins and tutors of the batch only (students never author an FAQ).
ALTER TABLE public.doubt_faqs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "View batch FAQs" ON public.doubt_faqs;
CREATE POLICY "View batch FAQs" ON public.doubt_faqs
    FOR SELECT USING (
        (select public.get_auth_role()) = 'admin'
        OR public.is_tutor_of_batch(doubt_faqs.batch_id)
        OR EXISTS (
            SELECT 1 FROM public.enrollments e
            WHERE e.batch_id = doubt_faqs.batch_id AND e.student_id = (select auth.uid()) AND e.is_active
        )
        OR public.is_parent_of_batch(doubt_faqs.batch_id)
    );

DROP POLICY IF EXISTS "Staff pin batch FAQs" ON public.doubt_faqs;
CREATE POLICY "Staff pin batch FAQs" ON public.doubt_faqs
    FOR INSERT WITH CHECK (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(doubt_faqs.batch_id))
    );

DROP POLICY IF EXISTS "Staff edit batch FAQs" ON public.doubt_faqs;
CREATE POLICY "Staff edit batch FAQs" ON public.doubt_faqs
    FOR UPDATE USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(doubt_faqs.batch_id))
    ) WITH CHECK (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(doubt_faqs.batch_id))
    );

DROP POLICY IF EXISTS "Staff unpin batch FAQs" ON public.doubt_faqs;
CREATE POLICY "Staff unpin batch FAQs" ON public.doubt_faqs
    FOR DELETE USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND public.is_tutor_of_batch(doubt_faqs.batch_id))
    );

GRANT SELECT, INSERT, UPDATE, DELETE ON public.doubt_faqs TO authenticated;
