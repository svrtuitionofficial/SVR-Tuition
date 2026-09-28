-- Payment activity log (2026-09-28). Idempotent. Apply via Supabase SQL Editor (as postgres) after
-- 20260927_tutor_fee_approval.sql.
--
--  * public.payment_audit: one row per recorded / approved / rejected / edited / deleted / status-changed
--    payment, written only by an AFTER trigger on public.payments (SECURITY DEFINER). Admin-only SELECT;
--    nobody may insert, update or delete rows directly, so the log cannot be rewritten from a client.
--  * actor_id = auth.uid() of the writer (NULL for the service role / SQL editor), actor_role =
--    get_auth_role() at the time of the change.
--  * Best effort by design: an audit failure raises a WARNING and never blocks the fee write itself.
--  * Existing payments are backfilled once (recorded + approved/rejected) so the admin log does not go
--    blank the moment this is applied. Edits and deletions are only known from here on.
--  * No foreign keys on purpose: audit rows must outlive the payment (deleted) and the profiles involved.

-- 1. Table ---------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.payment_audit (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id     uuid,
    student_id     uuid,
    actor_id       uuid,
    actor_role     text,
    action         text NOT NULL CHECK (action IN ('recorded', 'approved', 'rejected', 'edited', 'deleted', 'status_changed')),
    old_status     text,
    new_status     text,
    amount         int,
    old_amount     int,
    payment_method text,
    month          int,
    year           int,
    created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_payment_audit_created_at ON public.payment_audit (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_payment_audit_payment_id ON public.payment_audit (payment_id);

-- 2. Access: admins read, nobody writes directly (the trigger writes as the function owner) -------------
ALTER TABLE public.payment_audit ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins can view payment audit" ON public.payment_audit;
CREATE POLICY "Admins can view payment audit" ON public.payment_audit
    FOR SELECT TO authenticated
    USING (public.get_auth_role() = 'admin');

REVOKE ALL ON public.payment_audit FROM anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.payment_audit FROM authenticated, service_role;
GRANT SELECT ON public.payment_audit TO authenticated;

-- 3. Trigger -------------------------------------------------------------------------------------------
-- Rows are read through jsonb so a column that an older database lacks (proof_url, ...) can never make
-- the trigger, and with it every payment write, fail.
CREATE OR REPLACE FUNCTION public.log_payment_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_old    jsonb := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
    v_new    jsonb := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
    v_row    jsonb;
    v_action text;
BEGIN
    v_row := COALESCE(v_new, v_old);

    IF TG_OP = 'INSERT' THEN
        v_action := 'recorded';
    ELSIF TG_OP = 'DELETE' THEN
        v_action := 'deleted';
    ELSIF v_new -> 'status' IS DISTINCT FROM v_old -> 'status' THEN
        v_action := CASE
            WHEN v_old ->> 'status' = 'pending' AND v_new ->> 'status' = 'paid'   THEN 'approved'
            WHEN v_old ->> 'status' = 'pending' AND v_new ->> 'status' = 'failed' THEN 'rejected'
            ELSE 'status_changed'
        END;
    ELSIF EXISTS (
        SELECT 1
        FROM unnest(ARRAY['amount', 'payment_method', 'month', 'year', 'proof_url', 'transaction_id', 'student_id']) AS k
        WHERE v_new -> k IS DISTINCT FROM v_old -> k
    ) THEN
        v_action := 'edited';
    ELSE
        RETURN NULL; -- no-op for the log (notes / description / updated_at only)
    END IF;

    BEGIN
        INSERT INTO public.payment_audit (
            payment_id, student_id, actor_id, actor_role, action, old_status, new_status,
            amount, old_amount, payment_method, month, year
        ) VALUES (
            (v_row ->> 'id')::uuid,
            (v_row ->> 'student_id')::uuid,
            auth.uid(),
            public.get_auth_role()::text,
            v_action,
            v_old ->> 'status',
            v_new ->> 'status',
            (v_row ->> 'amount')::int,
            CASE WHEN TG_OP = 'UPDATE' AND v_new -> 'amount' IS DISTINCT FROM v_old -> 'amount' THEN (v_old ->> 'amount')::int END,
            v_row ->> 'payment_method',
            (v_row ->> 'month')::int,
            (v_row ->> 'year')::int
        );
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'payment_audit not written for payment %: %', v_row ->> 'id', SQLERRM;
    END;

    RETURN NULL;
END;
$$;

ALTER FUNCTION public.log_payment_audit() OWNER TO postgres;

DROP TRIGGER IF EXISTS log_payment_audit ON public.payments;
CREATE TRIGGER log_payment_audit
    AFTER INSERT OR UPDATE OR DELETE ON public.payments
    FOR EACH ROW EXECUTE FUNCTION public.log_payment_audit();

-- 4. One-time backfill (re-runs insert nothing new) ------------------------------------------------------
-- Same derivation the app uses before this migration: recorded by paid_by at created_at; approved /
-- rejected by verified_by at verified_at, skipped when the recorder verified it in the same breath (admin
-- recording a paid fee) so one action does not show twice.
INSERT INTO public.payment_audit (payment_id, student_id, actor_id, actor_role, action, new_status, amount, payment_method, month, year, created_at)
SELECT p.id, p.student_id, p.paid_by, pr.role::text, 'recorded', p.status::text, p.amount, p.payment_method, p.month, p.year, p.created_at
FROM public.payments p
LEFT JOIN public.profiles pr ON pr.id = p.paid_by
WHERE NOT EXISTS (SELECT 1 FROM public.payment_audit a WHERE a.payment_id = p.id AND a.action = 'recorded');

INSERT INTO public.payment_audit (payment_id, student_id, actor_id, actor_role, action, old_status, new_status, amount, payment_method, month, year, created_at)
SELECT p.id, p.student_id, p.verified_by, pr.role::text,
       CASE WHEN p.status::text = 'failed' THEN 'rejected' ELSE 'approved' END,
       'pending', p.status::text, p.amount, p.payment_method, p.month, p.year, p.verified_at
FROM public.payments p
LEFT JOIN public.profiles pr ON pr.id = p.verified_by
WHERE p.verified_at IS NOT NULL
  AND p.status::text IN ('paid', 'failed')
  AND NOT (p.verified_by IS NOT DISTINCT FROM p.paid_by AND p.verified_at <= p.created_at + interval '1 minute')
  AND NOT EXISTS (SELECT 1 FROM public.payment_audit a WHERE a.payment_id = p.id AND a.action IN ('approved', 'rejected'));

-- Verify:
--   SELECT action, count(*) FROM public.payment_audit GROUP BY 1;
--   -- as an admin JWT: rows visible; as tutor/student/parent: 0 rows; any INSERT from a client: permission denied.
-- Rollback:
--   DROP TRIGGER IF EXISTS log_payment_audit ON public.payments;
--   DROP FUNCTION IF EXISTS public.log_payment_audit();
--   DROP TABLE IF EXISTS public.payment_audit;
