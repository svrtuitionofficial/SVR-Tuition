-- v4.0 Ops: admissions CRM, messaging hub (templates, scheduled messages, automatic triggers, delivery log,
-- WhatsApp queue) and live classes. Idempotent: safe to run more than once. Apply via the Supabase SQL Editor.
--
-- The runner /api/cron/scheduled-messages (GitHub Actions, every 15 minutes) sends due scheduled messages,
-- evaluates the automatic triggers, reminds students 10 minutes before a scheduled live class and reminds
-- the assigned admin of due lead follow-ups. Event triggers (absent / marks entered / homework missed) are
-- NOT database triggers: the runner scans recent rows (attendance saved today, marks of the last day, homework
-- due yesterday) and records every item it sent in public.cron_sent_items (20260930_api_rate_limits.sql), so
-- each student is messaged once per event however often the runner runs.

-- =====================================================================================================
-- 1. Admissions CRM
-- =====================================================================================================
CREATE TABLE IF NOT EXISTS public.leads (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
    phone TEXT CHECK (phone IS NULL OR length(phone) <= 20),
    parent_name TEXT CHECK (parent_name IS NULL OR length(parent_name) <= 120),
    parent_phone TEXT CHECK (parent_phone IS NULL OR length(parent_phone) <= 20),
    email TEXT CHECK (email IS NULL OR length(email) <= 200),
    standard TEXT CHECK (standard IS NULL OR length(standard) <= 40),
    board TEXT CHECK (board IS NULL OR length(board) <= 40),
    subjects TEXT[] NOT NULL DEFAULT '{}',
    area TEXT CHECK (area IS NULL OR length(area) <= 120),
    source TEXT NOT NULL DEFAULT 'walk_in' CHECK (source IN ('walk_in', 'website', 'referral', 'phone', 'social', 'other')),
    referral_code TEXT CHECK (referral_code IS NULL OR length(referral_code) <= 40),
    status TEXT NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'contacted', 'demo_scheduled', 'demo_done', 'joined', 'lost')),
    lost_reason TEXT CHECK (lost_reason IS NULL OR length(lost_reason) <= 300),
    assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    next_follow_up_at TIMESTAMPTZ,
    follow_up_notified_at TIMESTAMPTZ,
    demo_at TIMESTAMPTZ,
    demo_batch_id UUID REFERENCES public.batches(id) ON DELETE SET NULL,
    notes TEXT CHECK (notes IS NULL OR length(notes) <= 2000),
    converted_student_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    converted_at TIMESTAMPTZ,
    status_changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_leads_status_created ON public.leads(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_leads_follow_up ON public.leads(next_follow_up_at) WHERE status NOT IN ('joined', 'lost');
CREATE INDEX IF NOT EXISTS idx_leads_parent_phone ON public.leads(parent_phone);

-- Stage bookkeeping: when the status moved (pipeline age) and when the lead joined (days to convert).
CREATE OR REPLACE FUNCTION public.leads_touch()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    IF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
        NEW.status_changed_at := now();
    END IF;
    IF NEW.status = 'joined' AND NEW.converted_at IS NULL THEN
        NEW.converted_at := now();
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS leads_touch ON public.leads;
CREATE TRIGGER leads_touch BEFORE INSERT OR UPDATE ON public.leads FOR EACH ROW EXECUTE FUNCTION public.leads_touch();

CREATE TABLE IF NOT EXISTS public.lead_activities (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    lead_id UUID NOT NULL REFERENCES public.leads(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('created', 'call', 'whatsapp', 'note', 'status', 'demo', 'follow_up', 'converted')),
    note TEXT CHECK (note IS NULL OR length(note) <= 1000),
    from_status TEXT,
    to_status TEXT,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_lead_activities_lead ON public.lead_activities(lead_id, created_at DESC);

ALTER TABLE public.leads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lead_activities ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins manage leads" ON public.leads;
CREATE POLICY "Admins manage leads" ON public.leads
    FOR ALL USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');

DROP POLICY IF EXISTS "Admins manage lead activities" ON public.lead_activities;
CREATE POLICY "Admins manage lead activities" ON public.lead_activities
    FOR ALL USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');

REVOKE ALL ON public.leads, public.lead_activities FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.leads, public.lead_activities TO authenticated;

-- =====================================================================================================
-- 2. Messaging hub
-- =====================================================================================================
-- Placeholders: {student} {parent} {batch} {date} {amount} {month} {tutor}
CREATE TABLE IF NOT EXISTS public.message_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
    title TEXT NOT NULL DEFAULT '' CHECK (length(title) <= 100),
    body TEXT NOT NULL CHECK (length(body) BETWEEN 1 AND 1000),
    category TEXT NOT NULL DEFAULT 'general' CHECK (category IN ('attendance', 'fees', 'academic', 'events', 'greetings', 'general')),
    channels TEXT[] NOT NULL DEFAULT '{inapp,push}',
    is_system BOOLEAN NOT NULL DEFAULT false,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_message_templates_name ON public.message_templates(lower(name));

-- One row per send (composer, schedule, or an automatic trigger run). Written by the API / runner only.
CREATE TABLE IF NOT EXISTS public.scheduled_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    sender_name TEXT,
    sender_role TEXT,
    title TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
    body TEXT NOT NULL CHECK (length(body) BETWEEN 1 AND 1000),
    template_id UUID REFERENCES public.message_templates(id) ON DELETE SET NULL,
    category TEXT NOT NULL DEFAULT 'general',
    -- { "all": bool, "batchIds": [uuid], "studentIds": [uuid] }
    audience JSONB NOT NULL DEFAULT '{}'::jsonb,
    audience_label TEXT,
    send_to TEXT NOT NULL DEFAULT 'parents' CHECK (send_to IN ('students', 'parents', 'both')),
    channels TEXT[] NOT NULL DEFAULT '{inapp,push}',
    send_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    repeat TEXT NOT NULL DEFAULT 'none' CHECK (repeat IN ('none', 'daily', 'weekly')),
    status TEXT NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled', 'sending', 'sent', 'failed', 'cancelled')),
    source TEXT NOT NULL DEFAULT 'compose',
    run_count INTEGER NOT NULL DEFAULT 0,
    last_run_at TIMESTAMPTZ,
    locked_at TIMESTAMPTZ,
    stats JSONB NOT NULL DEFAULT '{}'::jsonb,
    error TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_scheduled_messages_due ON public.scheduled_messages(status, send_at);
CREATE INDEX IF NOT EXISTS idx_scheduled_messages_owner ON public.scheduled_messages(created_by, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_scheduled_messages_created ON public.scheduled_messages(created_at DESC);

-- One row per personalised message per run. Inserted before anything is sent, so a retried run skips
-- recipients that already have a row (idempotent). wa_status drives the WhatsApp queue.
CREATE TABLE IF NOT EXISTS public.message_deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    message_id UUID NOT NULL REFERENCES public.scheduled_messages(id) ON DELETE CASCADE,
    run_no INTEGER NOT NULL DEFAULT 1,
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    student_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    recipient_name TEXT,
    recipient_role TEXT,
    phone TEXT,
    email TEXT,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    notification_id UUID,
    push_status TEXT CHECK (push_status IN ('pending', 'sent', 'failed', 'suppressed', 'skipped')),
    email_status TEXT CHECK (email_status IN ('pending', 'sending', 'sent', 'failed', 'skipped')),
    wa_status TEXT CHECK (wa_status IN ('pending', 'sent', 'skipped')),
    wa_sent_at TIMESTAMPTZ,
    wa_sent_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_message_deliveries_message ON public.message_deliveries(message_id, run_no);
CREATE INDEX IF NOT EXISTS idx_message_deliveries_wa ON public.message_deliveries(created_at) WHERE wa_status = 'pending';
CREATE INDEX IF NOT EXISTS idx_message_deliveries_email ON public.message_deliveries(created_at) WHERE email_status = 'pending';

-- Automatic messages per event. Admin settings.
CREATE TABLE IF NOT EXISTS public.message_triggers (
    event TEXT PRIMARY KEY CHECK (event IN ('absent', 'fee_due', 'marks_entered', 'birthday', 'homework_missed')),
    enabled BOOLEAN NOT NULL DEFAULT false,
    template_id UUID REFERENCES public.message_templates(id) ON DELETE SET NULL,
    channels TEXT[] NOT NULL DEFAULT '{inapp,push}',
    send_to TEXT NOT NULL DEFAULT 'parents' CHECK (send_to IN ('students', 'parents', 'both')),
    -- fee_due: { "day": 1..28 } (day of month, IST)
    config JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.message_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scheduled_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.message_deliveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.message_triggers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Staff read templates" ON public.message_templates;
CREATE POLICY "Staff read templates" ON public.message_templates
    FOR SELECT USING ((select public.get_auth_role()) IN ('admin', 'tutor'));
DROP POLICY IF EXISTS "Admins manage templates" ON public.message_templates;
CREATE POLICY "Admins manage templates" ON public.message_templates
    FOR ALL USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');

DROP POLICY IF EXISTS "View own or all messages" ON public.scheduled_messages;
CREATE POLICY "View own or all messages" ON public.scheduled_messages
    FOR SELECT USING ((select public.get_auth_role()) = 'admin' OR created_by = (select auth.uid()));

DROP POLICY IF EXISTS "View deliveries of visible messages" ON public.message_deliveries;
CREATE POLICY "View deliveries of visible messages" ON public.message_deliveries
    FOR SELECT USING (
        (select public.get_auth_role()) = 'admin'
        OR EXISTS (SELECT 1 FROM public.scheduled_messages m WHERE m.id = message_deliveries.message_id AND m.created_by = (select auth.uid()))
    );
-- WhatsApp queue: the sender (or an admin) marks a message as sent from the phone. Only the wa_* columns are writable.
DROP POLICY IF EXISTS "Mark WhatsApp deliveries" ON public.message_deliveries;
CREATE POLICY "Mark WhatsApp deliveries" ON public.message_deliveries
    FOR UPDATE USING (
        (select public.get_auth_role()) = 'admin'
        OR EXISTS (SELECT 1 FROM public.scheduled_messages m WHERE m.id = message_deliveries.message_id AND m.created_by = (select auth.uid()))
    );

DROP POLICY IF EXISTS "Admins manage triggers" ON public.message_triggers;
CREATE POLICY "Admins manage triggers" ON public.message_triggers
    FOR ALL USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');

REVOKE ALL ON public.message_templates, public.scheduled_messages, public.message_deliveries, public.message_triggers FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_templates TO authenticated;
GRANT SELECT ON public.scheduled_messages TO authenticated;
GRANT SELECT ON public.message_deliveries TO authenticated;
GRANT UPDATE (wa_status, wa_sent_at, wa_sent_by) ON public.message_deliveries TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.message_triggers TO authenticated;

-- Default templates (kept if the admin edits them; re-running does not duplicate).
INSERT INTO public.message_templates (name, title, body, category, channels, is_system) VALUES
    ('Absent today', 'Absent today', 'Dear {parent}, {student} was absent from {batch} today ({date}). Please let us know if everything is okay. - SVR Tuition', 'attendance', '{inapp,push,whatsapp_queue}', true),
    ('Fee due', 'Fee reminder', 'Dear {parent}, the tuition fee of {amount} for {month} for {student} is due. Kindly pay at the earliest. Please ignore if already paid. - SVR Tuition', 'fees', '{inapp,push,email,whatsapp_queue}', true),
    ('Marks entered', 'Marks updated', 'Dear {parent}, {student}''s marks for {batch} have been updated. Open the SVR Tuition app to see the result. - SVR Tuition', 'academic', '{inapp,push}', true),
    ('Homework missed', 'Homework not submitted', 'Dear {parent}, {student} did not submit the homework due on {date} for {batch}. Please make sure it is completed. - SVR Tuition', 'academic', '{inapp,push}', true),
    ('Exam tomorrow', 'Exam tomorrow', 'Reminder: {student} has an exam tomorrow in {batch}. Revise well and come on time! - {tutor}', 'academic', '{inapp,push}', true),
    ('Holiday notice', 'Holiday notice', 'Dear {parent}, SVR Tuition will remain closed on {date}. Classes for {batch} resume on the next working day.', 'events', '{inapp,push,email}', true),
    ('Parent-teacher meeting', 'Parent-teacher meeting', 'Dear {parent}, a parent-teacher meeting for {batch} is scheduled on {date}. We look forward to discussing {student}''s progress with you.', 'events', '{inapp,push,email,whatsapp_queue}', true),
    ('Birthday wish', 'Happy birthday!', 'Happy Birthday, {student}! Wishing you a wonderful year ahead full of learning and success. - Team SVR Tuition', 'greetings', '{inapp,push}', true)
ON CONFLICT ((lower(name))) DO NOTHING;

INSERT INTO public.message_triggers (event, enabled, template_id, channels, send_to, config)
SELECT e.event, false, t.id, t.channels, e.send_to, e.config
FROM (VALUES
    ('absent', 'Absent today', 'parents', '{}'::jsonb),
    ('fee_due', 'Fee due', 'parents', '{"day": 10}'::jsonb),
    ('marks_entered', 'Marks entered', 'both', '{}'::jsonb),
    ('birthday', 'Birthday wish', 'both', '{}'::jsonb),
    ('homework_missed', 'Homework missed', 'parents', '{}'::jsonb)
) AS e(event, template_name, send_to, config)
LEFT JOIN public.message_templates t ON lower(t.name) = lower(e.template_name)
ON CONFLICT (event) DO NOTHING;

-- =====================================================================================================
-- 3. Live classes
-- =====================================================================================================
-- Per-batch default meeting link (Google Meet / Zoom / Jitsi), prefilled when the tutor starts a class.
CREATE TABLE IF NOT EXISTS public.batch_live_settings (
    batch_id UUID PRIMARY KEY REFERENCES public.batches(id) ON DELETE CASCADE,
    meeting_url TEXT NOT NULL CHECK (meeting_url ~ '^https://[^\s]+$' AND length(meeting_url) <= 500),
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.batch_live_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins manage live settings" ON public.batch_live_settings;
CREATE POLICY "Admins manage live settings" ON public.batch_live_settings
    FOR ALL USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');
DROP POLICY IF EXISTS "Tutors manage own batch live settings" ON public.batch_live_settings;
CREATE POLICY "Tutors manage own batch live settings" ON public.batch_live_settings
    FOR ALL USING (public.is_tutor_of_batch(batch_id)) WITH CHECK (public.is_tutor_of_batch(batch_id));
DROP POLICY IF EXISTS "Members view live settings" ON public.batch_live_settings;
CREATE POLICY "Members view live settings" ON public.batch_live_settings
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM public.enrollments e WHERE e.batch_id = batch_live_settings.batch_id AND e.student_id = (select auth.uid()) AND e.is_active = true)
        OR public.is_parent_of_batch(batch_id)
    );
REVOKE ALL ON public.batch_live_settings FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.batch_live_settings TO authenticated;

-- 20260327_new_features.sql may or may not have applied (it referenced tables that never existed), so the
-- tables are created here when missing and extended when present.
CREATE TABLE IF NOT EXISTS public.live_classes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    tutor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    room_name TEXT NOT NULL DEFAULT gen_random_uuid()::text,
    started_at TIMESTAMPTZ,
    ended_at TIMESTAMPTZ,
    status TEXT DEFAULT 'live',
    created_at TIMESTAMPTZ DEFAULT now()
);
ALTER TABLE public.live_classes ADD COLUMN IF NOT EXISTS topic TEXT;
ALTER TABLE public.live_classes ADD COLUMN IF NOT EXISTS meeting_url TEXT;
ALTER TABLE public.live_classes ADD COLUMN IF NOT EXISTS scheduled_at TIMESTAMPTZ;
ALTER TABLE public.live_classes ADD COLUMN IF NOT EXISTS reminder_sent_at TIMESTAMPTZ;
ALTER TABLE public.live_classes ADD COLUMN IF NOT EXISTS attendance_marked_at TIMESTAMPTZ;
ALTER TABLE public.live_classes ALTER COLUMN room_name SET DEFAULT gen_random_uuid()::text;
ALTER TABLE public.live_classes ALTER COLUMN started_at DROP NOT NULL;
ALTER TABLE public.live_classes ALTER COLUMN status SET DEFAULT 'live';
ALTER TABLE public.live_classes DROP CONSTRAINT IF EXISTS live_classes_status_check;
ALTER TABLE public.live_classes ADD CONSTRAINT live_classes_status_check CHECK (status IN ('scheduled', 'live', 'active', 'ended', 'cancelled'));
ALTER TABLE public.live_classes DROP CONSTRAINT IF EXISTS live_classes_meeting_url_check;
ALTER TABLE public.live_classes ADD CONSTRAINT live_classes_meeting_url_check CHECK (meeting_url IS NULL OR (meeting_url ~ '^https://[^\s]+$' AND length(meeting_url) <= 500));
CREATE INDEX IF NOT EXISTS idx_live_classes_batch_status ON public.live_classes(batch_id, status);
CREATE INDEX IF NOT EXISTS idx_live_classes_scheduled ON public.live_classes(status, scheduled_at);

CREATE TABLE IF NOT EXISTS public.live_class_attendance (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    live_class_id UUID NOT NULL REFERENCES public.live_classes(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    left_at TIMESTAMPTZ,
    UNIQUE (live_class_id, student_id, joined_at)
);
CREATE INDEX IF NOT EXISTS idx_live_attendance_class ON public.live_class_attendance(live_class_id);
CREATE INDEX IF NOT EXISTS idx_live_attendance_student ON public.live_class_attendance(student_id);

ALTER TABLE public.live_classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_attendance ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Tutors can manage their live classes" ON public.live_classes;
DROP POLICY IF EXISTS "Students can view live classes for their batches" ON public.live_classes;
DROP POLICY IF EXISTS "Admins can view all live classes" ON public.live_classes;
DROP POLICY IF EXISTS "Admins manage live classes" ON public.live_classes;
CREATE POLICY "Admins manage live classes" ON public.live_classes
    FOR ALL USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');
DROP POLICY IF EXISTS "Tutors manage batch live classes" ON public.live_classes;
CREATE POLICY "Tutors manage batch live classes" ON public.live_classes
    FOR ALL USING (public.is_tutor_of_batch(batch_id)) WITH CHECK (public.is_tutor_of_batch(batch_id));
DROP POLICY IF EXISTS "Members view batch live classes" ON public.live_classes;
CREATE POLICY "Members view batch live classes" ON public.live_classes
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM public.enrollments e WHERE e.batch_id = live_classes.batch_id AND e.student_id = (select auth.uid()) AND e.is_active = true)
        OR public.is_parent_of_batch(batch_id)
    );

DROP POLICY IF EXISTS "Students can log their own attendance" ON public.live_class_attendance;
DROP POLICY IF EXISTS "Students can view their own attendance" ON public.live_class_attendance;
DROP POLICY IF EXISTS "Tutors can view attendance for their classes" ON public.live_class_attendance;
DROP POLICY IF EXISTS "Students record own live join" ON public.live_class_attendance;
CREATE POLICY "Students record own live join" ON public.live_class_attendance
    FOR INSERT WITH CHECK (
        student_id = (select auth.uid()) AND EXISTS (
            SELECT 1 FROM public.live_classes lc
            JOIN public.enrollments e ON e.batch_id = lc.batch_id AND e.student_id = (select auth.uid()) AND e.is_active = true
            WHERE lc.id = live_class_attendance.live_class_id AND lc.status IN ('live', 'active')
        )
    );
DROP POLICY IF EXISTS "View live joins" ON public.live_class_attendance;
CREATE POLICY "View live joins" ON public.live_class_attendance
    FOR SELECT USING (
        student_id = (select auth.uid())
        OR (select public.get_auth_role()) = 'admin'
        OR public.is_parent_of(student_id)
        OR EXISTS (SELECT 1 FROM public.live_classes lc WHERE lc.id = live_class_attendance.live_class_id AND public.is_tutor_of_batch(lc.batch_id))
    );

REVOKE ALL ON public.live_classes, public.live_class_attendance FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.live_classes TO authenticated;
GRANT SELECT, INSERT ON public.live_class_attendance TO authenticated;

-- Whiteboard snapshots go to batch materials, tagged with the class they were taken in.
DO $$
BEGIN
    IF to_regclass('public.batch_materials') IS NOT NULL THEN
        EXECUTE 'ALTER TABLE public.batch_materials ADD COLUMN IF NOT EXISTS live_class_id UUID REFERENCES public.live_classes(id) ON DELETE SET NULL';
        EXECUTE 'CREATE INDEX IF NOT EXISTS idx_batch_materials_live_class ON public.batch_materials(live_class_id) WHERE live_class_id IS NOT NULL';
    END IF;
END $$;

-- "Live now" reaches open apps instantly (RLS still applies to realtime).
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
       AND NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'live_classes') THEN
        EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.live_classes';
    END IF;
END $$;

NOTIFY pgrst, 'reload schema';
