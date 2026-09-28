-- AI Tutor replies on the Doubt Desk. Idempotent. Apply via Supabase SQL Editor after 20260912_quizzes_doubts.sql.
-- AI rows are written only by /api/doubts/[id]/ai with the service role: is_ai = true, sender_id NULL.

ALTER TABLE public.doubt_replies ADD COLUMN IF NOT EXISTS is_ai BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE public.doubt_replies ALTER COLUMN sender_id DROP NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'doubt_replies_sender_or_ai' AND conrelid = 'public.doubt_replies'::regclass) THEN
        ALTER TABLE public.doubt_replies ADD CONSTRAINT doubt_replies_sender_or_ai CHECK (is_ai OR sender_id IS NOT NULL);
    END IF;
END $$;

-- Per-student daily AI cap counts these.
CREATE INDEX IF NOT EXISTS idx_doubt_replies_ai ON public.doubt_replies(created_at) WHERE is_ai;

-- Clients can never forge an AI row (the service role bypasses RLS).
DROP POLICY IF EXISTS "Post doubt replies" ON public.doubt_replies;
CREATE POLICY "Post doubt replies" ON public.doubt_replies
    FOR INSERT WITH CHECK (
        sender_id = (select auth.uid())
        AND is_ai = false
        AND EXISTS (SELECT 1 FROM public.doubts d WHERE d.id = doubt_replies.doubt_id)
    );

-- AI replies neither notify tutors nor stamp first_response_at: the tutor SLA clock is unchanged.
CREATE OR REPLACE FUNCTION public.doubt_replies_after_insert()
RETURNS TRIGGER AS $$
DECLARE
    d public.doubts;
BEGIN
    IF NEW.is_ai THEN
        RETURN NEW;
    END IF;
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

-- Atomic AI caps. The route claims a slot here BEFORE calling Claude and drops the claim once the call ends (the reply
-- row, if any, is inserted first), so concurrent requests can never all pass the per-doubt / per-day check.
-- In-flight claims count alongside existing AI replies. Service role only: RLS on, no policies, no client grants.
CREATE TABLE IF NOT EXISTS public.doubt_ai_claims (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    doubt_id UUID NOT NULL REFERENCES public.doubts(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_doubt_ai_claims_student ON public.doubt_ai_claims(student_id);
CREATE INDEX IF NOT EXISTS idx_doubt_ai_claims_doubt ON public.doubt_ai_claims(doubt_id);
ALTER TABLE public.doubt_ai_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.doubt_ai_claims FROM anon, authenticated;

-- Returns {claim_id, doubt_count, day_count}; claim_id is NULL when a cap is reached. Counts include in-flight claims.
CREATE OR REPLACE FUNCTION public.doubt_ai_claim(p_doubt_id UUID, p_since TIMESTAMPTZ, p_per_doubt INTEGER, p_per_day INTEGER)
RETURNS JSONB AS $$
DECLARE
    v_student UUID;
    v_doubt INTEGER;
    v_day INTEGER;
    v_claim UUID;
BEGIN
    SELECT student_id INTO v_student FROM public.doubts WHERE id = p_doubt_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Doubt not found'; END IF;

    -- Serialise one student's claims (both caps are per student); released at commit, after the claim is visible.
    PERFORM pg_advisory_xact_lock(hashtextextended('doubt_ai_claim:' || v_student::text, 0));

    -- The route runs at most 60 s; an older claim belongs to a request that died before releasing it.
    DELETE FROM public.doubt_ai_claims WHERE student_id = v_student AND created_at < now() - interval '2 minutes';

    SELECT (SELECT count(*) FROM public.doubt_replies WHERE doubt_id = p_doubt_id AND is_ai)
         + (SELECT count(*) FROM public.doubt_ai_claims WHERE doubt_id = p_doubt_id)
      INTO v_doubt;
    SELECT (SELECT count(*) FROM public.doubt_replies r JOIN public.doubts d ON d.id = r.doubt_id
             WHERE r.is_ai AND d.student_id = v_student AND r.created_at >= p_since)
         + (SELECT count(*) FROM public.doubt_ai_claims WHERE student_id = v_student)
      INTO v_day;

    IF v_doubt < p_per_doubt AND v_day < p_per_day THEN
        INSERT INTO public.doubt_ai_claims (doubt_id, student_id) VALUES (p_doubt_id, v_student) RETURNING id INTO v_claim;
    END IF;
    RETURN jsonb_build_object('claim_id', v_claim, 'doubt_count', v_doubt, 'day_count', v_day);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;
REVOKE ALL ON FUNCTION public.doubt_ai_claim(UUID, TIMESTAMPTZ, INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.doubt_ai_claim(UUID, TIMESTAMPTZ, INTEGER, INTEGER) TO service_role;
