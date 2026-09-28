-- ==============================================================================
-- Migration: Chat reply-to (quoted replies)
-- Description: A message may quote an earlier message in the same 1:1 thread.
--              ON DELETE SET NULL: hard-deleting the original keeps the reply
--              (clients render "Original message not loaded"). /api/chat checks
--              the target belongs to the same two participants.
--              Idempotent; /api/chat retries without the column until applied.
-- ==============================================================================

ALTER TABLE public.messages
    ADD COLUMN IF NOT EXISTS reply_to_id UUID REFERENCES public.messages(id) ON DELETE SET NULL;

-- Serves the ON DELETE SET NULL lookup; most rows are not replies, so keep it partial.
CREATE INDEX IF NOT EXISTS idx_messages_reply_to_id
    ON public.messages (reply_to_id)
    WHERE reply_to_id IS NOT NULL;

-- Make PostgREST see the new column without a restart.
NOTIFY pgrst, 'reload schema';
