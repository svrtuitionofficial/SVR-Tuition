-- ==============================================================================
-- Migration: Disappearing messages (per tutor↔student contact)
-- Description: Tutor picks Off / 7 days / 30 days / 6 months per student. A BEFORE INSERT
--              trigger stamps messages.expires_at for that pair (both directions, web app
--              included). Expired rows are hidden by clients immediately and purged by
--              pg_cron every 15 minutes (or by the participants on chat open).
--              Voice notes need no schema: they are ordinary attachments (.m4a).
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.chat_timers (
    tutor_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    student_id  UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    ttl_seconds INTEGER NOT NULL CHECK (ttl_seconds > 0),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (tutor_id, student_id)
);

ALTER TABLE public.chat_timers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Tutor manages own chat timers" ON public.chat_timers;
CREATE POLICY "Tutor manages own chat timers" ON public.chat_timers
    FOR ALL TO authenticated
    USING (tutor_id = (select auth.uid()))
    WITH CHECK (tutor_id = (select auth.uid()));

DROP POLICY IF EXISTS "Student reads own chat timers" ON public.chat_timers;
CREATE POLICY "Student reads own chat timers" ON public.chat_timers
    FOR SELECT TO authenticated
    USING (student_id = (select auth.uid()));

ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ;
CREATE INDEX IF NOT EXISTS idx_messages_expires_at ON public.messages (expires_at) WHERE expires_at IS NOT NULL;

-- Stamp expiry at insert time from the pair's timer (applies to new messages only, like WhatsApp).
CREATE OR REPLACE FUNCTION public.set_message_expiry()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    ttl INTEGER;
BEGIN
    SELECT ttl_seconds INTO ttl
    FROM public.chat_timers
    WHERE (tutor_id = NEW.sender_id AND student_id = NEW.receiver_id)
       OR (tutor_id = NEW.receiver_id AND student_id = NEW.sender_id)
    LIMIT 1;
    IF ttl IS NOT NULL THEN
        NEW.expires_at := COALESCE(NEW.created_at, now()) + make_interval(secs => ttl);
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_message_expiry ON public.messages;
CREATE TRIGGER trg_message_expiry
    BEFORE INSERT ON public.messages
    FOR EACH ROW EXECUTE FUNCTION public.set_message_expiry();

-- Either participant may purge already-expired rows (client does this on chat open).
DROP POLICY IF EXISTS "Participants purge expired messages" ON public.messages;
CREATE POLICY "Participants purge expired messages" ON public.messages
    FOR DELETE TO authenticated
    USING ((sender_id = (select auth.uid()) OR receiver_id = (select auth.uid()))
           AND expires_at IS NOT NULL AND expires_at < now());

CREATE OR REPLACE FUNCTION public.purge_expired_messages()
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    DELETE FROM public.messages WHERE expires_at IS NOT NULL AND expires_at < now();
$$;

-- Server-side sweep when pg_cron is available (already used by this project's maintenance jobs).
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
        PERFORM cron.unschedule('purge-expired-messages');
    END IF;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
        PERFORM cron.schedule('purge-expired-messages', '*/15 * * * *', 'SELECT public.purge_expired_messages()');
    END IF;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;
