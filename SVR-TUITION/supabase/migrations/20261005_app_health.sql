-- App health: errors and crashes from every app install reach the admin's System Health screen.
-- The app calls report_app_error() (security definer) — nobody inserts into the table directly.
-- Identical errors (same fingerprint) fold into one open row with an occurrence count.
-- Idempotent. Apply via Supabase SQL Editor.

CREATE TABLE IF NOT EXISTS public.app_error_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    fingerprint TEXT NOT NULL CHECK (length(fingerprint) BETWEEN 1 AND 64),
    kind TEXT NOT NULL DEFAULT 'error' CHECK (kind IN ('crash', 'error', 'api', 'freeze', 'report')),
    message TEXT NOT NULL CHECK (length(message) <= 2000),
    stack TEXT CHECK (stack IS NULL OR length(stack) <= 8000),
    route TEXT CHECK (route IS NULL OR length(route) <= 300),
    context JSONB NOT NULL DEFAULT '{}'::jsonb,
    app_version TEXT CHECK (app_version IS NULL OR length(app_version) <= 40),
    platform TEXT CHECK (platform IS NULL OR length(platform) <= 40),
    device TEXT CHECK (device IS NULL OR length(device) <= 120),
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    user_role TEXT,
    occurrences INTEGER NOT NULL DEFAULT 1,
    users_affected INTEGER NOT NULL DEFAULT 1,
    first_seen TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen TIMESTAMPTZ NOT NULL DEFAULT now(),
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'ignored')),
    resolved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ,
    note TEXT CHECK (note IS NULL OR length(note) <= 1000)
);

-- One open row per fingerprint (the upsert target); resolved rows are history.
CREATE UNIQUE INDEX IF NOT EXISTS app_error_reports_open_fingerprint ON public.app_error_reports(fingerprint) WHERE status = 'open';
CREATE INDEX IF NOT EXISTS app_error_reports_status_seen ON public.app_error_reports(status, last_seen DESC);
CREATE INDEX IF NOT EXISTS app_error_reports_user_first_seen ON public.app_error_reports(user_id, first_seen DESC);

ALTER TABLE public.app_error_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins read app errors" ON public.app_error_reports;
CREATE POLICY "Admins read app errors" ON public.app_error_reports
    FOR SELECT USING (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Admins triage app errors" ON public.app_error_reports;
CREATE POLICY "Admins triage app errors" ON public.app_error_reports
    FOR UPDATE USING (public.get_auth_role() = 'admin') WITH CHECK (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Admins delete app errors" ON public.app_error_reports;
CREATE POLICY "Admins delete app errors" ON public.app_error_reports
    FOR DELETE USING (public.get_auth_role() = 'admin');

-- Any signed-in user reports through this function. A user can open at most 60 new rows a day
-- (repeats of a known error only bump its counter), so a broken or hostile client cannot flood the table.
CREATE OR REPLACE FUNCTION public.report_app_error(
    p_fingerprint TEXT,
    p_kind TEXT,
    p_message TEXT,
    p_stack TEXT DEFAULT NULL,
    p_route TEXT DEFAULT NULL,
    p_context JSONB DEFAULT '{}'::jsonb,
    p_app_version TEXT DEFAULT NULL,
    p_platform TEXT DEFAULT NULL,
    p_device TEXT DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    uid UUID := auth.uid();
    kind TEXT := CASE WHEN p_kind IN ('crash', 'error', 'api', 'freeze', 'report') THEN p_kind ELSE 'error' END;
    fp TEXT := left(coalesce(nullif(trim(p_fingerprint), ''), md5(coalesce(p_message, ''))), 64);
    existing UUID;
BEGIN
    IF uid IS NULL THEN
        RETURN;
    END IF;

    SELECT id INTO existing FROM public.app_error_reports WHERE fingerprint = fp AND status = 'open' LIMIT 1;
    IF existing IS NOT NULL THEN
        UPDATE public.app_error_reports
           SET occurrences = occurrences + 1,
               users_affected = users_affected + CASE WHEN user_id IS DISTINCT FROM uid THEN 1 ELSE 0 END,
               last_seen = now(),
               user_id = uid,
               user_role = public.get_auth_role(),
               route = coalesce(left(p_route, 300), route),
               app_version = coalesce(left(p_app_version, 40), app_version)
         WHERE id = existing;
        RETURN;
    END IF;

    IF (SELECT count(*) FROM public.app_error_reports WHERE user_id = uid AND first_seen > now() - interval '1 day') >= 60 THEN
        RETURN;
    END IF;

    INSERT INTO public.app_error_reports (fingerprint, kind, message, stack, route, context, app_version, platform, device, user_id, user_role)
    VALUES (
        fp,
        kind,
        left(coalesce(nullif(trim(p_message), ''), 'Unknown error'), 2000),
        left(p_stack, 8000),
        left(p_route, 300),
        CASE WHEN p_context IS NULL OR jsonb_typeof(p_context) <> 'object' OR length(p_context::text) > 4000 THEN '{}'::jsonb ELSE p_context END,
        left(p_app_version, 40),
        left(p_platform, 40),
        left(p_device, 120),
        uid,
        public.get_auth_role()
    )
    ON CONFLICT (fingerprint) WHERE status = 'open' DO UPDATE
        SET occurrences = public.app_error_reports.occurrences + 1, last_seen = now();
END;
$$;

REVOKE ALL ON FUNCTION public.report_app_error(TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, TEXT) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.report_app_error(TEXT, TEXT, TEXT, TEXT, TEXT, JSONB, TEXT, TEXT, TEXT) TO authenticated;

-- Admins read cron history on the Health screen (job, period, last run, summary).
DO $$
BEGIN
    IF to_regclass('public.cron_runs') IS NOT NULL THEN
        EXECUTE 'ALTER TABLE public.cron_runs ENABLE ROW LEVEL SECURITY';
        EXECUTE 'DROP POLICY IF EXISTS "Admins read cron runs" ON public.cron_runs';
        EXECUTE 'CREATE POLICY "Admins read cron runs" ON public.cron_runs FOR SELECT USING (public.get_auth_role() = ''admin'')';
    END IF;
END $$;

NOTIFY pgrst, 'reload schema';
