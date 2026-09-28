-- Cross-instance API rate limits + cron run locks + cron idempotency markers.
-- Used only by the Next.js server with the service-role key (src/lib/rate-limit.ts dbRateLimit, src/lib/cron.ts).
-- Every caller fails OPEN while this migration is not applied (42P01 / 42883 / PGRST202 / PGRST205), so it can
-- be applied at any time. Idempotent. Apply via Supabase SQL Editor.

-- ---------------------------------------------------------------------------
-- 1. Fixed-window counters: api_rate_limit_hit(key, window_seconds) -> hits in the current window
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.api_rate_limits (
    key TEXT NOT NULL CHECK (length(key) <= 200),
    window_start TIMESTAMPTZ NOT NULL,
    count INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (key, window_start)
);
CREATE INDEX IF NOT EXISTS idx_api_rate_limits_window ON public.api_rate_limits(window_start);

ALTER TABLE public.api_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.api_rate_limits FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.api_rate_limit_hit(p_key TEXT, p_window_seconds INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_window TIMESTAMPTZ;
    v_count INTEGER;
BEGIN
    IF p_key IS NULL OR p_window_seconds IS NULL OR p_window_seconds < 1 OR p_window_seconds > 86400 THEN
        RAISE EXCEPTION 'invalid rate limit arguments' USING ERRCODE = '22023';
    END IF;
    v_window := to_timestamp(floor(extract(epoch FROM now()) / p_window_seconds) * p_window_seconds);

    INSERT INTO public.api_rate_limits AS r (key, window_start, count)
    VALUES (left(p_key, 200), v_window, 1)
    ON CONFLICT (key, window_start) DO UPDATE SET count = r.count + 1
    RETURNING r.count INTO v_count;

    -- Opportunistic cleanup (~1 call in 200): expired windows never need a scheduled job.
    IF random() < 0.005 THEN
        DELETE FROM public.api_rate_limits WHERE window_start < now() - interval '2 days';
    END IF;

    RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.api_rate_limit_hit(TEXT, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.api_rate_limit_hit(TEXT, INTEGER) TO service_role;

-- ---------------------------------------------------------------------------
-- 2. Cron run locks: one live run per (job, period); a crashed run's lock expires after its TTL.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cron_runs (
    job TEXT NOT NULL,
    period TEXT NOT NULL,
    locked_until TIMESTAMPTZ,
    started_at TIMESTAMPTZ,
    finished_at TIMESTAMPTZ,
    runs INTEGER NOT NULL DEFAULT 0,
    summary JSONB,
    PRIMARY KEY (job, period)
);

ALTER TABLE public.cron_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cron_runs FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.cron_try_lock(p_job TEXT, p_period TEXT, p_ttl_seconds INTEGER)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_ok BOOLEAN;
BEGIN
    INSERT INTO public.cron_runs AS c (job, period, locked_until, started_at, runs)
    VALUES (p_job, p_period, now() + make_interval(secs => greatest(p_ttl_seconds, 1)), now(), 1)
    ON CONFLICT (job, period) DO UPDATE
        SET locked_until = EXCLUDED.locked_until, started_at = now(), runs = c.runs + 1
        WHERE c.locked_until IS NULL OR c.locked_until < now()
    RETURNING true INTO v_ok;
    RETURN coalesce(v_ok, false);
END;
$$;

CREATE OR REPLACE FUNCTION public.cron_unlock(p_job TEXT, p_period TEXT, p_summary JSONB)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    UPDATE public.cron_runs
    SET locked_until = NULL, finished_at = now(), summary = p_summary
    WHERE job = p_job AND period = p_period;
$$;

REVOKE ALL ON FUNCTION public.cron_try_lock(TEXT, TEXT, INTEGER) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cron_unlock(TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cron_try_lock(TEXT, TEXT, INTEGER) TO service_role;
GRANT EXECUTE ON FUNCTION public.cron_unlock(TEXT, TEXT, JSONB) TO service_role;

-- ---------------------------------------------------------------------------
-- 3. Idempotency markers for jobs without their own sent-log (daily reminders, fee dunning, weekly digest,
--    fallback fee reminders, late-arrival alerts). A row is claimed (INSERT … ON CONFLICT DO NOTHING) before the
--    send, so a retry or an overlapping run can never deliver the same item twice.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cron_sent_items (
    job TEXT NOT NULL,
    period TEXT NOT NULL,
    item_key TEXT NOT NULL,
    sent_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (job, period, item_key)
);
CREATE INDEX IF NOT EXISTS idx_cron_sent_items_sent_at ON public.cron_sent_items(sent_at);

ALTER TABLE public.cron_sent_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cron_sent_items FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.cron_sent_items TO service_role;
GRANT SELECT, INSERT, UPDATE ON public.cron_runs TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.api_rate_limits TO service_role;

-- Markers older than 60 days are never consulted again (periods are days or months).
CREATE OR REPLACE FUNCTION public.cron_prune_sent_items()
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    DELETE FROM public.cron_sent_items WHERE sent_at < now() - interval '60 days';
$$;
REVOKE ALL ON FUNCTION public.cron_prune_sent_items() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cron_prune_sent_items() TO service_role;

NOTIFY pgrst, 'reload schema';
