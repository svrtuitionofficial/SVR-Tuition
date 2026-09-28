-- Monthly report cards: send history (email by the server / cron, WhatsApp marked from the app).
-- Doubles as the idempotency record: the monthly cron never emails the same student + month twice.
-- Idempotent. Apply via Supabase SQL Editor.

CREATE TABLE IF NOT EXISTS public.report_card_sends (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    month SMALLINT NOT NULL CHECK (month BETWEEN 1 AND 12),
    year SMALLINT NOT NULL CHECK (year BETWEEN 2020 AND 2100),
    channel TEXT NOT NULL CHECK (channel IN ('email', 'whatsapp')),
    status TEXT NOT NULL DEFAULT 'sent' CHECK (status IN ('sent', 'failed', 'skipped')),
    recipient TEXT CHECK (recipient IS NULL OR length(recipient) <= 1000),
    error TEXT CHECK (error IS NULL OR length(error) <= 1000),
    sent_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL, -- NULL = monthly cron
    sent_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_report_card_sends_period ON public.report_card_sends(year, month, channel, status);
CREATE INDEX IF NOT EXISTS idx_report_card_sends_student ON public.report_card_sends(student_id, year, month);

ALTER TABLE public.report_card_sends ENABLE ROW LEVEL SECURITY;

-- Admin: everything. Tutors: students of their batches. Students / parents: their own history.
DROP POLICY IF EXISTS "View report card sends" ON public.report_card_sends;
CREATE POLICY "View report card sends" ON public.report_card_sends
    FOR SELECT USING (
        public.get_auth_role() = 'admin'
        OR student_id = (select auth.uid())
        OR EXISTS (SELECT 1 FROM public.parent_student ps WHERE ps.student_id = report_card_sends.student_id AND ps.parent_id = (select auth.uid()))
        OR (public.get_auth_role() = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = report_card_sends.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
        ))
    );

-- The app records WhatsApp hand-offs itself; email rows are written by the server (service role) only.
DROP POLICY IF EXISTS "Staff record WhatsApp report cards" ON public.report_card_sends;
CREATE POLICY "Staff record WhatsApp report cards" ON public.report_card_sends
    FOR INSERT WITH CHECK (
        channel = 'whatsapp'
        AND status = 'sent'
        AND sent_by = (select auth.uid())
        AND (
            public.get_auth_role() = 'admin'
            OR (public.get_auth_role() = 'tutor' AND EXISTS (
                SELECT 1 FROM public.enrollments e
                JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
                WHERE e.student_id = report_card_sends.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
            ))
        )
    );

DROP POLICY IF EXISTS "Admin manages report card sends" ON public.report_card_sends;
CREATE POLICY "Admin manages report card sends" ON public.report_card_sends
    FOR DELETE USING (public.get_auth_role() = 'admin');

NOTIFY pgrst, 'reload schema';
