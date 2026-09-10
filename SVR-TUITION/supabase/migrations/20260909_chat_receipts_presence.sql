-- ==============================================================================
-- Migration: Chat delivery receipts + tutor privacy toggles
-- Description: WhatsApp-style ticks (sent / delivered / read) and per-user
--              privacy switches for read receipts and online status.
--              Online presence itself uses Supabase Realtime Presence (no table).
-- ==============================================================================

-- Delivered = the receiver's device fetched the message (set by the receiver's client).
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS delivered_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_messages_undelivered
    ON public.messages (receiver_id, sender_id)
    WHERE delivered_at IS NULL;

-- Privacy toggles (tutor UI; default on for everyone so existing behaviour is unchanged).
ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS show_read_receipts BOOLEAN NOT NULL DEFAULT true,
    ADD COLUMN IF NOT EXISTS show_online_status BOOLEAN NOT NULL DEFAULT true;

-- Receiver may already update own messages ("Users can update own messages" policy covers
-- receiver_id = auth.uid()), so delivered_at needs no new policy.
