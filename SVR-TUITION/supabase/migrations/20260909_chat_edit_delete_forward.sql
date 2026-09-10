-- ==============================================================================
-- Migration: Chat message edit / delete-for-everyone / forward
-- Description: WhatsApp-style message actions. Deletes are soft (deleted_at) so both
--              sides render "This message was deleted"; edits stamp edited_at.
-- ==============================================================================

ALTER TABLE public.messages
    ADD COLUMN IF NOT EXISTS edited_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS forwarded BOOLEAN NOT NULL DEFAULT false;

-- Sender updates are already allowed by "Users can update own messages"
-- (sender_id = auth.uid() OR receiver_id = auth.uid()); no new policy needed.
