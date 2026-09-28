-- Announcement history + fee totals. Idempotent. Apply via Supabase SQL Editor.
-- The app and /api/notifications/send work before this is applied (history and the totals shortcut stay off).

-- 1. Announcements sent from the composer (admin: anyone, tutor: own batches / students). One row per send;
--    the per-recipient rows stay in public.notifications. Written by the API only (service role).
CREATE TABLE IF NOT EXISTS public.announcements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sender_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    sender_name TEXT,
    sender_role TEXT,
    title TEXT NOT NULL CHECK (length(title) <= 200),
    message TEXT NOT NULL CHECK (length(message) <= 2000),
    -- Targets as sent: 'all' | 'role:<role>' | 'batch:<id>' | 'student:<id>' | 'family:<studentId>'
    recipients TEXT[] NOT NULL DEFAULT '{}',
    audience_label TEXT,
    type TEXT NOT NULL DEFAULT 'announcement',
    priority TEXT NOT NULL DEFAULT 'normal',
    include_parents BOOLEAN NOT NULL DEFAULT false,
    emailed BOOLEAN NOT NULL DEFAULT false,
    recipient_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_announcements_created ON public.announcements(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_announcements_sender ON public.announcements(sender_id, created_at DESC);

ALTER TABLE public.announcements ENABLE ROW LEVEL SECURITY;

-- Admin reads every announcement, a tutor their own. No client writes.
DROP POLICY IF EXISTS "View announcements" ON public.announcements;
CREATE POLICY "View announcements" ON public.announcements
    FOR SELECT TO authenticated
    USING ((select public.get_auth_role()) = 'admin' OR sender_id = (select auth.uid()));

REVOKE ALL ON public.announcements FROM anon, authenticated;
GRANT SELECT ON public.announcements TO authenticated;

-- 2. Fee totals per status for the admin dashboards, so the phone does not download every payment to add them up.
--    Dates filter on created_at (IST days, both inclusive); NULL = no bound. Amounts are paise, as stored.
CREATE OR REPLACE FUNCTION public.payment_totals(p_from DATE DEFAULT NULL, p_to DATE DEFAULT NULL)
RETURNS TABLE(status TEXT, count BIGINT, amount NUMERIC)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT p.status::text, count(*)::bigint, COALESCE(sum(p.amount), 0)::numeric
    FROM public.payments p
    WHERE public.get_auth_role() = 'admin'
      AND (p_from IS NULL OR p.created_at >= (p_from::timestamp AT TIME ZONE 'Asia/Kolkata'))
      AND (p_to IS NULL OR p.created_at < ((p_to + 1)::timestamp AT TIME ZONE 'Asia/Kolkata'))
    GROUP BY p.status;
$$;

REVOKE ALL ON FUNCTION public.payment_totals(DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.payment_totals(DATE, DATE) TO authenticated;

-- 3. Leave approvals queue pages by status in leave-date order (pending: soonest first). Skipped until
--    20260929_leave_requests.sql has been applied.
DO $$
BEGIN
    IF to_regclass('public.leave_requests') IS NOT NULL THEN
        EXECUTE 'CREATE INDEX IF NOT EXISTS idx_leave_requests_status_start ON public.leave_requests(status, start_date, id)';
    END IF;
END $$;

NOTIFY pgrst, 'reload schema';
