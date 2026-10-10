-- SVR Tuition v4.0 database update (2026-10-06)
-- Supabase Dashboard -> SQL Editor -> paste ALL of this -> Run. Safe to run more than once.
-- Includes the 2026-10-05 update (skip nothing; already-applied parts are no-ops).
-- Order matters: fees and ops before admin_control (its audit triggers attach to their tables).


-- ===================== 20261005_app_health.sql =====================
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
        EXECUTE 'GRANT SELECT ON public.cron_runs TO authenticated';
        EXECUTE 'ALTER TABLE public.cron_runs ENABLE ROW LEVEL SECURITY';
        EXECUTE 'DROP POLICY IF EXISTS "Admins read cron runs" ON public.cron_runs';
        EXECUTE 'CREATE POLICY "Admins read cron runs" ON public.cron_runs FOR SELECT USING (public.get_auth_role() = ''admin'')';
    END IF;
END $$;

NOTIFY pgrst, 'reload schema';


-- ===================== 20261005_backend_fixes.sql =====================
-- Backend fixes (2026-10-05). Idempotent. Apply via the Supabase SQL Editor (as postgres).
--
--  1. update_daily_analytics(): "today" is the IST day, not the server's UTC CURRENT_DATE (between 00:00 and
--     05:30 IST the row was written for yesterday and timestamps were bucketed by UTC day).
--  2. payments joins the supabase_realtime publication (live fee status in the apps).
--  3. payments.month must be 1..12 (NULL still allowed). NOT VALID: existing rows are not checked, new writes are.

-- 1. ----------------------------------------------------------------------------------------------------------
-- Re-created from 20260920_mobile_parity_fixes.sql:333; only the date handling changed.
CREATE OR REPLACE FUNCTION public.update_daily_analytics()
RETURNS void AS $$
DECLARE
    ist_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
    INSERT INTO analytics_daily (
        date,
        total_students,
        active_students,
        total_tutors,
        active_tutors,
        total_batches,
        active_batches,
        attendance_rate,
        payments_collected,
        payments_pending,
        new_enrollments,
        homework_submitted,
        tests_taken,
        messages_sent
    )
    SELECT
        ist_today,
        (SELECT COUNT(*) FROM profiles WHERE role = 'student'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'student' AND is_active = true),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor' AND is_active = true),
        (SELECT COUNT(*) FROM batches),
        (SELECT COUNT(*) FROM batches WHERE is_active = true),
        (SELECT ROUND(AVG(CASE WHEN status = 'present' THEN 100 ELSE 0 END), 2)
         FROM attendance WHERE date = ist_today),
        (SELECT COALESCE(SUM(amount), 0) FROM payments
         WHERE status = 'paid' AND (paid_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE status = 'pending'),
        (SELECT COUNT(*) FROM enrollments WHERE (enrolled_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COUNT(*) FROM homework_submissions WHERE (submitted_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COUNT(*) FROM test_submissions WHERE (submitted_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today),
        (SELECT COUNT(*) FROM messages WHERE (created_at AT TIME ZONE 'Asia/Kolkata')::date = ist_today)
    ON CONFLICT (date) DO UPDATE SET
        total_students = EXCLUDED.total_students,
        active_students = EXCLUDED.active_students,
        total_tutors = EXCLUDED.total_tutors,
        active_tutors = EXCLUDED.active_tutors,
        total_batches = EXCLUDED.total_batches,
        active_batches = EXCLUDED.active_batches,
        attendance_rate = EXCLUDED.attendance_rate,
        payments_collected = EXCLUDED.payments_collected,
        payments_pending = EXCLUDED.payments_pending,
        new_enrollments = EXCLUDED.new_enrollments,
        homework_submitted = EXCLUDED.homework_submitted,
        tests_taken = EXCLUDED.tests_taken,
        messages_sent = EXCLUDED.messages_sent;
END;
$$ LANGUAGE plpgsql;

-- 2. ----------------------------------------------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
       AND NOT EXISTS (
           SELECT 1 FROM pg_publication_tables
           WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'payments'
       ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.payments;
    END IF;
END $$;

-- 3. ----------------------------------------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'payments_month_range' AND conrelid = 'public.payments'::regclass
    ) THEN
        ALTER TABLE public.payments
            ADD CONSTRAINT payments_month_range CHECK (month BETWEEN 1 AND 12) NOT VALID;
    END IF;
END $$;


-- ===================== 20261005_unescape_batch_text.sql =====================
-- One-off (2026-10-05): undo HTML escaping in batch text. Idempotent. Apply via the Supabase SQL Editor.
--
-- /api/admin/batches/with-links ran sanitizeInput() on name / standard (stored in `subject`) / description /
-- schedule.time, which HTML-escapes: "&" was stored as "&amp;", and every edit re-escaped it ("&amp;amp;" ...).
-- The route now stores plain text (React escapes on render). This decodes the rows already written:
-- any run of "amp;" collapses to "&", then &#x27; ' / &#x2F; / / &quot; " / &lt; < / &gt; > / &#x60; ` / &#x3D; =.
-- A second run finds nothing left to decode.

CREATE OR REPLACE FUNCTION pg_temp.svr_unescape(t text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    prev text;
BEGIN
    IF t IS NULL THEN
        RETURN NULL;
    END IF;
    LOOP
        prev := t;
        t := replace(t, '&amp;', '&');
        EXIT WHEN t = prev;
    END LOOP;
    RETURN replace(replace(replace(replace(replace(replace(replace(t,
        '&#x27;', ''''), '&#x2F;', '/'), '&quot;', '"'), '&lt;', '<'), '&gt;', '>'), '&#x60;', '`'), '&#x3D;', '=');
END $$;

UPDATE public.batches
SET name        = pg_temp.svr_unescape(name),
    subject     = pg_temp.svr_unescape(subject),
    description = pg_temp.svr_unescape(description),
    schedule    = CASE
                      WHEN jsonb_typeof(schedule -> 'time') = 'string'
                      THEN jsonb_set(schedule, '{time}', to_jsonb(pg_temp.svr_unescape(schedule ->> 'time')))
                      ELSE schedule
                  END
WHERE name ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);'
   OR subject ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);'
   OR description ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);'
   OR schedule ->> 'time' ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);';


-- ===================== 20261006_fee_automation.sql =====================
-- Fee automation (2026-10-06): fee plans, per-student overrides, due/late-fee rules, one-tap UPI submission with a
-- per-student/month payment reference, and bank-statement reconciliation. Idempotent. Run in the Supabase SQL editor
-- (as postgres). The app works before this runs: families keep the old fee logic and the admin screens show a
-- "run 20261006_fee_automation.sql" notice.
--
--  * Money is integer PAISE everywhere, like payments.amount.
--  * Months are stored as the first day of the month (date), e.g. 2026-10-01.
--  * Free direct UPI only (no gateway): a payment stays 'pending' until an admin verifies it, normally by importing
--    the bank statement on the Reconcile screen (which calls PATCH /api/payments/record so the family is notified).

-- 0. updated_at helper -------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fee_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

-- 1. Fee rules: one row (id = true) -------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.fee_rules (
    id                   boolean PRIMARY KEY DEFAULT true CHECK (id),
    due_day              int NOT NULL DEFAULT 10 CHECK (due_day BETWEEN 1 AND 28),
    grace_days           int NOT NULL DEFAULT 5 CHECK (grace_days BETWEEN 0 AND 27),
    -- 'flat': late_fee_value is paise; 'percent': whole percent of the month's fee.
    late_fee_type        text NOT NULL DEFAULT 'none' CHECK (late_fee_type IN ('none', 'flat', 'percent')),
    late_fee_value       int NOT NULL DEFAULT 0 CHECK (late_fee_value >= 0),
    -- true: the late fee is added again for every further month the fee stays unpaid.
    late_fee_recurring   boolean NOT NULL DEFAULT false,
    -- Max late fee per fee month (paise); NULL = no cap.
    late_fee_cap         int CHECK (late_fee_cap IS NULL OR late_fee_cap >= 0),
    -- Joining a batch after this day of the month: that batch's fee starts next month.
    join_cutoff_day      int NOT NULL DEFAULT 15 CHECK (join_cutoff_day BETWEEN 1 AND 31),
    -- Families may pay part of a month's fee (the rest stays due).
    installments_allowed boolean NOT NULL DEFAULT false,
    updated_by           uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at           timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT fee_rules_percent_range CHECK (late_fee_type <> 'percent' OR late_fee_value <= 100)
);

INSERT INTO public.fee_rules (id) VALUES (true) ON CONFLICT (id) DO NOTHING;

DROP TRIGGER IF EXISTS trg_fee_rules_updated_at ON public.fee_rules;
CREATE TRIGGER trg_fee_rules_updated_at BEFORE UPDATE ON public.fee_rules
    FOR EACH ROW EXECUTE FUNCTION public.fee_touch_updated_at();

-- 2. Fee plans: default monthly fee per batch, effective from a month ---------------------------------------------
CREATE TABLE IF NOT EXISTS public.fee_plans (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id       uuid NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    monthly_fee    int NOT NULL CHECK (monthly_fee > 0 AND monthly_fee <= 10000000),
    effective_from date NOT NULL CHECK (extract(day FROM effective_from) = 1),
    notes          text CHECK (notes IS NULL OR length(notes) <= 300),
    created_by     uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at     timestamptz NOT NULL DEFAULT now(),
    updated_at     timestamptz NOT NULL DEFAULT now(),
    UNIQUE (batch_id, effective_from)
);

CREATE INDEX IF NOT EXISTS idx_fee_plans_batch ON public.fee_plans (batch_id, effective_from DESC);

DROP TRIGGER IF EXISTS trg_fee_plans_updated_at ON public.fee_plans;
CREATE TRIGGER trg_fee_plans_updated_at BEFORE UPDATE ON public.fee_plans
    FOR EACH ROW EXECUTE FUNCTION public.fee_touch_updated_at();

-- 3. Per-student overrides: custom fee and/or discount (sibling, scholarship, ...) for a range of months -----------
CREATE TABLE IF NOT EXISTS public.student_fee_overrides (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id     uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    -- Replaces the batch plan total; 0 = free.
    custom_fee     int CHECK (custom_fee IS NULL OR (custom_fee >= 0 AND custom_fee <= 10000000)),
    -- 'percent': whole percent; 'flat': paise off per month.
    discount_type  text NOT NULL DEFAULT 'none' CHECK (discount_type IN ('none', 'percent', 'flat')),
    discount_value int NOT NULL DEFAULT 0 CHECK (discount_value >= 0),
    label          text CHECK (label IS NULL OR length(label) <= 40),
    reason         text CHECK (reason IS NULL OR length(reason) <= 300),
    valid_from     date NOT NULL CHECK (extract(day FROM valid_from) = 1),
    valid_to       date CHECK (valid_to IS NULL OR (extract(day FROM valid_to) = 1 AND valid_to >= valid_from)),
    created_by     uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at     timestamptz NOT NULL DEFAULT now(),
    updated_at     timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT student_fee_overrides_percent_range CHECK (discount_type <> 'percent' OR discount_value <= 100),
    CONSTRAINT student_fee_overrides_something CHECK (custom_fee IS NOT NULL OR discount_type <> 'none')
);

CREATE INDEX IF NOT EXISTS idx_student_fee_overrides_student ON public.student_fee_overrides (student_id, valid_from DESC);

DROP TRIGGER IF EXISTS trg_student_fee_overrides_updated_at ON public.student_fee_overrides;
CREATE TRIGGER trg_student_fee_overrides_updated_at BEFORE UPDATE ON public.student_fee_overrides
    FOR EACH ROW EXECUTE FUNCTION public.fee_touch_updated_at();

-- 4. Payments: the UPI note reference of a multi-month payment (each row keeps its own per-month reference_id) ----
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS bundle_ref text;
CREATE INDEX IF NOT EXISTS idx_payments_transaction_id ON public.payments (transaction_id) WHERE transaction_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_payments_reference_id ON public.payments (reference_id) WHERE reference_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_payments_pending_created ON public.payments (created_at DESC) WHERE status = 'pending';

-- 5. Bank statement imports + their credit lines (hash-unique so a re-imported line is skipped) --------------------
CREATE TABLE IF NOT EXISTS public.bank_statement_imports (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    file_name       text NOT NULL CHECK (length(file_name) <= 200),
    bank            text CHECK (bank IS NULL OR length(bank) <= 60),
    credit_count    int NOT NULL DEFAULT 0,
    new_count       int NOT NULL DEFAULT 0,
    duplicate_count int NOT NULL DEFAULT 0,
    matched_count   int NOT NULL DEFAULT 0,
    created_by      uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_bank_statement_imports_created ON public.bank_statement_imports (created_at DESC);

CREATE TABLE IF NOT EXISTS public.statement_lines (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    import_id   uuid REFERENCES public.bank_statement_imports(id) ON DELETE SET NULL,
    line_hash   text NOT NULL UNIQUE CHECK (length(line_hash) <= 64),
    txn_date    date NOT NULL,
    narration   text NOT NULL CHECK (length(narration) <= 500),
    bank_ref    text CHECK (bank_ref IS NULL OR length(bank_ref) <= 80),
    amount      int NOT NULL CHECK (amount > 0),
    utr         text CHECK (utr IS NULL OR utr ~ '^[0-9]{12}$'),
    fee_ref     text CHECK (fee_ref IS NULL OR length(fee_ref) <= 30),
    -- open: not yet tied to fees; matched: fully allocated to payments; ignored: not a fee credit.
    status      text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'matched', 'ignored')),
    -- Paise of this credit already allocated to payments (sibling / multi-month splits allocate in parts).
    allocated   int NOT NULL DEFAULT 0 CHECK (allocated >= 0),
    payment_ids uuid[] NOT NULL DEFAULT '{}',
    note        text CHECK (note IS NULL OR length(note) <= 300),
    resolved_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    resolved_at timestamptz,
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_statement_lines_open ON public.statement_lines (txn_date DESC) WHERE status = 'open';
CREATE INDEX IF NOT EXISTS idx_statement_lines_utr ON public.statement_lines (utr) WHERE utr IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_statement_lines_import ON public.statement_lines (import_id);

-- 6. Family submission RPC: one UPI transfer covering 1..24 months, each month its own pending row ----------------
CREATE OR REPLACE FUNCTION public.submit_fee_payment(
    p_student_id     uuid,
    p_items          jsonb,
    p_bundle_ref     text,
    p_transaction_id text,
    p_proof_url      text,
    p_paid_at        timestamptz,
    p_notes          text
)
RETURNS uuid[]
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller uuid := (select auth.uid());
    v_txn    text := nullif(trim(coalesce(p_transaction_id, '')), '');
    v_proof  text := nullif(trim(coalesce(p_proof_url, '')), '');
    v_bundle text := nullif(upper(trim(coalesce(p_bundle_ref, ''))), '');
    v_notes  text := left(nullif(trim(coalesce(p_notes, '')), ''), 1000);
    v_item   jsonb;
    v_m      int;
    v_y      int;
    v_amt    int;
    v_ref    text;
    v_id     uuid;
    v_ids    uuid[] := '{}';
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'Not authenticated' USING errcode = '42501';
    END IF;
    IF p_student_id IS DISTINCT FROM v_caller AND NOT public.is_parent_of(p_student_id) THEN
        RAISE EXCEPTION 'Not allowed to submit a payment for this student' USING errcode = '42501';
    END IF;
    IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) NOT BETWEEN 1 AND 24 THEN
        RAISE EXCEPTION 'Choose between 1 and 24 months' USING errcode = '22023';
    END IF;
    IF v_txn IS NULL AND v_proof IS NULL THEN
        RAISE EXCEPTION 'Enter the 12-digit UTR or attach the payment screenshot' USING errcode = '22023';
    END IF;
    IF v_txn IS NOT NULL AND v_txn !~ '^[0-9]{12}$' THEN
        RAISE EXCEPTION 'The UTR must be exactly 12 digits' USING errcode = '22023';
    END IF;
    IF v_bundle IS NOT NULL AND v_bundle !~ '^SVR-[A-Z0-9]{4}-[0-9]{4}(M[0-9]{1,2})?$' THEN
        v_bundle := NULL;
    END IF;
    -- A UTR that already settled a verified fee for this student is an old UTR typed by mistake.
    IF v_txn IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.payments WHERE student_id = p_student_id AND transaction_id = v_txn AND status = 'paid'
    ) THEN
        RAISE EXCEPTION 'This UTR was already used for a verified payment. Check the 12-digit UTR in your UPI app.' USING errcode = '23505';
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
        v_m   := (v_item->>'month')::int;
        v_y   := (v_item->>'year')::int;
        v_amt := (v_item->>'amount')::int;
        v_ref := nullif(upper(trim(coalesce(v_item->>'ref', ''))), '');
        IF v_m IS NULL OR v_m NOT BETWEEN 1 AND 12 OR v_y IS NULL OR v_y NOT BETWEEN 2000 AND 2100 THEN
            RAISE EXCEPTION 'Invalid month/year' USING errcode = '22023';
        END IF;
        IF v_amt IS NULL OR v_amt <= 0 OR v_amt > 10000000 THEN
            RAISE EXCEPTION 'Payment amount must be greater than zero' USING errcode = '22023';
        END IF;
        IF v_ref IS NOT NULL AND v_ref !~ '^SVR-[A-Z0-9]{4}-[0-9]{4}$' THEN
            v_ref := NULL;
        END IF;

        -- No (student, month, year) unique key exists, so select-then-write (same as submit_student_payment).
        -- A paid row for the month does not block: with installments the family pays the remainder as a new row.
        SELECT id INTO v_id
        FROM public.payments
        WHERE student_id = p_student_id AND month = v_m AND year = v_y AND status = 'pending'
        ORDER BY created_at DESC
        LIMIT 1;

        IF v_id IS NULL THEN
            INSERT INTO public.payments (
                student_id, amount, month, year, status, payment_method, transaction_id, proof_url,
                paid_by, notes, paid_at, reference_id, bundle_ref
            ) VALUES (
                p_student_id, v_amt, v_m, v_y, 'pending', 'upi', v_txn, v_proof,
                v_caller, v_notes, coalesce(p_paid_at, now()),
                coalesce(v_ref, 'SVR' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))),
                v_bundle
            )
            RETURNING id INTO v_id;
        ELSE
            UPDATE public.payments SET
                amount         = v_amt,
                status         = 'pending',
                payment_method = 'upi',
                transaction_id = v_txn,
                proof_url      = coalesce(v_proof, proof_url),
                paid_by        = v_caller,
                notes          = v_notes,
                paid_at        = coalesce(p_paid_at, now()),
                reference_id   = coalesce(v_ref, reference_id),
                bundle_ref     = v_bundle,
                updated_at     = now()
            WHERE id = v_id;
        END IF;
        v_ids := v_ids || v_id;
    END LOOP;

    RETURN v_ids;
END;
$$;

ALTER FUNCTION public.submit_fee_payment(uuid, jsonb, text, text, text, timestamptz, text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.submit_fee_payment(uuid, jsonb, text, text, text, timestamptz, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_fee_payment(uuid, jsonb, text, text, text, timestamptz, text) TO authenticated;

-- 7. Row level security ---------------------------------------------------------------------------------------------
ALTER TABLE public.fee_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fee_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bank_statement_imports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.statement_lines ENABLE ROW LEVEL SECURITY;

-- Rules: everyone signed in reads them (due day / late fee shown to families); admin writes.
DROP POLICY IF EXISTS "Signed-in users read fee rules" ON public.fee_rules;
CREATE POLICY "Signed-in users read fee rules" ON public.fee_rules
    FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins manage fee rules" ON public.fee_rules;
CREATE POLICY "Admins manage fee rules" ON public.fee_rules
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

-- Plans: admin all; tutors of the batch; students enrolled (any time) in it; parents of an enrolled student.
DROP POLICY IF EXISTS "Admins manage fee plans" ON public.fee_plans;
CREATE POLICY "Admins manage fee plans" ON public.fee_plans
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');
DROP POLICY IF EXISTS "Batch members read fee plans" ON public.fee_plans;
CREATE POLICY "Batch members read fee plans" ON public.fee_plans
    FOR SELECT TO authenticated
    USING (
        public.is_tutor_of_batch(batch_id)
        OR public.is_parent_of_batch(batch_id)
        OR EXISTS (
            SELECT 1 FROM public.enrollments e
            WHERE e.batch_id = fee_plans.batch_id AND e.student_id = (select auth.uid())
        )
    );

-- Overrides: admin all; the student and their parents read their own.
DROP POLICY IF EXISTS "Admins manage fee overrides" ON public.student_fee_overrides;
CREATE POLICY "Admins manage fee overrides" ON public.student_fee_overrides
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');
DROP POLICY IF EXISTS "Families read own fee overrides" ON public.student_fee_overrides;
CREATE POLICY "Families read own fee overrides" ON public.student_fee_overrides
    FOR SELECT TO authenticated
    USING (student_id = (select auth.uid()) OR public.is_parent_of(student_id));

-- Bank statements: admin only.
DROP POLICY IF EXISTS "Admins manage statement imports" ON public.bank_statement_imports;
CREATE POLICY "Admins manage statement imports" ON public.bank_statement_imports
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');
DROP POLICY IF EXISTS "Admins manage statement lines" ON public.statement_lines;
CREATE POLICY "Admins manage statement lines" ON public.statement_lines
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

REVOKE ALL ON public.fee_rules, public.fee_plans, public.student_fee_overrides,
    public.bank_statement_imports, public.statement_lines FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.fee_rules, public.fee_plans, public.student_fee_overrides,
    public.bank_statement_imports, public.statement_lines TO authenticated;

-- 8. Let PostgREST see the new tables / function without a restart -------------------------------------------------
NOTIFY pgrst, 'reload schema';


-- ===================== 20261006_ai.sql =====================
-- v4.0 AI features: usage log, student answer-check history, tutor AI papers, report card remarks.
-- Written by the Next.js server (service role) for ai_usage / ai_answer_feedback; the app writes papers and remarks
-- itself under RLS. Idempotent. Apply via Supabase SQL Editor (after 20260920_mobile_parity_fixes.sql).

-- ---------------------------------------------------------------------------
-- 1. ai_usage: one row per AI call (feature, provider, latency). Admin read only.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ai_usage (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    feature TEXT NOT NULL CHECK (length(feature) <= 40),
    provider TEXT CHECK (provider IS NULL OR length(provider) <= 40),
    model TEXT CHECK (model IS NULL OR length(model) <= 120),
    ok BOOLEAN NOT NULL DEFAULT true,
    tokens INTEGER,
    latency_ms INTEGER,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ai_usage_user_feature ON public.ai_usage(user_id, feature, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_usage_created ON public.ai_usage(created_at DESC);

ALTER TABLE public.ai_usage ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Admin reads AI usage" ON public.ai_usage;
CREATE POLICY "Admin reads AI usage" ON public.ai_usage
    FOR SELECT USING ((select public.get_auth_role()) = 'admin');

-- ---------------------------------------------------------------------------
-- 2. ai_answer_feedback: a student's AI answer checks (history). Server inserts; student / parent / admin read.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ai_answer_feedback (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    subject TEXT CHECK (subject IS NULL OR length(subject) <= 80),
    chapter TEXT CHECK (chapter IS NULL OR length(chapter) <= 120),
    question TEXT CHECK (question IS NULL OR length(question) <= 4000),
    max_marks NUMERIC(6,2),
    result JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ai_answer_feedback_student ON public.ai_answer_feedback(student_id, created_at DESC);

ALTER TABLE public.ai_answer_feedback ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "View AI answer feedback" ON public.ai_answer_feedback;
CREATE POLICY "View AI answer feedback" ON public.ai_answer_feedback
    FOR SELECT USING (
        student_id = (select auth.uid())
        OR (select public.get_auth_role()) = 'admin'
        OR public.is_parent_of(ai_answer_feedback.student_id)
    );
DROP POLICY IF EXISTS "Student deletes own AI feedback" ON public.ai_answer_feedback;
CREATE POLICY "Student deletes own AI feedback" ON public.ai_answer_feedback
    FOR DELETE USING (student_id = (select auth.uid()) OR (select public.get_auth_role()) = 'admin');

-- ---------------------------------------------------------------------------
-- 3. ai_generated_papers: tutor / admin saved AI question papers (sections + answer key as JSON).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ai_generated_papers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_by UUID NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
    batch_id UUID REFERENCES public.batches(id) ON DELETE SET NULL,
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 200),
    subject TEXT CHECK (subject IS NULL OR length(subject) <= 80),
    class_level TEXT CHECK (class_level IS NULL OR length(class_level) <= 80),
    total_marks INTEGER CHECK (total_marks IS NULL OR total_marks BETWEEN 1 AND 500),
    paper JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ai_generated_papers_owner ON public.ai_generated_papers(created_by, created_at DESC);

ALTER TABLE public.ai_generated_papers ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "View AI papers" ON public.ai_generated_papers;
CREATE POLICY "View AI papers" ON public.ai_generated_papers
    FOR SELECT USING (
        created_by = (select auth.uid())
        OR (select public.get_auth_role()) = 'admin'
        OR (ai_generated_papers.batch_id IS NOT NULL AND public.is_tutor_of_batch(ai_generated_papers.batch_id))
    );
DROP POLICY IF EXISTS "Staff save AI papers" ON public.ai_generated_papers;
CREATE POLICY "Staff save AI papers" ON public.ai_generated_papers
    FOR INSERT WITH CHECK (
        created_by = (select auth.uid())
        AND (select public.get_auth_role()) IN ('admin', 'tutor')
        AND (ai_generated_papers.batch_id IS NULL OR (select public.get_auth_role()) = 'admin' OR public.is_tutor_of_batch(ai_generated_papers.batch_id))
    );
DROP POLICY IF EXISTS "Owner edits AI papers" ON public.ai_generated_papers;
CREATE POLICY "Owner edits AI papers" ON public.ai_generated_papers
    FOR UPDATE USING (created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin')
    WITH CHECK (created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin');
DROP POLICY IF EXISTS "Owner deletes AI papers" ON public.ai_generated_papers;
CREATE POLICY "Owner deletes AI papers" ON public.ai_generated_papers
    FOR DELETE USING (created_by = (select auth.uid()) OR (select public.get_auth_role()) = 'admin');

-- ---------------------------------------------------------------------------
-- 4. report_card_remarks: one tutor remark per student per month (AI-drafted or typed), shown on the report
--    card once approved.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.report_card_remarks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    month SMALLINT NOT NULL CHECK (month BETWEEN 1 AND 12),
    year SMALLINT NOT NULL CHECK (year BETWEEN 2020 AND 2100),
    remark TEXT NOT NULL CHECK (length(trim(remark)) BETWEEN 1 AND 600),
    author_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ai_drafted BOOLEAN NOT NULL DEFAULT false,
    approved BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (student_id, month, year)
);
CREATE INDEX IF NOT EXISTS idx_report_card_remarks_period ON public.report_card_remarks(year, month);

CREATE OR REPLACE FUNCTION public.ai_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_report_card_remarks_updated_at ON public.report_card_remarks;
CREATE TRIGGER trg_report_card_remarks_updated_at BEFORE UPDATE ON public.report_card_remarks
    FOR EACH ROW EXECUTE FUNCTION public.ai_touch_updated_at();
DROP TRIGGER IF EXISTS trg_ai_generated_papers_updated_at ON public.ai_generated_papers;
CREATE TRIGGER trg_ai_generated_papers_updated_at BEFORE UPDATE ON public.ai_generated_papers
    FOR EACH ROW EXECUTE FUNCTION public.ai_touch_updated_at();

ALTER TABLE public.report_card_remarks ENABLE ROW LEVEL SECURITY;

-- Staff: admin, or a tutor of one of the student's active batches. Students / parents: approved remarks only.
DROP POLICY IF EXISTS "View report card remarks" ON public.report_card_remarks;
CREATE POLICY "View report card remarks" ON public.report_card_remarks
    FOR SELECT USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = report_card_remarks.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
        ))
        OR (approved AND (student_id = (select auth.uid()) OR public.is_parent_of(report_card_remarks.student_id)))
    );

DROP POLICY IF EXISTS "Staff write report card remarks" ON public.report_card_remarks;
CREATE POLICY "Staff write report card remarks" ON public.report_card_remarks
    FOR INSERT WITH CHECK (
        author_id = (select auth.uid())
        AND (
            (select public.get_auth_role()) = 'admin'
            OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
                SELECT 1 FROM public.enrollments e
                JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
                WHERE e.student_id = report_card_remarks.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
            ))
        )
    );

DROP POLICY IF EXISTS "Staff edit report card remarks" ON public.report_card_remarks;
CREATE POLICY "Staff edit report card remarks" ON public.report_card_remarks
    FOR UPDATE USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = report_card_remarks.student_id AND e.is_active = true AND bt.tutor_id = (select auth.uid())
        ))
    ) WITH CHECK (author_id = (select auth.uid()));

DROP POLICY IF EXISTS "Staff delete report card remarks" ON public.report_card_remarks;
CREATE POLICY "Staff delete report card remarks" ON public.report_card_remarks
    FOR DELETE USING (
        (select public.get_auth_role()) = 'admin'
        OR ((select public.get_auth_role()) = 'tutor' AND author_id = (select auth.uid()))
    );

NOTIFY pgrst, 'reload schema';


-- ===================== 20261006_learning.sql =====================
-- v4.0 Learning: Syllabus tracker (T3), chapter tagging + topic mastery (T4), progress insights (S5), mock tests (S7).
-- Idempotent. Apply via Supabase SQL Editor.
-- Requires 20260912_quizzes_doubts.sql, 20260914_quiz_assign_timer.sql, 20260920_mobile_parity_fixes.sql
-- (is_tutor_of_batch / is_parent_of / is_parent_of_batch helpers).
--
-- Additive only: existing quizzes, quiz_submissions and their RPCs are untouched. Mock tests are rows in
-- public.quizzes with is_mock = true; they are kept unpublished (so student_quizzes / student_quiz_open never serve
-- them), hidden from direct quizzes reads by a RESTRICTIVE policy (so the quiz builder never lists or grades them),
-- and their attempts live in public.mock_attempts, graded only by the SECURITY DEFINER RPCs below.

-- ==========================================================================================
-- 0. Helpers
-- ==========================================================================================
-- Text -> uuid without throwing on junk (question jsonb is client-written).
CREATE OR REPLACE FUNCTION public.learning_uuid(p text)
RETURNS uuid LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN p::uuid END
$$;

-- Text -> int without throwing (answers / correctIndex are client-written jsonb).
CREATE OR REPLACE FUNCTION public.learning_int(p text)
RETURNS INTEGER LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p ~ '^-?\d{1,9}$' THEN p::int END
$$;

-- Text -> numeric without throwing.
CREATE OR REPLACE FUNCTION public.learning_num(p text)
RETURNS NUMERIC LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p ~ '^-?\d{1,9}(\.\d{1,6})?$' THEN p::numeric END
$$;

-- ==========================================================================================
-- 1. SYLLABUS CHAPTERS (T3)
-- ==========================================================================================
CREATE TABLE IF NOT EXISTS public.syllabus_chapters (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    subject TEXT CHECK (subject IS NULL OR length(subject) <= 80),
    chapter_no INTEGER CHECK (chapter_no IS NULL OR chapter_no BETWEEN 0 AND 9999),
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 200),
    planned_start DATE,
    planned_end DATE,
    covered_at DATE,
    covered_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    notes TEXT CHECK (notes IS NULL OR length(notes) <= 2000),
    sort INTEGER NOT NULL DEFAULT 0,
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT syllabus_planned_range CHECK (planned_start IS NULL OR planned_end IS NULL OR planned_end >= planned_start)
);
CREATE INDEX IF NOT EXISTS idx_syllabus_chapters_batch ON public.syllabus_chapters(batch_id, sort);
-- Tutor dashboard "behind schedule" lookup.
CREATE INDEX IF NOT EXISTS idx_syllabus_chapters_due ON public.syllabus_chapters(planned_end) WHERE covered_at IS NULL;

ALTER TABLE public.syllabus_chapters ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "View syllabus chapters" ON public.syllabus_chapters;
CREATE POLICY "View syllabus chapters" ON public.syllabus_chapters
    FOR SELECT TO authenticated USING (
        public.get_auth_role() = 'admin'
        OR public.is_tutor_of_batch(batch_id)
        OR EXISTS (SELECT 1 FROM public.enrollments e
                    WHERE e.batch_id = syllabus_chapters.batch_id AND e.student_id = (select auth.uid()) AND e.is_active)
        OR public.is_parent_of_batch(batch_id)
    );

DROP POLICY IF EXISTS "Staff write syllabus chapters" ON public.syllabus_chapters;
CREATE POLICY "Staff write syllabus chapters" ON public.syllabus_chapters
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin' OR public.is_tutor_of_batch(batch_id))
    WITH CHECK (public.get_auth_role() = 'admin' OR public.is_tutor_of_batch(batch_id));

-- covered_by / updated_at are stamped server-side.
CREATE OR REPLACE FUNCTION public.syllabus_chapters_stamp()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at := now();
    IF NEW.covered_at IS NULL THEN
        NEW.covered_by := NULL;
    ELSIF TG_OP = 'INSERT' OR OLD.covered_at IS NULL OR OLD.covered_at <> NEW.covered_at THEN
        NEW.covered_by := auth.uid();
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = public;

DROP TRIGGER IF EXISTS trg_syllabus_chapters_stamp ON public.syllabus_chapters;
CREATE TRIGGER trg_syllabus_chapters_stamp BEFORE INSERT OR UPDATE ON public.syllabus_chapters
    FOR EACH ROW EXECUTE FUNCTION public.syllabus_chapters_stamp();

-- Reorder in one round trip. SECURITY INVOKER: RLS decides which rows the caller may move.
CREATE OR REPLACE FUNCTION public.syllabus_reorder(p_batch_id UUID, p_ids UUID[])
RETURNS VOID AS $$
    UPDATE public.syllabus_chapters c
       SET sort = o.ord::int - 1
      FROM unnest(p_ids) WITH ORDINALITY o(id, ord)
     WHERE c.id = o.id AND c.batch_id = p_batch_id AND c.sort IS DISTINCT FROM o.ord::int - 1;
$$ LANGUAGE sql SECURITY INVOKER SET search_path = public;

REVOKE ALL ON FUNCTION public.syllabus_reorder(UUID, UUID[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.syllabus_reorder(UUID, UUID[]) TO authenticated;

-- ==========================================================================================
-- 2. CHAPTER TAGS (T4)
-- ==========================================================================================
-- Exams: one chapter (tutors already update exams of their batches through RLS).
ALTER TABLE public.exams ADD COLUMN IF NOT EXISTS chapter_id UUID REFERENCES public.syllabus_chapters(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_exams_chapter ON public.exams(chapter_id) WHERE chapter_id IS NOT NULL;

-- Quiz questions carry an optional "chapter_id" key inside quizzes.questions (absence = untagged). Only the quiz owner
-- may UPDATE quizzes through RLS, so tagging goes through this RPC, which lets every tutor of the batch tag.
-- p_tags: jsonb array aligned with questions; each element a chapter uuid string or null (= remove tag).
CREATE OR REPLACE FUNCTION public.learning_tag_quiz(p_quiz_id UUID, p_tags JSONB)
RETURNS VOID AS $$
DECLARE
    q public.quizzes;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id FOR UPDATE;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid() OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Quiz not found';
    END IF;
    IF p_tags IS NULL OR jsonb_typeof(p_tags) <> 'array' OR jsonb_array_length(p_tags) <> jsonb_array_length(q.questions) THEN
        RAISE EXCEPTION 'Tags must match the question count';
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(p_tags) t(v)
         WHERE t.v IS NOT NULL AND NOT EXISTS (
             SELECT 1 FROM public.syllabus_chapters c WHERE c.id = public.learning_uuid(t.v) AND c.batch_id = q.batch_id)
    ) THEN
        RAISE EXCEPTION 'Pick chapters from this batch''s syllabus';
    END IF;
    UPDATE public.quizzes
       SET questions = (
           SELECT jsonb_agg(
                      CASE WHEN jsonb_typeof(x) <> 'object' THEN x
                           WHEN p_tags -> (i - 1)::int IS NULL OR jsonb_typeof(p_tags -> (i - 1)::int) = 'null' THEN x - 'chapter_id'
                           ELSE jsonb_set(x, '{chapter_id}', p_tags -> (i - 1)::int) END
                      ORDER BY i)
             FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i))
     WHERE id = q.id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

REVOKE ALL ON FUNCTION public.learning_tag_quiz(UUID, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.learning_tag_quiz(UUID, JSONB) TO authenticated;

-- ==========================================================================================
-- 3. MOCK TESTS (S7) — columns on quizzes + attempts table
-- ==========================================================================================
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS is_mock BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS sections JSONB;             -- [{ "name": text, "count": int }] contiguous over questions
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS negative_marking NUMERIC NOT NULL DEFAULT 0; -- marks deducted per wrong answer
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS shuffle BOOLEAN NOT NULL DEFAULT false;      -- shuffle within sections, per student
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS opens_at TIMESTAMPTZ;
ALTER TABLE public.quizzes ADD COLUMN IF NOT EXISTS closes_at TIMESTAMPTZ;
DO $$ BEGIN
    ALTER TABLE public.quizzes ADD CONSTRAINT quizzes_negative_marking_range CHECK (negative_marking >= 0 AND negative_marking <= 100);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
    ALTER TABLE public.quizzes ADD CONSTRAINT quizzes_mock_window CHECK (opens_at IS NULL OR closes_at IS NULL OR closes_at > opens_at);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE INDEX IF NOT EXISTS idx_quizzes_mock ON public.quizzes(batch_id, created_at DESC) WHERE is_mock;

-- Mocks are never "published" quizzes: the regular quiz RPCs (no negative marking, no windows) must not serve them.
CREATE OR REPLACE FUNCTION public.quizzes_mock_guard()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.is_mock THEN NEW.is_published := false; END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = public;

DROP TRIGGER IF EXISTS trg_quizzes_mock_guard ON public.quizzes;
CREATE TRIGGER trg_quizzes_mock_guard BEFORE INSERT OR UPDATE ON public.quizzes
    FOR EACH ROW EXECUTE FUNCTION public.quizzes_mock_guard();

-- Quiz builder / question bank read quizzes directly: keep mocks out of those lists (they have their own screens/RPCs).
DROP POLICY IF EXISTS "Hide mock tests from quiz reads" ON public.quizzes;
CREATE POLICY "Hide mock tests from quiz reads" ON public.quizzes
    AS RESTRICTIVE FOR SELECT USING (NOT is_mock);

-- answers: { "<question index>": { "choice": int|null, "time": seconds, "review": bool } } keyed by ORIGINAL index.
CREATE TABLE IF NOT EXISTS public.mock_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    quiz_id UUID NOT NULL REFERENCES public.quizzes(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deadline_at TIMESTAMPTZ NOT NULL,
    submitted_at TIMESTAMPTZ,
    auto_submitted BOOLEAN NOT NULL DEFAULT false,
    question_order INTEGER[] NOT NULL DEFAULT '{}',
    answers JSONB NOT NULL DEFAULT '{}'::jsonb,
    score NUMERIC,
    max_score NUMERIC,
    correct INTEGER,
    wrong INTEGER,
    unattempted INTEGER,
    UNIQUE (quiz_id, student_id)
);
CREATE INDEX IF NOT EXISTS idx_mock_attempts_student ON public.mock_attempts(student_id);
CREATE INDEX IF NOT EXISTS idx_mock_attempts_quiz_score ON public.mock_attempts(quiz_id, score DESC) WHERE submitted_at IS NOT NULL;

ALTER TABLE public.mock_attempts ENABLE ROW LEVEL SECURITY;
-- Read-only through RLS; every write goes through the RPCs (score lives here).
DROP POLICY IF EXISTS "View mock attempts" ON public.mock_attempts;
CREATE POLICY "View mock attempts" ON public.mock_attempts
    FOR SELECT TO authenticated USING (
        student_id = (select auth.uid())
        OR public.get_auth_role() = 'admin'
        OR public.is_parent_of(student_id)
        OR EXISTS (SELECT 1 FROM public.quizzes q WHERE q.id = mock_attempts.quiz_id AND public.is_tutor_of_batch(q.batch_id))
    );

-- Per-student question order: sections stay contiguous; shuffled inside each section when p_shuffle.
CREATE OR REPLACE FUNCTION public.mock_build_order(p_n INTEGER, p_sections JSONB, p_shuffle BOOLEAN)
RETURNS INTEGER[] AS $$
DECLARE
    v_out INTEGER[] := '{}';
    v_start INTEGER := 0;
    v_cnt INTEGER;
    s JSONB;
BEGIN
    IF p_sections IS NOT NULL AND jsonb_typeof(p_sections) = 'array' THEN
        FOR s IN SELECT * FROM jsonb_array_elements(p_sections) LOOP
            v_cnt := LEAST(GREATEST(COALESCE(public.learning_int(s ->> 'count'), 0), 0), p_n - v_start);
            v_out := v_out || ARRAY(SELECT g FROM generate_series(v_start, v_start + v_cnt - 1) g
                                    ORDER BY CASE WHEN p_shuffle THEN random() ELSE g END);
            v_start := v_start + v_cnt;
        END LOOP;
    END IF;
    IF v_start < p_n THEN
        v_out := v_out || ARRAY(SELECT g FROM generate_series(v_start, p_n - 1) g ORDER BY CASE WHEN p_shuffle THEN random() ELSE g END);
    END IF;
    RETURN v_out;
END;
$$ LANGUAGE plpgsql VOLATILE SET search_path = public;

-- Grade + lock one mock attempt. Internal (not granted). Idempotent per attempt.
-- Score = sum(points of correct) - negative_marking * wrong. Unanswered = no penalty.
CREATE OR REPLACE FUNCTION public.mock_finalize(p_attempt_id UUID, p_answers JSONB, p_auto BOOLEAN)
RETURNS VOID AS $$
DECLARE
    a public.mock_attempts;
    q public.quizzes;
    v_correct INTEGER;
    v_wrong INTEGER;
    v_un INTEGER;
    v_earned NUMERIC;
    v_max NUMERIC;
    v_score NUMERIC;
BEGIN
    SELECT * INTO a FROM public.mock_attempts WHERE id = p_attempt_id FOR UPDATE;
    IF NOT FOUND OR a.submitted_at IS NOT NULL THEN RETURN; END IF;
    SELECT * INTO q FROM public.quizzes WHERE id = a.quiz_id;
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'object' THEN p_answers := a.answers; END IF;

    SELECT count(*) FILTER (WHERE g.ch IS NOT NULL AND g.ch = g.ci),
           count(*) FILTER (WHERE g.ch IS NOT NULL AND g.ch IS DISTINCT FROM g.ci),
           count(*) FILTER (WHERE g.ch IS NULL),
           COALESCE(sum(g.pts) FILTER (WHERE g.ch IS NOT NULL AND g.ch = g.ci), 0),
           COALESCE(sum(g.pts), 0)
      INTO v_correct, v_wrong, v_un, v_earned, v_max
      FROM (
          SELECT GREATEST(COALESCE(public.learning_num(t.x ->> 'points'), 1), 1) AS pts,
                 public.learning_int(t.x ->> 'correctIndex') AS ci,
                 public.learning_int(p_answers -> (t.i - 1)::text ->> 'choice') AS ch
            FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i)
      ) g;

    v_score := v_earned - q.negative_marking * v_wrong;

    UPDATE public.mock_attempts
       SET answers = p_answers, submitted_at = now(), auto_submitted = p_auto,
           score = v_score, max_score = v_max, correct = v_correct, wrong = v_wrong, unattempted = v_un
     WHERE id = a.id;

    -- Results / report cards / insights read marks (integer column, never negative).
    IF q.exam_id IS NOT NULL THEN
        INSERT INTO public.marks (exam_id, student_id, score, remarks, graded_by)
        VALUES (q.exam_id, a.student_id, GREATEST(round(v_score), 0), 'Mock test (auto-graded)', q.created_by)
        ON CONFLICT (exam_id, student_id) DO UPDATE SET score = EXCLUDED.score, remarks = EXCLUDED.remarks;
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;
REVOKE ALL ON FUNCTION public.mock_finalize(UUID, JSONB, BOOLEAN) FROM PUBLIC, anon, authenticated;

-- Create or edit a mock test (tutor of the batch / admin). Questions, sections, duration, marking and shuffle are
-- locked once any student has started; title, notes and the window stay editable.
CREATE OR REPLACE FUNCTION public.mock_save_test(
    p_id UUID, p_batch_id UUID, p_title TEXT, p_description TEXT, p_questions JSONB, p_sections JSONB,
    p_duration INTEGER, p_negative NUMERIC, p_shuffle BOOLEAN, p_opens_at TIMESTAMPTZ, p_closes_at TIMESTAMPTZ,
    p_student_ids UUID[] DEFAULT NULL)
RETURNS UUID AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT := public.get_auth_role();
    q public.quizzes;
    v_n INTEGER;
    v_sec_total INTEGER;
    v_id UUID;
    v_max INTEGER;
BEGIN
    IF v_role NOT IN ('admin', 'tutor') OR NOT (v_role = 'admin' OR public.is_tutor_of_batch(p_batch_id)) THEN
        RAISE EXCEPTION 'Not allowed for this batch';
    END IF;
    IF p_title IS NULL OR length(trim(p_title)) = 0 OR length(p_title) > 200 THEN RAISE EXCEPTION 'Enter a title'; END IF;
    IF p_questions IS NULL OR jsonb_typeof(p_questions) <> 'array' OR jsonb_array_length(p_questions) = 0 THEN
        RAISE EXCEPTION 'Add at least one question';
    END IF;
    v_n := jsonb_array_length(p_questions);
    IF v_n > 300 THEN RAISE EXCEPTION 'Max 300 questions'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_questions) x
                WHERE CASE WHEN jsonb_typeof(x) <> 'object' OR COALESCE(jsonb_typeof(x -> 'options'), '') <> 'array' THEN true
                           ELSE length(trim(COALESCE(x ->> 'prompt', ''))) = 0
                                OR jsonb_array_length(x -> 'options') < 2
                                OR (x ? 'points' AND public.learning_int(x ->> 'points') IS NULL) -- quizzes_before_insert casts points to int
                                OR COALESCE(public.learning_int(x ->> 'correctIndex'), -1) NOT BETWEEN 0 AND jsonb_array_length(x -> 'options') - 1
                      END) THEN
        RAISE EXCEPTION 'Every question needs text, 2+ options and a correct answer';
    END IF;
    IF p_sections IS NOT NULL AND jsonb_typeof(p_sections) = 'array' AND jsonb_array_length(p_sections) > 0 THEN
        SELECT COALESCE(sum(GREATEST(COALESCE(public.learning_int(s ->> 'count'), 0), 0)), 0) INTO v_sec_total FROM jsonb_array_elements(p_sections) s;
        IF v_sec_total <> v_n THEN RAISE EXCEPTION 'Sections cover % questions but the test has %', v_sec_total, v_n; END IF;
    ELSE
        p_sections := NULL;
    END IF;
    IF p_duration IS NULL OR p_duration NOT BETWEEN 1 AND 180 THEN RAISE EXCEPTION 'Duration must be 1-180 minutes'; END IF;
    IF p_negative IS NULL OR p_negative < 0 OR p_negative > 100 THEN RAISE EXCEPTION 'Negative marking must be 0-100'; END IF;
    IF p_opens_at IS NOT NULL AND p_closes_at IS NOT NULL AND p_closes_at <= p_opens_at THEN
        RAISE EXCEPTION 'The window must close after it opens';
    END IF;
    SELECT COALESCE(sum(GREATEST(COALESCE(public.learning_num(x ->> 'points'), 1), 1)), 0)::int INTO v_max FROM jsonb_array_elements(p_questions) x;

    IF p_id IS NULL THEN
        INSERT INTO public.quizzes (batch_id, title, description, questions, duration_minutes, created_by, student_ids,
                                    is_mock, is_published, sections, negative_marking, shuffle, opens_at, closes_at)
        VALUES (p_batch_id, trim(p_title), NULLIF(trim(COALESCE(p_description, '')), ''), p_questions, p_duration, v_uid, p_student_ids,
                true, false, p_sections, p_negative, COALESCE(p_shuffle, false), p_opens_at, p_closes_at)
        RETURNING * INTO q;
        -- quizzes_before_insert created the exam row: label it as a mock and date it on the window.
        UPDATE public.exams
           SET description = 'Mock test (auto-graded)',
               exam_date = COALESCE((p_opens_at AT TIME ZONE 'Asia/Kolkata')::date, exam_date)
         WHERE id = q.exam_id;
        RETURN q.id;
    END IF;

    SELECT * INTO q FROM public.quizzes WHERE id = p_id AND is_mock FOR UPDATE;
    IF NOT FOUND OR NOT (v_role = 'admin' OR q.created_by = v_uid OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;
    IF q.batch_id <> p_batch_id THEN RAISE EXCEPTION 'A mock test cannot move to another batch'; END IF;
    IF EXISTS (SELECT 1 FROM public.mock_attempts WHERE quiz_id = q.id) THEN
        UPDATE public.quizzes
           SET title = trim(p_title), description = NULLIF(trim(COALESCE(p_description, '')), ''),
               opens_at = p_opens_at, closes_at = p_closes_at
         WHERE id = q.id;
        -- Extending the window must not leave attempts that started under the old one with a shorter deadline.
        UPDATE public.mock_attempts a
           SET deadline_at = LEAST(a.started_at + make_interval(mins => q.duration_minutes), COALESCE(p_closes_at, 'infinity'::timestamptz))
         WHERE a.quiz_id = q.id AND a.submitted_at IS NULL;
        UPDATE public.exams SET name = trim(p_title) WHERE id = q.exam_id;
    ELSE
        UPDATE public.quizzes
           SET title = trim(p_title), description = NULLIF(trim(COALESCE(p_description, '')), ''),
               questions = p_questions, max_score = v_max, duration_minutes = p_duration, student_ids = p_student_ids,
               sections = p_sections, negative_marking = p_negative, shuffle = COALESCE(p_shuffle, false),
               opens_at = p_opens_at, closes_at = p_closes_at
         WHERE id = q.id;
        UPDATE public.exams SET name = trim(p_title), total_marks = v_max,
               exam_date = COALESCE((p_opens_at AT TIME ZONE 'Asia/Kolkata')::date, exam_date)
         WHERE id = q.exam_id;
    END IF;
    RETURN q.id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

CREATE OR REPLACE FUNCTION public.mock_delete_test(p_id UUID)
RETURNS VOID AS $$
DECLARE
    q public.quizzes;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_id AND is_mock;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid()) THEN
        RAISE EXCEPTION 'Only the tutor who created this mock test (or an admin) can delete it';
    END IF;
    DELETE FROM public.quizzes WHERE id = q.id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Tutor / admin list with live attempt counts.
CREATE OR REPLACE FUNCTION public.mock_tutor_list()
RETURNS TABLE (
    id UUID, batch_id UUID, batch_name TEXT, title TEXT, description TEXT, duration_minutes INTEGER,
    question_count INTEGER, max_score NUMERIC, negative_marking NUMERIC, shuffle BOOLEAN, sections JSONB,
    opens_at TIMESTAMPTZ, closes_at TIMESTAMPTZ, created_at TIMESTAMPTZ, created_by UUID, student_ids UUID[],
    assigned INTEGER, started INTEGER, submitted INTEGER, avg_score NUMERIC, top_score NUMERIC
) AS $$
DECLARE
    v_role TEXT := public.get_auth_role();
BEGIN
    IF v_role NOT IN ('admin', 'tutor') THEN RAISE EXCEPTION 'Not allowed'; END IF;
    RETURN QUERY
    SELECT q.id, q.batch_id, b.name, q.title, q.description, q.duration_minutes, jsonb_array_length(q.questions),
           q.max_score::numeric, q.negative_marking, q.shuffle, q.sections, q.opens_at, q.closes_at, q.created_at,
           q.created_by, q.student_ids,
           COALESCE(cardinality(q.student_ids),
                    (SELECT count(*)::int FROM public.enrollments e WHERE e.batch_id = q.batch_id AND e.is_active)),
           st.started, st.submitted, st.avg_score, st.top_score
      FROM public.quizzes q
      JOIN public.batches b ON b.id = q.batch_id
      LEFT JOIN LATERAL (
          SELECT count(*)::int AS started, count(*) FILTER (WHERE a.submitted_at IS NOT NULL)::int AS submitted,
                 avg(a.score) FILTER (WHERE a.submitted_at IS NOT NULL) AS avg_score,
                 max(a.score) FILTER (WHERE a.submitted_at IS NOT NULL) AS top_score
            FROM public.mock_attempts a WHERE a.quiz_id = q.id
      ) st ON true
     WHERE q.is_mock AND (v_role = 'admin' OR public.is_tutor_of_batch(q.batch_id) OR q.created_by = auth.uid())
     ORDER BY COALESCE(q.opens_at, q.created_at) DESC
     LIMIT 100;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Full mock (with key) for the tutor editor.
CREATE OR REPLACE FUNCTION public.mock_tutor_get(p_id UUID)
RETURNS JSONB AS $$
DECLARE
    q public.quizzes;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_id AND is_mock;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid() OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;
    RETURN jsonb_build_object(
        'id', q.id, 'batch_id', q.batch_id, 'title', q.title, 'description', q.description, 'questions', q.questions,
        'sections', q.sections, 'duration_minutes', q.duration_minutes, 'negative_marking', q.negative_marking,
        'shuffle', q.shuffle, 'opens_at', q.opens_at, 'closes_at', q.closes_at, 'student_ids', to_jsonb(q.student_ids),
        'locked', EXISTS (SELECT 1 FROM public.mock_attempts WHERE quiz_id = q.id));
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- One row per assigned student (plus anyone who attempted). Finalises expired attempts first.
CREATE OR REPLACE FUNCTION public.mock_tutor_results(p_quiz_id UUID)
RETURNS TABLE (
    student_id UUID, student_name TEXT, started_at TIMESTAMPTZ, deadline_at TIMESTAMPTZ, submitted_at TIMESTAMPTZ,
    auto_submitted BOOLEAN, score NUMERIC, max_score NUMERIC, correct INTEGER, wrong INTEGER, unattempted INTEGER
) AS $$
DECLARE
    q public.quizzes;
    r RECORD;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_mock;
    IF NOT FOUND OR NOT (public.get_auth_role() = 'admin' OR q.created_by = auth.uid() OR public.is_tutor_of_batch(q.batch_id)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;
    FOR r IN SELECT a.id, a.answers FROM public.mock_attempts a
              WHERE a.quiz_id = q.id AND a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds'
    LOOP
        PERFORM public.mock_finalize(r.id, r.answers, true);
    END LOOP;
    RETURN QUERY
    SELECT p.id, COALESCE(NULLIF(trim(p.full_name), ''), p.email), a.started_at, a.deadline_at, a.submitted_at,
           COALESCE(a.auto_submitted, false), a.score, a.max_score, a.correct, a.wrong, a.unattempted
      FROM (
          SELECT e.student_id FROM public.enrollments e
           WHERE e.batch_id = q.batch_id AND e.is_active AND (q.student_ids IS NULL OR e.student_id = ANY (q.student_ids))
          UNION
          SELECT a2.student_id FROM public.mock_attempts a2 WHERE a2.quiz_id = q.id
      ) s
      JOIN public.profiles p ON p.id = s.student_id
      LEFT JOIN public.mock_attempts a ON a.quiz_id = q.id AND a.student_id = s.student_id
     ORDER BY a.score DESC NULLS LAST, 2;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Student list: assigned mocks with window + attempt state.
CREATE OR REPLACE FUNCTION public.mock_student_list()
RETURNS TABLE (
    id UUID, batch_id UUID, batch_name TEXT, title TEXT, description TEXT, duration_minutes INTEGER,
    question_count INTEGER, max_score NUMERIC, negative_marking NUMERIC, sections JSONB,
    opens_at TIMESTAMPTZ, closes_at TIMESTAMPTZ, created_at TIMESTAMPTZ,
    started_at TIMESTAMPTZ, deadline_at TIMESTAMPTZ, submitted_at TIMESTAMPTZ, score NUMERIC, server_now TIMESTAMPTZ
) AS $$
    SELECT q.id, q.batch_id, b.name, q.title, q.description, q.duration_minutes, jsonb_array_length(q.questions),
           q.max_score::numeric, q.negative_marking, q.sections, q.opens_at, q.closes_at, q.created_at,
           a.started_at, a.deadline_at, a.submitted_at, a.score, now()
      FROM public.quizzes q
      JOIN public.enrollments e ON e.batch_id = q.batch_id AND e.student_id = (select auth.uid()) AND e.is_active
      JOIN public.batches b ON b.id = q.batch_id
      LEFT JOIN public.mock_attempts a ON a.quiz_id = q.id AND a.student_id = (select auth.uid())
     WHERE q.is_mock AND (q.student_ids IS NULL OR (select auth.uid()) = ANY (q.student_ids))
     ORDER BY COALESCE(q.opens_at, q.created_at) DESC
     LIMIT 100
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public;

-- Start or resume. Time is server-authoritative: deadline = min(start + duration, window close), fixed at start.
-- The answer key and explanations are never sent while attempting.
CREATE OR REPLACE FUNCTION public.mock_open(p_quiz_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    q public.quizzes;
    a public.mock_attempts;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_mock;
    IF NOT FOUND
       OR NOT EXISTS (SELECT 1 FROM public.enrollments WHERE batch_id = q.batch_id AND student_id = v_uid AND is_active)
       OR NOT (q.student_ids IS NULL OR v_uid = ANY (q.student_ids)) THEN
        RAISE EXCEPTION 'Mock test not found';
    END IF;

    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = q.id AND student_id = v_uid;
    IF NOT FOUND THEN
        IF q.opens_at IS NOT NULL AND now() < q.opens_at THEN
            RAISE EXCEPTION 'This mock test opens on %', to_char(q.opens_at AT TIME ZONE 'Asia/Kolkata', 'DD Mon, HH12:MI AM');
        END IF;
        IF q.closes_at IS NOT NULL AND now() >= q.closes_at THEN
            RAISE EXCEPTION 'The window for this mock test has closed';
        END IF;
        INSERT INTO public.mock_attempts (quiz_id, student_id, deadline_at, question_order)
        VALUES (q.id, v_uid,
                LEAST(now() + make_interval(mins => q.duration_minutes), COALESCE(q.closes_at, 'infinity'::timestamptz)),
                public.mock_build_order(jsonb_array_length(q.questions), q.sections, q.shuffle))
        ON CONFLICT (quiz_id, student_id) DO NOTHING;
        SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = q.id AND student_id = v_uid;
    END IF;

    IF a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds' THEN
        PERFORM public.mock_finalize(a.id, a.answers, true);
        SELECT * INTO a FROM public.mock_attempts WHERE id = a.id;
    END IF;

    RETURN jsonb_build_object(
        'id', q.id, 'title', q.title, 'description', q.description, 'duration_minutes', q.duration_minutes,
        'negative_marking', q.negative_marking, 'sections', q.sections, 'max_score', q.max_score,
        'started_at', a.started_at, 'deadline_at', a.deadline_at, 'submitted_at', a.submitted_at,
        'server_now', now(), 'answers', a.answers, 'order', to_jsonb(a.question_order),
        'questions', CASE WHEN a.submitted_at IS NULL
            THEN (SELECT jsonb_agg(CASE WHEN jsonb_typeof(x) = 'object' THEN x - 'correctIndex' - 'explanation' ELSE x END ORDER BY i)
                    FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i))
            ELSE '[]'::jsonb END
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Autosave (every answer change). After the deadline (+20 s network grace) the stored answers are graded instead.
CREATE OR REPLACE FUNCTION public.mock_save(p_quiz_id UUID, p_answers JSONB)
RETURNS JSONB AS $$
DECLARE
    a public.mock_attempts;
BEGIN
    IF p_answers IS NULL OR jsonb_typeof(p_answers) <> 'object' THEN RAISE EXCEPTION 'Invalid answers'; END IF;
    IF length(p_answers::text) > 200000 THEN RAISE EXCEPTION 'Answers too large'; END IF;
    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = p_quiz_id AND student_id = auth.uid();
    IF NOT FOUND THEN RAISE EXCEPTION 'Start the mock test first'; END IF;
    IF a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds' THEN
        PERFORM public.mock_finalize(a.id, a.answers, true);
        RETURN jsonb_build_object('submitted', true, 'server_now', now());
    END IF;
    IF a.submitted_at IS NOT NULL THEN RETURN jsonb_build_object('submitted', true, 'server_now', now()); END IF;
    UPDATE public.mock_attempts SET answers = p_answers WHERE id = a.id AND submitted_at IS NULL;
    RETURN jsonb_build_object('submitted', false, 'server_now', now(), 'deadline_at', a.deadline_at);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Result payload. Key / explanations / per-question verdicts only once the window has closed (or for staff),
-- so early finishers cannot leak answers to classmates still writing. Scores of all submitted attempts are returned
-- anonymised so the app can compute rank / percentile / topper / average.
CREATE OR REPLACE FUNCTION public.mock_result(p_quiz_id UUID, p_student_id UUID DEFAULT NULL)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_sid UUID := COALESCE(p_student_id, auth.uid());
    q public.quizzes;
    a public.mock_attempts;
    v_staff BOOLEAN;
    v_key BOOLEAN;
BEGIN
    SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id AND is_mock;
    IF NOT FOUND THEN RAISE EXCEPTION 'Mock test not found'; END IF;
    v_staff := public.get_auth_role() = 'admin' OR q.created_by = v_uid OR public.is_tutor_of_batch(q.batch_id);
    IF NOT (v_sid = v_uid OR v_staff OR public.is_parent_of(v_sid)) THEN RAISE EXCEPTION 'Not allowed'; END IF;

    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = q.id AND student_id = v_sid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Not attempted yet'; END IF;
    IF a.submitted_at IS NULL AND now() > a.deadline_at + interval '20 seconds' THEN
        PERFORM public.mock_finalize(a.id, a.answers, true);
        SELECT * INTO a FROM public.mock_attempts WHERE id = a.id;
    END IF;
    IF a.submitted_at IS NULL THEN RAISE EXCEPTION 'The result is ready once the test is submitted'; END IF;
    v_key := v_staff OR q.closes_at IS NULL OR now() >= q.closes_at;

    RETURN jsonb_build_object(
        'quiz_id', q.id, 'title', q.title, 'student_id', v_sid,
        'student_name', (SELECT COALESCE(NULLIF(trim(full_name), ''), email) FROM public.profiles WHERE id = v_sid),
        'duration_minutes', q.duration_minutes, 'negative_marking', q.negative_marking, 'sections', q.sections,
        'started_at', a.started_at, 'submitted_at', a.submitted_at, 'auto_submitted', a.auto_submitted,
        'score', a.score, 'max_score', a.max_score, 'correct', a.correct, 'wrong', a.wrong, 'unattempted', a.unattempted,
        'answers', a.answers, 'order', to_jsonb(a.question_order), 'closes_at', q.closes_at, 'key_visible', v_key,
        'questions', CASE WHEN v_key THEN q.questions
            ELSE (SELECT jsonb_agg(CASE WHEN jsonb_typeof(x) = 'object' THEN x - 'correctIndex' - 'explanation' ELSE x END ORDER BY i)
                    FROM jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i)) END,
        'scores', (SELECT COALESCE(jsonb_agg(s.score ORDER BY s.score DESC), '[]'::jsonb)
                     FROM (SELECT m.score FROM public.mock_attempts m
                            WHERE m.quiz_id = q.id AND m.submitted_at IS NOT NULL ORDER BY m.score DESC LIMIT 5000) s)
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Submit (manual or the client's auto-submit at 0:00). Past the grace window the autosaved answers are graded.
CREATE OR REPLACE FUNCTION public.mock_submit(p_quiz_id UUID, p_answers JSONB, p_auto BOOLEAN DEFAULT false)
RETURNS JSONB AS $$
DECLARE
    a public.mock_attempts;
BEGIN
    SELECT * INTO a FROM public.mock_attempts WHERE quiz_id = p_quiz_id AND student_id = auth.uid();
    IF NOT FOUND THEN RAISE EXCEPTION 'Start the mock test first'; END IF;
    IF a.submitted_at IS NULL THEN
        IF now() > a.deadline_at + interval '20 seconds' THEN
            PERFORM public.mock_finalize(a.id, a.answers, true);
        ELSE
            IF p_answers IS NOT NULL AND (jsonb_typeof(p_answers) <> 'object' OR length(p_answers::text) > 200000) THEN
                RAISE EXCEPTION 'Invalid answers';
            END IF;
            PERFORM public.mock_finalize(a.id, COALESCE(p_answers, a.answers), COALESCE(p_auto, false) OR now() >= a.deadline_at);
        END IF;
    END IF;
    RETURN public.mock_result(p_quiz_id, NULL);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ==========================================================================================
-- 4. MASTERY (T4) — per student per chapter, earned vs possible
-- ==========================================================================================
-- Sources: marked exams tagged with a chapter (score / total_marks), online quiz questions (per-question correctness,
-- question tag else the quiz's exam tag) and mock test questions. Exams that belong to a quiz / mock are counted per
-- question only, never twice. Internal (not granted).
CREATE OR REPLACE FUNCTION public.learning_mastery_rows(p_batch_ids UUID[], p_student_ids UUID[])
RETURNS TABLE (student_id UUID, chapter_id UUID, earned NUMERIC, possible NUMERIC)
AS $$
    WITH ch AS (SELECT c.id FROM public.syllabus_chapters c WHERE c.batch_id = ANY (p_batch_ids)),
    qs AS (
        SELECT q.id AS quiz_id, q.is_mock, t.i, t.x ->> 'correctIndex' AS ci,
               GREATEST(COALESCE(public.learning_num(t.x ->> 'points'), 1), 1) AS pts,
               COALESCE(public.learning_uuid(t.x ->> 'chapter_id'), qe.chapter_id) AS chapter_id
          FROM public.quizzes q
          LEFT JOIN public.exams qe ON qe.id = q.exam_id
          CROSS JOIN LATERAL jsonb_array_elements(q.questions) WITH ORDINALITY t(x, i)
         WHERE q.batch_id = ANY (p_batch_ids) AND jsonb_typeof(t.x) = 'object'
    ),
    parts AS (
        SELECT m.student_id, e.chapter_id, m.score::numeric AS earned, e.total_marks::numeric AS possible
          FROM public.exams e
          JOIN public.marks m ON m.exam_id = e.id
         WHERE e.chapter_id IN (SELECT id FROM ch) AND COALESCE(e.total_marks, 0) > 0
           AND m.student_id = ANY (p_student_ids)
           AND NOT EXISTS (SELECT 1 FROM public.quizzes qz WHERE qz.exam_id = e.id)
        UNION ALL
        SELECT s.student_id, qs.chapter_id,
               CASE WHEN (s.answers ->> (qs.i - 1)::int) = qs.ci THEN qs.pts ELSE 0 END, qs.pts
          FROM qs
          JOIN public.quiz_submissions s ON s.quiz_id = qs.quiz_id AND s.submitted_at IS NOT NULL
         WHERE NOT qs.is_mock AND qs.chapter_id IN (SELECT id FROM ch) AND s.student_id = ANY (p_student_ids)
           AND jsonb_typeof(s.answers) = 'array'
        UNION ALL
        SELECT a.student_id, qs.chapter_id,
               CASE WHEN (a.answers -> (qs.i - 1)::text ->> 'choice') = qs.ci THEN qs.pts ELSE 0 END, qs.pts
          FROM qs
          JOIN public.mock_attempts a ON a.quiz_id = qs.quiz_id AND a.submitted_at IS NOT NULL
         WHERE qs.is_mock AND qs.chapter_id IN (SELECT id FROM ch) AND a.student_id = ANY (p_student_ids)
    )
    SELECT parts.student_id, parts.chapter_id, sum(parts.earned), sum(parts.possible)
      FROM parts
     GROUP BY parts.student_id, parts.chapter_id
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public;
REVOKE ALL ON FUNCTION public.learning_mastery_rows(UUID[], UUID[]) FROM PUBLIC, anon, authenticated;

-- Heatmap payload for one batch (tutor of the batch / admin).
CREATE OR REPLACE FUNCTION public.learning_batch_mastery(p_batch_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_students UUID[];
BEGIN
    IF NOT (public.get_auth_role() = 'admin' OR public.is_tutor_of_batch(p_batch_id)) THEN RAISE EXCEPTION 'Not allowed'; END IF;
    SELECT COALESCE(array_agg(e.student_id), '{}') INTO v_students
      FROM public.enrollments e WHERE e.batch_id = p_batch_id AND e.is_active;
    RETURN jsonb_build_object(
        'chapters', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'subject', c.subject,
                                     'chapter_no', c.chapter_no, 'covered_at', c.covered_at) ORDER BY c.sort, c.created_at), '[]'::jsonb)
                       FROM public.syllabus_chapters c WHERE c.batch_id = p_batch_id),
        'students', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id, 'name', COALESCE(NULLIF(trim(p.full_name), ''), p.email))
                                     ORDER BY COALESCE(NULLIF(trim(p.full_name), ''), p.email)), '[]'::jsonb)
                       FROM public.profiles p WHERE p.id = ANY (v_students)),
        'cells', (SELECT COALESCE(jsonb_agg(jsonb_build_object('s', r.student_id, 'c', r.chapter_id, 'e', r.earned, 'p', r.possible)), '[]'::jsonb)
                    FROM public.learning_mastery_rows(ARRAY[p_batch_id], v_students) r WHERE r.possible > 0)
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

-- Practice pool: tagged questions for the chosen chapters from quizzes / mocks the caller can see. A chapter with the
-- same title (and subject) in another batch counts too, so a syllabus copied between batches shares one bank.
-- Returned questions are re-tagged with the chosen chapter id.
CREATE OR REPLACE FUNCTION public.learning_practice_pool(p_chapter_ids UUID[], p_limit INTEGER DEFAULT 60)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT := public.get_auth_role();
BEGIN
    IF v_role NOT IN ('admin', 'tutor') THEN RAISE EXCEPTION 'Not allowed'; END IF;
    RETURN (
        WITH sel AS (
            SELECT c.id, lower(trim(c.title)) AS t, lower(trim(COALESCE(c.subject, ''))) AS s
              FROM public.syllabus_chapters c
             WHERE c.id = ANY (p_chapter_ids) AND (v_role = 'admin' OR public.is_tutor_of_batch(c.batch_id))
        ),
        alias AS (
            SELECT c.id AS alias_id, sel.id AS target_id
              FROM public.syllabus_chapters c
              JOIN sel ON lower(trim(c.title)) = sel.t AND lower(trim(COALESCE(c.subject, ''))) = sel.s
        ),
        visible AS (
            SELECT q.id, q.questions, q.exam_id, q.created_at
              FROM public.quizzes q
             WHERE v_role = 'admin' OR q.created_by = v_uid OR public.is_tutor_of_batch(q.batch_id)
             ORDER BY q.created_at DESC
             LIMIT 400
        ),
        cand AS (
            SELECT DISTINCT ON (lower(regexp_replace(t.x ->> 'prompt', '\s+', ' ', 'g')))
                   jsonb_set(t.x, '{chapter_id}', to_jsonb(al.target_id::text)) AS q, v.created_at
              FROM visible v
              LEFT JOIN public.exams e ON e.id = v.exam_id
              CROSS JOIN LATERAL jsonb_array_elements(v.questions) t(x)
              JOIN alias al ON al.alias_id = COALESCE(public.learning_uuid(t.x ->> 'chapter_id'), e.chapter_id)
             WHERE jsonb_typeof(t.x) = 'object' AND length(trim(COALESCE(t.x ->> 'prompt', ''))) > 0
             ORDER BY lower(regexp_replace(t.x ->> 'prompt', '\s+', ' ', 'g')), v.created_at DESC
        )
        SELECT COALESCE(jsonb_agg(c.q), '[]'::jsonb)
          FROM (SELECT cand.q FROM cand ORDER BY cand.created_at DESC LIMIT GREATEST(LEAST(COALESCE(p_limit, 60), 200), 1)) c
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

-- ==========================================================================================
-- 5. PROGRESS INSIGHTS (S5) — one bounded payload for a student
-- ==========================================================================================
-- Allowed: the student, a linked parent, a tutor of one of the student's batches, an admin.
CREATE OR REPLACE FUNCTION public.learning_student_insights(p_student_id UUID)
RETURNS JSONB AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_batches UUID[];
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
    IF p_student_id IS NULL OR NOT (
        p_student_id = v_uid
        OR public.get_auth_role() = 'admin'
        OR public.is_parent_of(p_student_id)
        OR EXISTS (SELECT 1 FROM public.batch_tutors bt JOIN public.enrollments e ON e.batch_id = bt.batch_id AND e.is_active
                    WHERE bt.tutor_id = v_uid AND e.student_id = p_student_id)
    ) THEN
        RAISE EXCEPTION 'Not allowed';
    END IF;
    SELECT COALESCE(array_agg(e.batch_id), '{}') INTO v_batches
      FROM public.enrollments e WHERE e.student_id = p_student_id AND e.is_active;

    RETURN jsonb_build_object(
        'student_id', p_student_id,
        'today', v_today,
        'batches', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'subject', b.subject) ORDER BY b.name), '[]'::jsonb)
                      FROM public.batches b WHERE b.id = ANY (v_batches)),
        -- Last 24 marked exams with class context (rank = 1 + students who scored higher).
        'exams', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.exam_date, x.created_at), '[]'::jsonb) FROM (
            SELECT e.id, e.name, e.exam_date, e.created_at, e.total_marks, e.batch_id, e.chapter_id, m.score,
                   st.class_size, st.rank, st.class_avg, st.top_score
              FROM public.marks m
              JOIN public.exams e ON e.id = m.exam_id
              CROSS JOIN LATERAL (
                  SELECT count(*)::int AS class_size,
                         (1 + count(*) FILTER (WHERE m2.score > m.score))::int AS rank,
                         round(avg(m2.score), 2) AS class_avg,
                         max(m2.score) AS top_score
                    FROM public.marks m2 WHERE m2.exam_id = e.id
              ) st
             WHERE m.student_id = p_student_id AND COALESCE(e.total_marks, 0) > 0
             ORDER BY e.exam_date DESC, e.created_at DESC
             LIMIT 24) x),
        -- Attendance per month, last 6 months (late counts as attended).
        'attendance', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.month), '[]'::jsonb) FROM (
            SELECT to_char(date_trunc('month', a.date), 'YYYY-MM') AS month,
                   count(*) FILTER (WHERE a.status::text IN ('present', 'late'))::int AS attended,
                   count(*)::int AS total
              FROM public.attendance a
             WHERE a.student_id = p_student_id AND a.date >= (date_trunc('month', v_today) - interval '5 months')::date
             GROUP BY 1) x),
        -- Homework due in the last 90 days.
        'homework', (SELECT jsonb_build_object(
                         'due', count(*)::int,
                         'on_time', count(*) FILTER (WHERE hs.submitted_at IS NOT NULL AND hs.submitted_at <= h.due_date)::int,
                         'late', count(*) FILTER (WHERE hs.submitted_at > h.due_date)::int)
                       FROM public.homework h
                       LEFT JOIN public.homework_submissions hs ON hs.homework_id = h.id AND hs.student_id = p_student_id
                      WHERE h.batch_id = ANY (v_batches) AND (h.student_id IS NULL OR h.student_id = p_student_id)
                        AND h.due_date IS NOT NULL AND h.due_date < now() AND h.due_date >= now() - interval '90 days'),
        'chapters', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', c.id, 'batch_id', c.batch_id, 'title', c.title, 'subject', c.subject,
                                     'chapter_no', c.chapter_no, 'planned_start', c.planned_start, 'planned_end', c.planned_end,
                                     'covered_at', c.covered_at, 'sort', c.sort) ORDER BY c.batch_id, c.sort, c.created_at), '[]'::jsonb)
                       FROM (SELECT * FROM public.syllabus_chapters WHERE batch_id = ANY (v_batches) ORDER BY sort LIMIT 400) c),
        'mastery', (SELECT COALESCE(jsonb_agg(jsonb_build_object('c', r.chapter_id, 'e', r.earned, 'p', r.possible)), '[]'::jsonb)
                      FROM public.learning_mastery_rows(v_batches, ARRAY[p_student_id]) r WHERE r.possible > 0)
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

-- ==========================================================================================
-- 6. Grants
-- ==========================================================================================
GRANT SELECT, INSERT, UPDATE, DELETE ON public.syllabus_chapters TO authenticated;
GRANT SELECT ON public.mock_attempts TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.mock_attempts FROM anon, authenticated;

REVOKE ALL ON FUNCTION public.mock_build_order(INTEGER, JSONB, BOOLEAN) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.mock_save_test(UUID, UUID, TEXT, TEXT, JSONB, JSONB, INTEGER, NUMERIC, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, UUID[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_delete_test(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_tutor_list() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_tutor_get(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_tutor_results(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_student_list() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_open(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_save(UUID, JSONB) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_submit(UUID, JSONB, BOOLEAN) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mock_result(UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.learning_batch_mastery(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.learning_practice_pool(UUID[], INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.learning_student_insights(UUID) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.mock_save_test(UUID, UUID, TEXT, TEXT, JSONB, JSONB, INTEGER, NUMERIC, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, UUID[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_delete_test(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_tutor_list() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_tutor_get(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_tutor_results(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_student_list() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_open(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_save(UUID, JSONB) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_submit(UUID, JSONB, BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mock_result(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.learning_batch_mastery(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.learning_practice_pool(UUID[], INTEGER) TO authenticated;
GRANT EXECUTE ON FUNCTION public.learning_student_insights(UUID) TO authenticated;

NOTIFY pgrst, 'reload schema';


-- ===================== 20261006_engagement.sql =====================
-- v4.0 Engagement: streaks & reward points (S10), marketing kit (A8: toppers page consent, referrals, Google review
-- requests, app_settings) and certificates (A9). Idempotent. Apply via Supabase SQL Editor.
-- Requires: 20260920_mobile_parity_fixes.sql (is_parent_of), 20260912_quizzes_doubts.sql (quizzes),
--           20261002_student_achievements.sql (optional: streak milestones are also recorded as achievements).
--
-- Points are awarded SERVER-SIDE ONLY: triggers on attendance / homework_submissions / quiz_submissions / marks and
-- the RPCs below. Clients can read their own ledger but never write it. Every award is idempotent through
-- UNIQUE (student_id, reason, ref_id), so a re-saved register or a re-graded quiz never pays twice.
--
--   attendance present          +2   (ref = attendance row; removed again if the register is corrected to absent/late)
--   homework submitted on time  +5   (ref = homework; on time = submitted on or before the due date, IST)
--   quiz submitted              +2 / +5 (>=50%) / +7 (>=75%) / +10 (>=90%)   (ref = quiz)
--   test mark >= 90%            +10  (ref = exam; removed if the mark is corrected below 90%)
--   daily app activity          +1   (record_daily_activity(), once per IST day; also keeps the streak)
--   streak milestones           +20 (7 days) / +50 (30) / +150 (100)
--   weekly challenge completed  admin-defined bonus
--   referral                    +100 to the referrer, +25 welcome bonus to the new student

-- ============================================================================================================
-- 0. Who may read a student's engagement data: the student, a linked parent, a tutor of one of their batches, admin.
-- ============================================================================================================
CREATE OR REPLACE FUNCTION public.engagement_can_view(p_student UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
    SELECT p_student IS NOT NULL AND (
        p_student = (select auth.uid())
        OR COALESCE(public.get_auth_role()::text = 'admin', false)
        OR EXISTS (SELECT 1 FROM public.parent_student ps WHERE ps.parent_id = (select auth.uid()) AND ps.student_id = p_student)
        OR EXISTS (
            SELECT 1 FROM public.enrollments e JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
             WHERE e.student_id = p_student AND e.is_active AND bt.tutor_id = (select auth.uid())
        )
    );
$$;
REVOKE ALL ON FUNCTION public.engagement_can_view(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.engagement_can_view(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.engagement_is_admin()
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT COALESCE(public.get_auth_role()::text = 'admin', false); $$;
REVOKE ALL ON FUNCTION public.engagement_is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.engagement_is_admin() TO authenticated;

-- ============================================================================================================
-- 1. TABLES
-- ============================================================================================================
CREATE TABLE IF NOT EXISTS public.points_ledger (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    points INTEGER NOT NULL CHECK (points <> 0 AND points BETWEEN -100000 AND 100000),
    reason TEXT NOT NULL CHECK (reason IN ('attendance', 'homework', 'quiz', 'marks', 'daily', 'streak_bonus', 'challenge',
                                           'redeem', 'refund', 'manual', 'referral')),
    -- What the points are for (attendance id, homework id, IST date, redemption id ...). Unique per reason.
    ref_id TEXT NOT NULL DEFAULT '',
    note TEXT CHECK (note IS NULL OR length(note) <= 200),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (student_id, reason, ref_id)
);
CREATE INDEX IF NOT EXISTS idx_points_ledger_student_created ON public.points_ledger(student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_points_ledger_created ON public.points_ledger(created_at DESC);

CREATE TABLE IF NOT EXISTS public.student_streaks (
    student_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
    current_streak INTEGER NOT NULL DEFAULT 0 CHECK (current_streak >= 0),
    longest_streak INTEGER NOT NULL DEFAULT 0 CHECK (longest_streak >= 0),
    last_active_date DATE,
    -- One free freeze per IST week (Monday start). It bridges ONE missed day automatically.
    freeze_tokens INTEGER NOT NULL DEFAULT 1 CHECK (freeze_tokens BETWEEN 0 AND 5),
    freeze_week DATE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.student_activity_days (
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    day DATE NOT NULL,
    frozen BOOLEAN NOT NULL DEFAULT false, -- a missed day bridged by a freeze token
    PRIMARY KEY (student_id, day)
);

CREATE TABLE IF NOT EXISTS public.weekly_challenges (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 3 AND 80),
    description TEXT CHECK (description IS NULL OR length(description) <= 300),
    -- homework_all: every homework due this week submitted | attendance_all: no absence and >= target classes
    -- quiz_count: >= target quizzes submitted | active_days: >= target active days | points_earned: >= target points
    kind TEXT NOT NULL CHECK (kind IN ('homework_all', 'attendance_all', 'quiz_count', 'active_days', 'points_earned')),
    target INTEGER NOT NULL DEFAULT 1 CHECK (target BETWEEN 1 AND 1000),
    bonus_points INTEGER NOT NULL CHECK (bonus_points BETWEEN 1 AND 1000),
    batch_id UUID REFERENCES public.batches(id) ON DELETE CASCADE, -- NULL = every student
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.reward_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (length(trim(name)) BETWEEN 2 AND 80),
    description TEXT CHECK (description IS NULL OR length(description) <= 300),
    image_url TEXT CHECK (image_url IS NULL OR image_url ~* '^https://'),
    cost_points INTEGER NOT NULL CHECK (cost_points BETWEEN 1 AND 100000),
    stock INTEGER CHECK (stock IS NULL OR stock >= 0), -- NULL = unlimited
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.reward_redemptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    item_id UUID REFERENCES public.reward_items(id) ON DELETE SET NULL,
    item_name TEXT NOT NULL,
    cost_points INTEGER NOT NULL CHECK (cost_points > 0),
    status TEXT NOT NULL DEFAULT 'requested' CHECK (status IN ('requested', 'approved', 'fulfilled', 'rejected', 'cancelled')),
    note TEXT CHECK (note IS NULL OR length(note) <= 200),
    decided_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    decided_at TIMESTAMPTZ,
    fulfilled_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_reward_redemptions_student ON public.reward_redemptions(student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reward_redemptions_status ON public.reward_redemptions(status, created_at);

-- Small key-value store for admin settings (google_review_link, ...).
CREATE TABLE IF NOT EXISTS public.app_settings (
    key TEXT PRIMARY KEY CHECK (key ~ '^[a-z0-9_.-]{1,64}$'),
    value TEXT CHECK (value IS NULL OR length(value) <= 2000),
    updated_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Family consent for the public toppers page (recorded by the admin).
CREATE TABLE IF NOT EXISTS public.marketing_consents (
    student_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
    show_on_toppers BOOLEAN NOT NULL DEFAULT false,
    show_photo BOOLEAN NOT NULL DEFAULT false,
    updated_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.referral_codes (
    code TEXT PRIMARY KEY CHECK (code ~ '^[A-Z0-9]{6}$'),
    owner_id UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
    uses INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.referral_uses (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT NOT NULL REFERENCES public.referral_codes(code) ON DELETE CASCADE,
    referrer_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    new_student_id UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
    rewarded_student_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    points INTEGER NOT NULL DEFAULT 0,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_referral_uses_referrer ON public.referral_uses(referrer_id);

-- Google review asks the admin sent (so the same family is not asked again within 90 days).
CREATE TABLE IF NOT EXISTS public.review_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    channel TEXT NOT NULL CHECK (channel IN ('whatsapp', 'push')),
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_review_requests_student ON public.review_requests(student_id, created_at DESC);

CREATE SEQUENCE IF NOT EXISTS public.certificate_number_seq;
CREATE TABLE IF NOT EXISTS public.certificates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    number TEXT NOT NULL UNIQUE DEFAULT ('SVR-' || to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY') || '-'
                                         || lpad(nextval('public.certificate_number_seq')::text, 5, '0')),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    student_name TEXT NOT NULL CHECK (length(trim(student_name)) BETWEEN 1 AND 120), -- as printed
    type TEXT NOT NULL CHECK (type IN ('completion', 'achievement', 'topper', 'participation')),
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 3 AND 120),
    description TEXT CHECK (description IS NULL OR length(description) <= 300),
    issued_on DATE NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Kolkata')::date,
    issued_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    revoked BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_certificates_student ON public.certificates(student_id);
CREATE INDEX IF NOT EXISTS idx_certificates_created ON public.certificates(created_at DESC);

-- ============================================================================================================
-- 2. RLS
-- ============================================================================================================
ALTER TABLE public.points_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_streaks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_activity_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.weekly_challenges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reward_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reward_redemptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.marketing_consents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.referral_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.referral_uses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.review_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.certificates ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "View points ledger" ON public.points_ledger;
CREATE POLICY "View points ledger" ON public.points_ledger FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "View streaks" ON public.student_streaks;
CREATE POLICY "View streaks" ON public.student_streaks FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "View activity days" ON public.student_activity_days;
CREATE POLICY "View activity days" ON public.student_activity_days FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "View challenges" ON public.weekly_challenges;
CREATE POLICY "View challenges" ON public.weekly_challenges FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins manage challenges" ON public.weekly_challenges;
CREATE POLICY "Admins manage challenges" ON public.weekly_challenges FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View reward items" ON public.reward_items;
CREATE POLICY "View reward items" ON public.reward_items FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins manage reward items" ON public.reward_items;
CREATE POLICY "Admins manage reward items" ON public.reward_items FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View redemptions" ON public.reward_redemptions;
CREATE POLICY "View redemptions" ON public.reward_redemptions FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "Admins manage app settings" ON public.app_settings;
CREATE POLICY "Admins manage app settings" ON public.app_settings FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View marketing consent" ON public.marketing_consents;
CREATE POLICY "View marketing consent" ON public.marketing_consents FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));
DROP POLICY IF EXISTS "Admins manage marketing consent" ON public.marketing_consents;
CREATE POLICY "Admins manage marketing consent" ON public.marketing_consents FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View own referral code" ON public.referral_codes;
CREATE POLICY "View own referral code" ON public.referral_codes FOR SELECT TO authenticated
    USING (owner_id = (select auth.uid()) OR public.engagement_is_admin());

DROP POLICY IF EXISTS "View referral uses" ON public.referral_uses;
CREATE POLICY "View referral uses" ON public.referral_uses FOR SELECT TO authenticated
    USING (referrer_id = (select auth.uid()) OR public.engagement_is_admin());

DROP POLICY IF EXISTS "Admins manage review requests" ON public.review_requests;
CREATE POLICY "Admins manage review requests" ON public.review_requests FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View certificates" ON public.certificates;
CREATE POLICY "View certificates" ON public.certificates FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));
DROP POLICY IF EXISTS "Admins manage certificates" ON public.certificates;
CREATE POLICY "Admins manage certificates" ON public.certificates FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

-- Explicit privileges (Supabase's default ACL grants anon/authenticated everything on new tables).
REVOKE ALL ON public.points_ledger, public.student_streaks, public.student_activity_days, public.weekly_challenges,
    public.reward_items, public.reward_redemptions, public.app_settings, public.marketing_consents, public.referral_codes,
    public.referral_uses, public.review_requests, public.certificates FROM anon, authenticated;
GRANT SELECT ON public.points_ledger, public.student_streaks, public.student_activity_days, public.reward_redemptions,
    public.referral_codes, public.referral_uses TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.weekly_challenges, public.reward_items, public.app_settings,
    public.marketing_consents, public.review_requests TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.certificates TO authenticated;
GRANT USAGE ON SEQUENCE public.certificate_number_seq TO authenticated;

-- ============================================================================================================
-- 3. AWARDING (internal: not callable by clients)
-- ============================================================================================================
-- Inserts one ledger row; returns true when it was new. Never raises for a duplicate.
CREATE OR REPLACE FUNCTION public.award_points(p_student UUID, p_points INTEGER, p_reason TEXT, p_ref TEXT, p_note TEXT DEFAULT NULL, p_by UUID DEFAULT NULL)
RETURNS BOOLEAN
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_rows INTEGER;
BEGIN
    IF p_student IS NULL OR p_points IS NULL OR p_points = 0 THEN RETURN false; END IF;
    INSERT INTO public.points_ledger (student_id, points, reason, ref_id, note, created_by)
    VALUES (p_student, p_points, p_reason, COALESCE(p_ref, ''), left(p_note, 200), p_by)
    ON CONFLICT (student_id, reason, ref_id) DO NOTHING;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RETURN v_rows > 0;
END;
$$;
REVOKE ALL ON FUNCTION public.award_points(UUID, INTEGER, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.points_balance(p_student UUID)
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT COALESCE(sum(points), 0)::int FROM public.points_ledger WHERE student_id = p_student; $$;
REVOKE ALL ON FUNCTION public.points_balance(UUID) FROM PUBLIC, anon, authenticated;

-- Attendance: present = +2. Corrected away from present = the award is withdrawn.
CREATE OR REPLACE FUNCTION public.engagement_on_attendance()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
    BEGIN
        IF TG_OP = 'DELETE' THEN
            DELETE FROM public.points_ledger WHERE student_id = OLD.student_id AND reason = 'attendance' AND ref_id = OLD.id::text;
            RETURN OLD;
        END IF;
        IF NEW.status::text = 'present' THEN
            PERFORM public.award_points(NEW.student_id, 2, 'attendance', NEW.id::text, 'Present on ' || to_char(NEW.date, 'DD Mon'));
        ELSIF TG_OP = 'UPDATE' THEN
            DELETE FROM public.points_ledger WHERE student_id = NEW.student_id AND reason = 'attendance' AND ref_id = NEW.id::text;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_attendance: %', SQLERRM; -- never block the register
    END;
    RETURN COALESCE(NEW, OLD);
END;
$$;
DROP TRIGGER IF EXISTS engagement_attendance_points ON public.attendance;
CREATE TRIGGER engagement_attendance_points AFTER INSERT OR UPDATE OF status OR DELETE ON public.attendance
    FOR EACH ROW EXECUTE FUNCTION public.engagement_on_attendance();

-- Homework submitted on or before the due date (IST) = +5. Undated homework counts as on time.
CREATE OR REPLACE FUNCTION public.engagement_on_homework_submission()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_due TIMESTAMPTZ; v_title TEXT;
BEGIN
    BEGIN
        IF TG_OP = 'DELETE' THEN
            DELETE FROM public.points_ledger WHERE student_id = OLD.student_id AND reason = 'homework' AND ref_id = OLD.homework_id::text;
            RETURN OLD;
        END IF;
        SELECT h.due_date, h.title INTO v_due, v_title FROM public.homework h WHERE h.id = NEW.homework_id;
        IF v_due IS NULL OR (COALESCE(NEW.submitted_at, now()) AT TIME ZONE 'Asia/Kolkata')::date <= (v_due AT TIME ZONE 'Asia/Kolkata')::date THEN
            PERFORM public.award_points(NEW.student_id, 5, 'homework', NEW.homework_id::text, left('On time: ' || COALESCE(v_title, 'homework'), 200));
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_homework_submission: %', SQLERRM;
    END;
    RETURN COALESCE(NEW, OLD);
END;
$$;
DROP TRIGGER IF EXISTS engagement_homework_points ON public.homework_submissions;
CREATE TRIGGER engagement_homework_points AFTER INSERT OR DELETE ON public.homework_submissions
    FOR EACH ROW EXECUTE FUNCTION public.engagement_on_homework_submission();

-- Quiz points by score: >=90% +10, >=75% +7, >=50% +5, otherwise +2 for taking it.
CREATE OR REPLACE FUNCTION public.quiz_points_for(p_percent NUMERIC)
RETURNS INTEGER
LANGUAGE sql IMMUTABLE
AS $$ SELECT CASE WHEN p_percent IS NULL THEN 2 WHEN p_percent >= 90 THEN 10 WHEN p_percent >= 75 THEN 7 WHEN p_percent >= 50 THEN 5 ELSE 2 END; $$;

CREATE OR REPLACE FUNCTION public.engagement_on_quiz_submission()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_max NUMERIC; v_title TEXT; v_pct NUMERIC;
BEGIN
    BEGIN
        IF NEW.submitted_at IS NULL OR NEW.score IS NULL THEN RETURN NEW; END IF;
        SELECT q.max_score, q.title INTO v_max, v_title FROM public.quizzes q WHERE q.id = NEW.quiz_id;
        v_pct := NEW.score::numeric * 100 / NULLIF(COALESCE(NULLIF(NEW.max_score, 0), v_max), 0);
        PERFORM public.award_points(NEW.student_id, public.quiz_points_for(v_pct), 'quiz', NEW.quiz_id::text,
            left('Quiz: ' || COALESCE(v_title, 'quiz') || COALESCE(' (' || round(v_pct)::text || '%)', ''), 200));
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_quiz_submission: %', SQLERRM;
    END;
    RETURN NEW;
END;
$$;
DO $$
BEGIN
    IF to_regclass('public.quiz_submissions') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS engagement_quiz_points ON public.quiz_submissions;
        CREATE TRIGGER engagement_quiz_points AFTER INSERT OR UPDATE OF submitted_at, score ON public.quiz_submissions
            FOR EACH ROW EXECUTE FUNCTION public.engagement_on_quiz_submission();
    END IF;
END $$;

-- Test mark >= 90% = +10 (online-quiz exams excluded: the quiz already paid). Corrected below 90% = withdrawn.
CREATE OR REPLACE FUNCTION public.engagement_on_mark()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_total NUMERIC; v_name TEXT; v_desc TEXT; v_pct NUMERIC; v_quiz BOOLEAN := false;
BEGIN
    BEGIN
        IF TG_OP = 'DELETE' THEN
            DELETE FROM public.points_ledger WHERE student_id = OLD.student_id AND reason = 'marks' AND ref_id = OLD.exam_id::text;
            RETURN OLD;
        END IF;
        SELECT x.total_marks, x.name, x.description INTO v_total, v_name, v_desc FROM public.exams x WHERE x.id = NEW.exam_id;
        IF to_regclass('public.quizzes') IS NOT NULL THEN
            EXECUTE 'SELECT EXISTS (SELECT 1 FROM public.quizzes WHERE exam_id = $1)' INTO v_quiz USING NEW.exam_id;
        END IF;
        IF v_quiz OR COALESCE(v_desc, '') = 'Online quiz (auto-graded)' THEN RETURN NEW; END IF;
        v_pct := NEW.score::numeric * 100 / COALESCE(NULLIF(v_total, 0), 100);
        IF v_pct >= 90 THEN
            PERFORM public.award_points(NEW.student_id, 10, 'marks', NEW.exam_id::text,
                left('Scored ' || round(v_pct)::text || '% in ' || COALESCE(v_name, 'a test'), 200));
        ELSE
            DELETE FROM public.points_ledger WHERE student_id = NEW.student_id AND reason = 'marks' AND ref_id = NEW.exam_id::text;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_mark: %', SQLERRM;
    END;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS engagement_mark_points ON public.marks;
CREATE TRIGGER engagement_mark_points AFTER INSERT OR UPDATE OF score OR DELETE ON public.marks
    FOR EACH ROW EXECUTE FUNCTION public.engagement_on_mark();

REVOKE ALL ON FUNCTION public.engagement_on_attendance(), public.engagement_on_homework_submission(),
    public.engagement_on_quiz_submission(), public.engagement_on_mark() FROM PUBLIC, anon, authenticated;

-- ============================================================================================================
-- 4. WEEKLY CHALLENGES
-- ============================================================================================================
-- Evaluates every active challenge for [p_student] in the current IST week (Mon-Sun), pays completed ones once
-- (ref = challenge:week) and returns the progress. Called by record_daily_activity() and my_challenges().
CREATE OR REPLACE FUNCTION public.evaluate_challenges(p_student UUID)
RETURNS TABLE (id UUID, title TEXT, description TEXT, kind TEXT, target INTEGER, progress INTEGER, bonus_points INTEGER,
               completed BOOLEAN, awarded BOOLEAN, week_start DATE)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_ws DATE := date_trunc('week', (now() AT TIME ZONE 'Asia/Kolkata')::date)::date;
    v_we DATE;
    v_from TIMESTAMPTZ;
    v_to TIMESTAMPTZ;
    c RECORD;
    v_prog INTEGER;
    v_target INTEGER;
    v_done BOOLEAN;
    v_absent INTEGER;
    v_ref TEXT;
BEGIN
    v_we := v_ws + 6;
    v_from := v_ws::timestamp AT TIME ZONE 'Asia/Kolkata';
    v_to := (v_we + 1)::timestamp AT TIME ZONE 'Asia/Kolkata';
    FOR c IN
        SELECT w.* FROM public.weekly_challenges w
         WHERE w.is_active
           AND (w.batch_id IS NULL OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.batch_id = w.batch_id AND e.student_id = p_student AND e.is_active))
         ORDER BY w.created_at
    LOOP
        v_target := c.target;
        v_done := false;
        IF c.kind = 'homework_all' THEN
            SELECT count(*)::int, count(s.id)::int INTO v_target, v_prog
              FROM public.homework h
              LEFT JOIN public.homework_submissions s ON s.homework_id = h.id AND s.student_id = p_student
             WHERE h.due_date IS NOT NULL
               AND (h.due_date AT TIME ZONE 'Asia/Kolkata')::date BETWEEN v_ws AND v_we
               AND (h.student_id = p_student OR (h.student_id IS NULL AND h.batch_id IN (
                    SELECT e.batch_id FROM public.enrollments e WHERE e.student_id = p_student AND e.is_active)));
            v_done := v_target > 0 AND v_prog >= v_target;
        ELSIF c.kind = 'attendance_all' THEN
            SELECT count(*) FILTER (WHERE a.status::text IN ('present', 'late'))::int, count(*) FILTER (WHERE a.status::text = 'absent')::int
              INTO v_prog, v_absent
              FROM public.attendance a WHERE a.student_id = p_student AND a.date BETWEEN v_ws AND v_we;
            v_done := v_absent = 0 AND v_prog >= v_target;
        ELSIF c.kind = 'quiz_count' THEN
            v_prog := 0;
            IF to_regclass('public.quiz_submissions') IS NOT NULL THEN
                EXECUTE 'SELECT count(*)::int FROM public.quiz_submissions WHERE student_id = $1 AND submitted_at >= $2 AND submitted_at < $3'
                   INTO v_prog USING p_student, v_from, v_to;
            END IF;
            v_done := v_prog >= v_target;
        ELSIF c.kind = 'active_days' THEN
            SELECT count(*)::int INTO v_prog FROM public.student_activity_days d
             WHERE d.student_id = p_student AND d.day BETWEEN v_ws AND v_we AND NOT d.frozen;
            v_done := v_prog >= v_target;
        ELSE -- points_earned
            SELECT COALESCE(sum(l.points), 0)::int INTO v_prog FROM public.points_ledger l
             WHERE l.student_id = p_student AND l.created_at >= v_from AND l.created_at < v_to
               AND l.reason IN ('attendance', 'homework', 'quiz', 'marks', 'daily');
            v_done := v_prog >= v_target;
        END IF;

        v_ref := c.id::text || ':' || v_ws::text;
        IF v_done THEN
            PERFORM public.award_points(p_student, c.bonus_points, 'challenge', v_ref, left('Challenge: ' || c.title, 200));
        END IF;

        id := c.id; title := c.title; description := c.description; kind := c.kind;
        target := v_target; progress := LEAST(COALESCE(v_prog, 0), GREATEST(v_target, 0)); bonus_points := c.bonus_points;
        completed := v_done; week_start := v_ws;
        awarded := EXISTS (SELECT 1 FROM public.points_ledger l WHERE l.student_id = p_student AND l.reason = 'challenge' AND l.ref_id = v_ref);
        RETURN NEXT;
    END LOOP;
    RETURN;
END;
$$;
REVOKE ALL ON FUNCTION public.evaluate_challenges(UUID) FROM PUBLIC, anon, authenticated;

-- This week's challenges for a student the caller may view (student, parent, tutor, admin).
CREATE OR REPLACE FUNCTION public.my_challenges(p_student UUID DEFAULT NULL)
RETURNS TABLE (id UUID, title TEXT, description TEXT, kind TEXT, target INTEGER, progress INTEGER, bonus_points INTEGER,
               completed BOOLEAN, awarded BOOLEAN, week_start DATE)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_student UUID := COALESCE(p_student, auth.uid());
BEGIN
    IF NOT public.engagement_can_view(v_student) THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    RETURN QUERY SELECT * FROM public.evaluate_challenges(v_student);
END;
$$;
REVOKE ALL ON FUNCTION public.my_challenges(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_challenges(UUID) TO authenticated;

-- ============================================================================================================
-- 5. DAILY ACTIVITY + STREAK
-- ============================================================================================================
-- Streak as shown today: a streak whose last active day is older than yesterday is broken
-- (unless the unused weekly freeze still bridges exactly one missed day).
CREATE OR REPLACE FUNCTION public.streak_display(p_current INTEGER, p_last DATE, p_tokens INTEGER, p_today DATE)
RETURNS INTEGER
LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE
        WHEN p_last IS NULL THEN 0
        WHEN p_today - p_last <= 1 THEN p_current
        WHEN p_today - p_last = 2 AND COALESCE(p_tokens, 0) > 0 THEN p_current
        ELSE 0 END;
$$;

-- Students: call once per app open (the app throttles to once per IST day). Returns the streak state.
-- Other roles: returns NULL and does nothing.
CREATE OR REPLACE FUNCTION public.record_daily_activity()
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_week DATE := date_trunc('week', (now() AT TIME ZONE 'Asia/Kolkata')::date)::date;
    s public.student_streaks%ROWTYPE;
    v_gap INTEGER;
    v_froze BOOLEAN := false;
    v_new_day BOOLEAN := false;
    m INTEGER;
BEGIN
    IF v_uid IS NULL OR COALESCE(public.get_auth_role()::text, '') <> 'student' THEN RETURN NULL; END IF;

    INSERT INTO public.student_streaks (student_id, freeze_week) VALUES (v_uid, v_week) ON CONFLICT (student_id) DO NOTHING;
    SELECT * INTO s FROM public.student_streaks WHERE student_id = v_uid FOR UPDATE;

    -- New week: the free freeze comes back (one per week, never stacked).
    IF s.freeze_week IS NULL OR s.freeze_week < v_week THEN
        s.freeze_tokens := 1;
        s.freeze_week := v_week;
    END IF;

    IF s.last_active_date IS NULL OR s.last_active_date < v_today THEN
        v_new_day := true;
        v_gap := CASE WHEN s.last_active_date IS NULL THEN NULL ELSE v_today - s.last_active_date END;
        IF v_gap = 1 THEN
            s.current_streak := s.current_streak + 1;
        ELSIF v_gap = 2 AND s.freeze_tokens > 0 THEN
            s.freeze_tokens := s.freeze_tokens - 1;
            s.current_streak := s.current_streak + 1;
            v_froze := true;
            INSERT INTO public.student_activity_days (student_id, day, frozen) VALUES (v_uid, v_today - 1, true) ON CONFLICT DO NOTHING;
        ELSE
            s.current_streak := 1;
        END IF;
        s.longest_streak := GREATEST(s.longest_streak, s.current_streak);
        s.last_active_date := v_today;
        INSERT INTO public.student_activity_days (student_id, day) VALUES (v_uid, v_today) ON CONFLICT DO NOTHING;
        PERFORM public.award_points(v_uid, 1, 'daily', v_today::text, 'Daily check-in');

        FOREACH m IN ARRAY ARRAY[7, 30, 100] LOOP
            IF s.current_streak = m THEN
                PERFORM public.award_points(v_uid, CASE m WHEN 7 THEN 20 WHEN 30 THEN 50 ELSE 150 END, 'streak_bonus',
                    m::text || ':' || v_today::text, m::text || '-day streak bonus');
                BEGIN -- also an achievement parents can see (table from 20261002_student_achievements.sql)
                    EXECUTE 'INSERT INTO public.student_achievements (student_id, key, title) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING'
                    USING v_uid, 'streak:' || m::text || ':' || v_today::text, m::text || '-day study streak';
                EXCEPTION WHEN OTHERS THEN NULL;
                END;
            END IF;
        END LOOP;
    END IF;

    UPDATE public.student_streaks
       SET current_streak = s.current_streak, longest_streak = s.longest_streak, last_active_date = s.last_active_date,
           freeze_tokens = s.freeze_tokens, freeze_week = s.freeze_week, updated_at = now()
     WHERE student_id = v_uid;

    IF v_new_day THEN
        BEGIN
            PERFORM 1 FROM public.evaluate_challenges(v_uid);
        EXCEPTION WHEN OTHERS THEN RAISE WARNING 'evaluate_challenges: %', SQLERRM;
        END;
    END IF;

    RETURN jsonb_build_object('current_streak', s.current_streak, 'longest_streak', s.longest_streak,
        'last_active_date', s.last_active_date, 'freeze_tokens', s.freeze_tokens, 'new_day', v_new_day, 'used_freeze', v_froze,
        'balance', public.points_balance(v_uid));
END;
$$;
REVOKE ALL ON FUNCTION public.record_daily_activity() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_daily_activity() TO authenticated;

-- Everything the rewards screen header needs in one call.
CREATE OR REPLACE FUNCTION public.rewards_overview(p_student UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_student UUID := COALESCE(p_student, auth.uid());
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_ws DATE := date_trunc('week', (now() AT TIME ZONE 'Asia/Kolkata')::date)::date;
    s public.student_streaks%ROWTYPE;
    v_days JSONB;
BEGIN
    IF NOT public.engagement_can_view(v_student) THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    SELECT * INTO s FROM public.student_streaks WHERE student_id = v_student;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('day', d.day, 'frozen', d.frozen) ORDER BY d.day), '[]'::jsonb) INTO v_days
      FROM public.student_activity_days d WHERE d.student_id = v_student AND d.day > v_today - 42;
    RETURN jsonb_build_object(
        'balance', public.points_balance(v_student),
        'lifetime_earned', (SELECT COALESCE(sum(points), 0) FROM public.points_ledger WHERE student_id = v_student AND points > 0 AND reason <> 'refund'),
        'week_earned', (SELECT COALESCE(sum(points), 0) FROM public.points_ledger WHERE student_id = v_student AND points > 0 AND reason <> 'refund'
                          AND created_at >= (v_ws::timestamp AT TIME ZONE 'Asia/Kolkata')),
        'current_streak', public.streak_display(COALESCE(s.current_streak, 0), s.last_active_date,
                              CASE WHEN s.freeze_week IS NULL OR s.freeze_week < v_ws THEN 1 ELSE s.freeze_tokens END, v_today),
        'longest_streak', COALESCE(s.longest_streak, 0),
        'last_active_date', s.last_active_date,
        'freeze_tokens', CASE WHEN s.freeze_week IS NULL OR s.freeze_week < v_ws THEN 1 ELSE COALESCE(s.freeze_tokens, 1) END,
        'today', v_today,
        'days', v_days,
        'pending_redemptions', (SELECT count(*) FROM public.reward_redemptions WHERE student_id = v_student AND status IN ('requested', 'approved'))
    );
END;
$$;
REVOKE ALL ON FUNCTION public.rewards_overview(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rewards_overview(UUID) TO authenticated;

-- ============================================================================================================
-- 6. REWARDS STORE
-- ============================================================================================================
-- Student redeems an item: balance check, stock decrement, ledger debit and the request, all in one transaction.
CREATE OR REPLACE FUNCTION public.redeem_reward(p_item UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    i public.reward_items%ROWTYPE;
    v_balance INTEGER;
    v_id UUID;
BEGIN
    IF v_uid IS NULL OR COALESCE(public.get_auth_role()::text, '') <> 'student' THEN
        RAISE EXCEPTION 'Only students can redeem rewards' USING ERRCODE = '42501';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('points:' || v_uid::text, 0));

    SELECT * INTO i FROM public.reward_items WHERE id = p_item FOR UPDATE;
    IF NOT FOUND OR NOT i.is_active THEN RAISE EXCEPTION 'This reward is not available any more'; END IF;
    IF i.stock IS NOT NULL AND i.stock <= 0 THEN RAISE EXCEPTION 'This reward is out of stock'; END IF;
    IF (SELECT count(*) FROM public.reward_redemptions WHERE student_id = v_uid AND status = 'requested') >= 3 THEN
        RAISE EXCEPTION 'You already have 3 requests waiting. Wait for the admin to approve them first.';
    END IF;

    v_balance := public.points_balance(v_uid);
    IF v_balance < i.cost_points THEN
        RAISE EXCEPTION 'Not enough points: you have %, this reward needs %', v_balance, i.cost_points;
    END IF;

    IF i.stock IS NOT NULL THEN UPDATE public.reward_items SET stock = stock - 1, updated_at = now() WHERE id = i.id; END IF;
    INSERT INTO public.reward_redemptions (student_id, item_id, item_name, cost_points)
    VALUES (v_uid, i.id, i.name, i.cost_points) RETURNING id INTO v_id;
    PERFORM public.award_points(v_uid, -i.cost_points, 'redeem', v_id::text, left('Redeemed: ' || i.name, 200), v_uid);

    RETURN jsonb_build_object('id', v_id, 'balance', v_balance - i.cost_points);
END;
$$;
REVOKE ALL ON FUNCTION public.redeem_reward(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.redeem_reward(UUID) TO authenticated;

-- Admin: approve / fulfil / reject (refund). The student may cancel their own request while it is still 'requested'.
CREATE OR REPLACE FUNCTION public.decide_redemption(p_id UUID, p_action TEXT, p_note TEXT DEFAULT NULL)
RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_admin BOOLEAN := public.engagement_is_admin();
    r public.reward_redemptions%ROWTYPE;
    v_status TEXT;
BEGIN
    SELECT * INTO r FROM public.reward_redemptions WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Request not found'; END IF;

    IF p_action = 'cancel' THEN
        IF r.student_id <> v_uid AND NOT v_admin THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
        IF r.status <> 'requested' THEN RAISE EXCEPTION 'Only a request that is still waiting can be cancelled'; END IF;
        v_status := 'cancelled';
    ELSE
        IF NOT v_admin THEN RAISE EXCEPTION 'Only admins can decide reward requests' USING ERRCODE = '42501'; END IF;
        IF p_action = 'approve' AND r.status = 'requested' THEN v_status := 'approved';
        ELSIF p_action = 'fulfil' AND r.status IN ('requested', 'approved') THEN v_status := 'fulfilled';
        ELSIF p_action = 'reject' AND r.status IN ('requested', 'approved') THEN v_status := 'rejected';
        ELSE RAISE EXCEPTION 'Cannot % a request that is %', p_action, r.status;
        END IF;
    END IF;

    UPDATE public.reward_redemptions
       SET status = v_status, note = COALESCE(left(NULLIF(trim(p_note), ''), 200), note),
           decided_by = v_uid, decided_at = now(), fulfilled_at = CASE WHEN v_status = 'fulfilled' THEN now() ELSE fulfilled_at END
     WHERE id = r.id;

    IF v_status IN ('rejected', 'cancelled') THEN
        PERFORM public.award_points(r.student_id, r.cost_points, 'refund', r.id::text,
            left(CASE v_status WHEN 'rejected' THEN 'Refund (request declined): ' ELSE 'Refund (cancelled): ' END || r.item_name, 200), v_uid);
        UPDATE public.reward_items SET stock = stock + 1, updated_at = now() WHERE id = r.item_id AND stock IS NOT NULL;
    END IF;

    BEGIN
        INSERT INTO public.notifications (user_id, sender_id, title, message, type, priority, related_id, link)
        SELECT r.student_id, v_uid,
               CASE v_status WHEN 'approved' THEN 'Reward approved' WHEN 'fulfilled' THEN 'Reward ready'
                             WHEN 'rejected' THEN 'Reward request declined' ELSE 'Reward request cancelled' END,
               left(r.item_name || CASE v_status
                   WHEN 'approved' THEN ' was approved. Collect it at the centre.'
                   WHEN 'fulfilled' THEN ' has been handed over. Enjoy!'
                   WHEN 'rejected' THEN ' was declined; ' || r.cost_points || ' points were returned.' || COALESCE(' ' || NULLIF(trim(p_note), ''), '')
                   ELSE ' was cancelled; your points were returned.' END, 300),
               'announcement', 'normal', r.id, '/student/rewards'
        WHERE v_status <> 'cancelled' OR r.student_id <> v_uid;
    EXCEPTION WHEN OTHERS THEN NULL; -- a notification problem never undoes the decision
    END;
    RETURN v_status;
END;
$$;
REVOKE ALL ON FUNCTION public.decide_redemption(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.decide_redemption(UUID, TEXT, TEXT) TO authenticated;

-- Admin: manual adjustment with a reason (the ledger row records who and why). Balance never goes below 0.
CREATE OR REPLACE FUNCTION public.admin_adjust_points(p_student UUID, p_points INTEGER, p_note TEXT)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_balance INTEGER;
BEGIN
    IF NOT public.engagement_is_admin() THEN RAISE EXCEPTION 'Only admins can adjust points' USING ERRCODE = '42501'; END IF;
    IF p_points IS NULL OR p_points = 0 OR abs(p_points) > 10000 THEN RAISE EXCEPTION 'Points must be between -10000 and 10000 and not 0'; END IF;
    IF length(trim(COALESCE(p_note, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason for the adjustment'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_student AND role::text = 'student') THEN RAISE EXCEPTION 'Student not found'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('points:' || p_student::text, 0));
    v_balance := public.points_balance(p_student);
    IF v_balance + p_points < 0 THEN RAISE EXCEPTION 'The balance is only % points', v_balance; END IF;
    PERFORM public.award_points(p_student, p_points, 'manual', gen_random_uuid()::text, trim(p_note), auth.uid());
    RETURN v_balance + p_points;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_adjust_points(UUID, INTEGER, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_adjust_points(UUID, INTEGER, TEXT) TO authenticated;

-- Points leaderboard (earned points, spending ignored). Admin: any batch / all; tutor: their batch.
CREATE OR REPLACE FUNCTION public.points_leaderboard(p_batch UUID DEFAULT NULL, p_days INTEGER DEFAULT NULL, p_limit INTEGER DEFAULT 50)
RETURNS TABLE (rank INTEGER, student_id UUID, full_name TEXT, points INTEGER, balance INTEGER, current_streak INTEGER)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE v_from TIMESTAMPTZ := CASE WHEN p_days IS NULL THEN NULL ELSE now() - make_interval(days => p_days) END;
        v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
    IF NOT (public.engagement_is_admin() OR (p_batch IS NOT NULL AND public.is_tutor_of_batch(p_batch))) THEN
        RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH members AS (
        SELECT p.id, p.full_name, p.email FROM public.profiles p
         WHERE p.role::text = 'student' AND p.is_active
           AND (p_batch IS NULL OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.student_id = p.id AND e.batch_id = p_batch AND e.is_active))
    ),
    earned AS (
        SELECT l.student_id AS sid,
               COALESCE(sum(l.points) FILTER (WHERE l.points > 0 AND l.reason NOT IN ('refund') AND (v_from IS NULL OR l.created_at >= v_from)), 0)::int AS pts,
               COALESCE(sum(l.points), 0)::int AS bal
          FROM public.points_ledger l JOIN members m ON m.id = l.student_id
         GROUP BY l.student_id
    )
    SELECT dense_rank() OVER (ORDER BY e.pts DESC)::int, m.id, COALESCE(NULLIF(trim(m.full_name), ''), split_part(m.email, '@', 1)),
           e.pts, e.bal,
           public.streak_display(COALESCE(s.current_streak, 0), s.last_active_date, s.freeze_tokens, v_today)
      FROM earned e JOIN members m ON m.id = e.sid
      LEFT JOIN public.student_streaks s ON s.student_id = m.id
     WHERE e.pts > 0
     ORDER BY 1, 3
     LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
END;
$$;
REVOKE ALL ON FUNCTION public.points_leaderboard(UUID, INTEGER, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.points_leaderboard(UUID, INTEGER, INTEGER) TO authenticated;

-- Parent: a short in-app note of encouragement to their child (3 a day).
CREATE OR REPLACE FUNCTION public.send_encouragement(p_student UUID, p_message TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_uid UUID := auth.uid(); v_name TEXT; v_msg TEXT := left(trim(COALESCE(p_message, '')), 200);
BEGIN
    IF NOT public.is_parent_of(p_student) THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    IF length(v_msg) < 2 THEN RAISE EXCEPTION 'Write a short message'; END IF;
    IF (SELECT count(*) FROM public.notifications WHERE user_id = p_student AND sender_id = v_uid AND title LIKE 'Cheer from%'
          AND created_at > now() - interval '1 day') >= 3 THEN
        RAISE EXCEPTION 'You can send 3 cheers a day. Try again tomorrow.';
    END IF;
    SELECT COALESCE(NULLIF(trim(full_name), ''), 'your parent') INTO v_name FROM public.profiles WHERE id = v_uid;
    INSERT INTO public.notifications (user_id, sender_id, sender_name, title, message, type, priority, link)
    VALUES (p_student, v_uid, v_name, left('Cheer from ' || v_name, 120), v_msg, 'announcement', 'normal', '/student/rewards');
END;
$$;
REVOKE ALL ON FUNCTION public.send_encouragement(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_encouragement(UUID, TEXT) TO authenticated;

-- ============================================================================================================
-- 7. REFERRALS
-- ============================================================================================================
-- The caller's code (created on first use). Students and parents only.
CREATE OR REPLACE FUNCTION public.my_referral_code()
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_uid UUID := auth.uid(); v_code TEXT; v_try INTEGER := 0;
        v_alpha CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
BEGIN
    IF v_uid IS NULL OR COALESCE(public.get_auth_role()::text, '') NOT IN ('student', 'parent') THEN
        RAISE EXCEPTION 'Referral codes are for students and parents' USING ERRCODE = '42501';
    END IF;
    SELECT code INTO v_code FROM public.referral_codes WHERE owner_id = v_uid;
    WHILE v_code IS NULL AND v_try < 20 LOOP
        v_try := v_try + 1;
        v_code := (SELECT string_agg(substr(v_alpha, 1 + floor(random() * length(v_alpha))::int, 1), '') FROM generate_series(1, 6));
        BEGIN
            INSERT INTO public.referral_codes (code, owner_id) VALUES (v_code, v_uid);
        EXCEPTION WHEN unique_violation THEN
            SELECT code INTO v_code FROM public.referral_codes WHERE owner_id = v_uid; -- a parallel call won, or a collision
        END;
    END LOOP;
    RETURN jsonb_build_object('code', v_code,
        'uses', (SELECT count(*) FROM public.referral_uses WHERE referrer_id = v_uid),
        'points', (SELECT COALESCE(sum(points), 0) FROM public.referral_uses WHERE referrer_id = v_uid));
END;
$$;
REVOKE ALL ON FUNCTION public.my_referral_code() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_referral_code() TO authenticated;

-- Public enquiry form: is this code real? (No owner details are revealed.)
CREATE OR REPLACE FUNCTION public.check_referral_code(p_code TEXT)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT EXISTS (SELECT 1 FROM public.referral_codes WHERE code = upper(trim(COALESCE(p_code, '')))); $$;
REVOKE ALL ON FUNCTION public.check_referral_code(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.check_referral_code(TEXT) TO anon, authenticated;

-- Admissions: a new student joined with [code]. Called as rpc('apply_referral', {code, new_student_id}). Admin JWT or the service role (backend) only.
-- Pays +100 to the referrer (a parent's points go to their primary / first linked child) and +25 to the new student.
-- Idempotent per new student. Returns {ok, referrer_name, rewarded_student_id, points} or raises with a readable message.
DROP FUNCTION IF EXISTS public.apply_referral(TEXT, UUID); -- parameter names changed during v4 development
CREATE OR REPLACE FUNCTION public.apply_referral(code TEXT, new_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_code TEXT := upper(trim(COALESCE(apply_referral.code, '')));
    p_new_student UUID := apply_referral.new_student_id;
    rc public.referral_codes%ROWTYPE;
    v_role TEXT;
    v_rewarded UUID;
    v_name TEXT;
    v_existing public.referral_uses%ROWTYPE;
BEGIN
    -- auth.uid() IS NULL: the service role (backend) or the SQL editor; anon has no EXECUTE on this function.
    IF NOT (public.engagement_is_admin() OR COALESCE(auth.jwt() ->> 'role', '') = 'service_role' OR auth.uid() IS NULL) THEN
        RAISE EXCEPTION 'Only the admin can apply referral codes' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO rc FROM public.referral_codes WHERE code = v_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Referral code % does not exist', v_code; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_new_student AND role::text = 'student') THEN
        RAISE EXCEPTION 'The new student was not found';
    END IF;
    SELECT * INTO v_existing FROM public.referral_uses WHERE new_student_id = p_new_student;
    IF FOUND THEN
        IF v_existing.code = v_code THEN
            RETURN jsonb_build_object('ok', true, 'already', true, 'rewarded_student_id', v_existing.rewarded_student_id, 'points', v_existing.points);
        END IF;
        RAISE EXCEPTION 'This student already joined with another referral code';
    END IF;
    IF rc.owner_id = p_new_student OR EXISTS (SELECT 1 FROM public.parent_student WHERE parent_id = rc.owner_id AND student_id = p_new_student) THEN
        RAISE EXCEPTION 'A family cannot refer itself';
    END IF;

    SELECT role::text, COALESCE(NULLIF(trim(full_name), ''), 'Referrer') INTO v_role, v_name FROM public.profiles WHERE id = rc.owner_id;
    IF v_role = 'student' THEN
        v_rewarded := rc.owner_id;
    ELSE
        SELECT ps.student_id INTO v_rewarded FROM public.parent_student ps
         WHERE ps.parent_id = rc.owner_id AND ps.student_id <> p_new_student
         ORDER BY ps.is_primary DESC NULLS LAST, ps.created_at LIMIT 1;
    END IF;

    INSERT INTO public.referral_uses (code, referrer_id, new_student_id, rewarded_student_id, points, created_by)
    VALUES (v_code, rc.owner_id, p_new_student, v_rewarded, CASE WHEN v_rewarded IS NULL THEN 0 ELSE 100 END, auth.uid());
    UPDATE public.referral_codes SET uses = uses + 1 WHERE code = v_code;
    IF v_rewarded IS NOT NULL THEN
        PERFORM public.award_points(v_rewarded, 100, 'referral', p_new_student::text, 'Referral bonus: a friend joined', auth.uid());
    END IF;
    PERFORM public.award_points(p_new_student, 25, 'referral', 'welcome', 'Welcome bonus (joined with a referral code)', auth.uid());
    RETURN jsonb_build_object('ok', true, 'referrer_name', v_name, 'rewarded_student_id', v_rewarded, 'points', CASE WHEN v_rewarded IS NULL THEN 0 ELSE 100 END);
END;
$$;
REVOKE ALL ON FUNCTION public.apply_referral(TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_referral(TEXT, UUID) TO authenticated, service_role;

-- ============================================================================================================
-- 8. MARKETING: happy families (review asks) and the public toppers page
-- ============================================================================================================
-- Admin: active students with attendance >= p_min_pct over the last p_days (at least 4 classes) and a paid fee in the
-- last 45 days, with the best family phone and when they were last asked for a review.
CREATE OR REPLACE FUNCTION public.happy_families(p_min_pct NUMERIC DEFAULT 90, p_days INTEGER DEFAULT 60)
RETURNS TABLE (student_id UUID, full_name TEXT, attendance_pct NUMERIC, classes INTEGER, last_paid_at TIMESTAMPTZ,
               phone TEXT, last_asked_at TIMESTAMPTZ)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    IF NOT public.engagement_is_admin() THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    RETURN QUERY
    WITH att AS (
        SELECT a.student_id AS sid, count(*)::int AS n,
               round(100.0 * count(*) FILTER (WHERE a.status::text IN ('present', 'late')) / count(*), 1) AS pct
          FROM public.attendance a
         WHERE a.date >= (now() AT TIME ZONE 'Asia/Kolkata')::date - GREATEST(COALESCE(p_days, 60), 7)
         GROUP BY a.student_id
    ),
    paid AS (
        SELECT pm.student_id AS sid, max(COALESCE(pm.paid_at, pm.updated_at)) AS at
          FROM public.payments pm
         WHERE pm.status::text = 'paid' AND COALESCE(pm.paid_at, pm.updated_at) > now() - interval '45 days'
         GROUP BY pm.student_id
    )
    SELECT p.id, COALESCE(NULLIF(trim(p.full_name), ''), split_part(p.email, '@', 1)), att.pct, att.n, paid.at,
           COALESCE(NULLIF(trim(p.father_phone), ''), NULLIF(trim(p.mother_phone), ''), NULLIF(trim(p.phone), '')),
           (SELECT max(r.created_at) FROM public.review_requests r WHERE r.student_id = p.id)
      FROM public.profiles p
      JOIN att ON att.sid = p.id
      JOIN paid ON paid.sid = p.id
     WHERE p.role::text = 'student' AND p.is_active AND att.n >= 4 AND att.pct >= COALESCE(p_min_pct, 90)
     ORDER BY att.pct DESC, att.n DESC
     LIMIT 300;
END;
$$;
REVOKE ALL ON FUNCTION public.happy_families(NUMERIC, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.happy_families(NUMERIC, INTEGER) TO authenticated;

-- Public (no sign-in): consented students ranked by their average test percentage over the last p_days.
-- Only first name + last initial, one batch name and scores; the photo only with photo consent.
CREATE OR REPLACE FUNCTION public.public_toppers(p_days INTEGER DEFAULT 120)
RETURNS TABLE (rank INTEGER, display_name TEXT, batch_name TEXT, avg_percent NUMERIC, best_percent NUMERIC, tests INTEGER, photo_url TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE v_from DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date - LEAST(GREATEST(COALESCE(p_days, 120), 7), 400);
BEGIN
    RETURN QUERY
    WITH scores AS (
        SELECT m.student_id AS sid, m.score::numeric * 100 / COALESCE(NULLIF(x.total_marks, 0), 100) AS pct
          FROM public.marks m
          JOIN public.exams x ON x.id = m.exam_id
          JOIN public.marketing_consents mc ON mc.student_id = m.student_id AND mc.show_on_toppers
         WHERE x.exam_date >= v_from AND m.score IS NOT NULL
           AND COALESCE(x.description, '') <> 'Online quiz (auto-graded)'
    ),
    agg AS (
        SELECT sid, avg(LEAST(pct, 100)) AS avg_pct, max(LEAST(pct, 100)) AS best, count(*)::int AS n FROM scores GROUP BY sid
    )
    SELECT dense_rank() OVER (ORDER BY round(a.avg_pct, 1) DESC)::int,
           CASE
               WHEN NULLIF(trim(p.full_name), '') IS NULL THEN 'Student'
               WHEN array_length(regexp_split_to_array(trim(p.full_name), '\s+'), 1) = 1 THEN trim(p.full_name)
               ELSE split_part(trim(p.full_name), ' ', 1) || ' '
                    || upper(left((regexp_split_to_array(trim(p.full_name), '\s+'))[array_length(regexp_split_to_array(trim(p.full_name), '\s+'), 1)], 1)) || '.'
           END,
           (SELECT b.name FROM public.enrollments e JOIN public.batches b ON b.id = e.batch_id
             WHERE e.student_id = p.id AND e.is_active AND b.is_active ORDER BY b.name LIMIT 1),
           round(a.avg_pct, 1), round(a.best, 1), a.n,
           CASE WHEN mc.show_photo AND p.avatar_url ~* '^https://' THEN p.avatar_url END
      FROM agg a
      JOIN public.profiles p ON p.id = a.sid AND p.is_active AND p.role::text = 'student'
      JOIN public.marketing_consents mc ON mc.student_id = p.id
     ORDER BY 1, 2
     LIMIT 60;
END;
$$;
REVOKE ALL ON FUNCTION public.public_toppers(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.public_toppers(INTEGER) TO anon, authenticated;

-- Public certificate check (the QR on every certificate opens /verify/<number>).
CREATE OR REPLACE FUNCTION public.verify_certificate(p_number TEXT)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
    SELECT jsonb_build_object('number', c.number, 'student_name', c.student_name, 'type', c.type, 'title', c.title,
                              'description', c.description, 'issued_on', c.issued_on, 'revoked', c.revoked)
      FROM public.certificates c WHERE c.number = upper(trim(COALESCE(p_number, ''))) LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.verify_certificate(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verify_certificate(TEXT) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';


-- ===================== 20261006_ops.sql =====================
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


-- ===================== 20261006_admin_control.sql =====================
-- Admin control (2026-10-06): tutor payroll, rooms + holidays, growth analytics, approval workflows, audit log,
-- owner security settings and backup runs. Idempotent: safe to run again (also after a later migration adds fee
-- tables, so they get audited too). Apply via the Supabase SQL Editor (as postgres).
--
-- Needs 20260929_finance.sql (expenses) and 20261003_admin_scopes.sql (is_full_admin) applied first.
--  * Money is integer PAISE everywhere (like payments.amount and expenses.amount).
--  * Payroll: pay rules per tutor (optional per-batch override) -> monthly run (draft -> approved -> paid). Paying a
--    tutor goes through payroll_mark_paid(), which also books a 'salary' expense so the Finance P&L includes it.
--  * Holidays mirror into tuition_timings (is_holiday) so every dashboard, calendar and attendance screen that
--    already reads timings sees them with no app change.
--  * Approvals: staff file approval_requests; the owner (full admin) decides them in the app; the server route
--    /api/admin/approvals/<id>/decide performs the approved action with the service key.
--  * Audit log: one generic trigger on the key tables records who changed what (old -> new). Read: owner only.

DO $$
BEGIN
    IF to_regclass('public.expenses') IS NULL THEN
        RAISE EXCEPTION 'Apply 20260929_finance.sql before 20261006_admin_control.sql';
    END IF;
    IF to_regprocedure('public.is_full_admin()') IS NULL THEN
        RAISE EXCEPTION 'Apply 20261003_admin_scopes.sql before 20261006_admin_control.sql';
    END IF;
END $$;

-- =========================================================================================================
-- 1. Rooms + batches.room_id
-- =========================================================================================================
CREATE TABLE IF NOT EXISTS public.rooms (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name       text NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 60),
    capacity   integer CHECK (capacity IS NULL OR capacity BETWEEN 1 AND 1000),
    is_active  boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_rooms_name ON public.rooms (lower(trim(name)));

ALTER TABLE public.batches ADD COLUMN IF NOT EXISTS room_id uuid REFERENCES public.rooms(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_batches_room ON public.batches (room_id) WHERE room_id IS NOT NULL;

-- =========================================================================================================
-- 2. Holidays (mirrored into tuition_timings)
-- =========================================================================================================
CREATE TABLE IF NOT EXISTS public.holidays (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    date        date NOT NULL,
    name        text NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 80),
    applies_to  text NOT NULL DEFAULT 'all' CHECK (applies_to IN ('all', 'batches')),
    batch_ids   uuid[] NOT NULL DEFAULT '{}',
    notified_at timestamptz,
    created_by  uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT holidays_batches_chk CHECK (applies_to = 'all' OR cardinality(batch_ids) > 0)
);
CREATE INDEX IF NOT EXISTS idx_holidays_date ON public.holidays (date);

CREATE OR REPLACE FUNCTION public.holidays_sync_timings()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    b uuid;
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        UPDATE public.tuition_timings t
           SET is_holiday = false, holiday_reason = NULL
         WHERE t.date = OLD.date
           AND t.is_holiday
           AND t.holiday_reason IS NOT DISTINCT FROM OLD.name
           AND ((OLD.applies_to = 'all' AND t.batch_id IS NULL)
             OR (OLD.applies_to = 'batches' AND t.batch_id = ANY (OLD.batch_ids)));
    END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        IF NEW.applies_to = 'all' THEN
            INSERT INTO public.tuition_timings (batch_id, date, is_holiday, holiday_reason, created_by, updated_by)
            VALUES (NULL, NEW.date, true, NEW.name, auth.uid(), auth.uid())
            ON CONFLICT (date) WHERE batch_id IS NULL
            DO UPDATE SET is_holiday = true, holiday_reason = EXCLUDED.holiday_reason, updated_by = EXCLUDED.updated_by;
        ELSE
            FOREACH b IN ARRAY NEW.batch_ids LOOP
                IF EXISTS (SELECT 1 FROM public.batches WHERE id = b) THEN
                    INSERT INTO public.tuition_timings (batch_id, date, is_holiday, holiday_reason, created_by, updated_by)
                    VALUES (b, NEW.date, true, NEW.name, auth.uid(), auth.uid())
                    ON CONFLICT (batch_id, date) WHERE batch_id IS NOT NULL
                    DO UPDATE SET is_holiday = true, holiday_reason = EXCLUDED.holiday_reason, updated_by = EXCLUDED.updated_by;
                END IF;
            END LOOP;
        END IF;
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_holidays_sync_timings ON public.holidays;
CREATE TRIGGER trg_holidays_sync_timings AFTER INSERT OR UPDATE OR DELETE ON public.holidays
    FOR EACH ROW EXECUTE FUNCTION public.holidays_sync_timings();

-- =========================================================================================================
-- 3. Payroll
-- =========================================================================================================
CREATE TABLE IF NOT EXISTS public.tutor_pay_rules (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tutor_id       uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    type           text NOT NULL CHECK (type IN ('per_class', 'per_hour', 'fixed_monthly', 'per_student')),
    rate           integer NOT NULL CHECK (rate BETWEEN 0 AND 100000000),
    -- NULL = the tutor's default rule; set = override for that batch only.
    batch_id       uuid REFERENCES public.batches(id) ON DELETE CASCADE,
    effective_from date NOT NULL DEFAULT ((now() AT TIME ZONE 'Asia/Kolkata')::date),
    notes          text CHECK (notes IS NULL OR length(notes) <= 300),
    created_by     uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_tutor_pay_rules_tutor ON public.tutor_pay_rules (tutor_id, effective_from DESC);

CREATE TABLE IF NOT EXISTS public.payroll_runs (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    month       smallint NOT NULL CHECK (month BETWEEN 1 AND 12),
    year        smallint NOT NULL CHECK (year BETWEEN 2020 AND 2100),
    status      text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'approved', 'paid')),
    notes       text CHECK (notes IS NULL OR length(notes) <= 1000),
    created_by  uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    approved_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    approved_at timestamptz,
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),
    UNIQUE (year, month)
);

CREATE TABLE IF NOT EXISTS public.payroll_lines (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    run_id            uuid NOT NULL REFERENCES public.payroll_runs(id) ON DELETE CASCADE,
    tutor_id          uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    classes           integer NOT NULL DEFAULT 0 CHECK (classes >= 0),
    minutes           integer NOT NULL DEFAULT 0 CHECK (minutes >= 0),
    students          integer NOT NULL DEFAULT 0 CHECK (students >= 0),
    base_amount       integer NOT NULL DEFAULT 0 CHECK (base_amount >= 0),
    -- [{kind: bonus|deduction|advance, amount: paise > 0, reason}]; bonus adds, deduction / advance subtract.
    adjustments       jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(adjustments) = 'array'),
    adjustments_total integer NOT NULL DEFAULT 0,
    net_amount        integer NOT NULL DEFAULT 0,
    -- [{batch_id, batch_name, type, rate, qty, amount, estimated}] as shown on the payslip.
    breakdown         jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(breakdown) = 'array'),
    -- {batch_id: paise}: base pay split across batches (batch profitability).
    batch_share       jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(batch_share) = 'object'),
    status            text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'paid')),
    paid_on           date,
    payment_method    text CHECK (payment_method IS NULL OR payment_method IN ('cash', 'upi', 'bank', 'card', 'other')),
    reference_no      text CHECK (reference_no IS NULL OR length(reference_no) <= 80),
    expense_id        uuid REFERENCES public.expenses(id) ON DELETE SET NULL,
    paid_by           uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at        timestamptz NOT NULL DEFAULT now(),
    updated_at        timestamptz NOT NULL DEFAULT now(),
    UNIQUE (run_id, tutor_id)
);
CREATE INDEX IF NOT EXISTS idx_payroll_lines_tutor ON public.payroll_lines (tutor_id);
CREATE INDEX IF NOT EXISTS idx_payroll_lines_expense ON public.payroll_lines (expense_id) WHERE expense_id IS NOT NULL;

-- Run status machine: draft -> approved -> paid (paid is set by payroll_mark_paid when every tutor is paid);
-- approved -> draft (reopen) only while nobody is paid; only drafts can be deleted.
CREATE OR REPLACE FUNCTION public.payroll_runs_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status <> 'draft' THEN
            RAISE EXCEPTION 'Only a draft payroll can be deleted. Reopen it first.' USING ERRCODE = 'P0001';
        END IF;
        RETURN OLD;
    END IF;
    NEW.updated_at := now();
    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF OLD.status = 'draft' AND NEW.status = 'approved' THEN
            IF NOT EXISTS (SELECT 1 FROM public.payroll_lines WHERE run_id = NEW.id) THEN
                RAISE EXCEPTION 'Calculate the payroll before approving it.' USING ERRCODE = 'P0001';
            END IF;
            NEW.approved_by := auth.uid();
            NEW.approved_at := now();
        ELSIF OLD.status = 'approved' AND NEW.status = 'draft' THEN
            IF EXISTS (SELECT 1 FROM public.payroll_lines WHERE run_id = NEW.id AND status = 'paid') THEN
                RAISE EXCEPTION 'Some tutors are already paid, so this payroll can no longer be reopened.' USING ERRCODE = 'P0001';
            END IF;
            NEW.approved_by := NULL;
            NEW.approved_at := NULL;
        ELSIF OLD.status = 'approved' AND NEW.status = 'paid' THEN
            IF EXISTS (SELECT 1 FROM public.payroll_lines WHERE run_id = NEW.id AND status <> 'paid') THEN
                RAISE EXCEPTION 'Pay every tutor before closing this payroll.' USING ERRCODE = 'P0001';
            END IF;
        ELSE
            RAISE EXCEPTION 'A payroll cannot move from % to %.', OLD.status, NEW.status USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payroll_runs_guard ON public.payroll_runs;
CREATE TRIGGER trg_payroll_runs_guard BEFORE UPDATE OR DELETE ON public.payroll_runs
    FOR EACH ROW EXECUTE FUNCTION public.payroll_runs_guard();

-- Lines: net = base + bonuses - deductions - advances (computed here, never trusted from the client); frozen once
-- the run is approved; 'paid' only through payroll_mark_paid() (which books the expense).
CREATE OR REPLACE FUNCTION public.payroll_lines_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_status text;
    v_total  bigint := 0;
    a        jsonb;
    v_amt    bigint;
BEGIN
    SELECT status INTO v_status FROM public.payroll_runs WHERE id = COALESCE(NEW.run_id, OLD.run_id);

    IF TG_OP = 'DELETE' THEN
        IF v_status IS NOT NULL AND v_status <> 'draft' THEN
            RAISE EXCEPTION 'This payroll is approved. Reopen it to make changes.' USING ERRCODE = 'P0001';
        END IF;
        RETURN OLD;
    END IF;

    FOR a IN SELECT * FROM jsonb_array_elements(NEW.adjustments) LOOP
        v_amt := COALESCE((a ->> 'amount')::bigint, 0);
        IF v_amt <= 0 OR COALESCE(a ->> 'kind', '') NOT IN ('bonus', 'deduction', 'advance') THEN
            RAISE EXCEPTION 'Each adjustment needs a kind (bonus, deduction or advance) and an amount above zero.' USING ERRCODE = '22023';
        END IF;
        v_total := v_total + CASE WHEN a ->> 'kind' = 'bonus' THEN v_amt ELSE -v_amt END;
    END LOOP;
    NEW.adjustments_total := v_total;
    NEW.net_amount := NEW.base_amount + v_total;

    IF TG_OP = 'UPDATE' THEN
        NEW.updated_at := now();
        IF v_status IS NOT NULL AND v_status <> 'draft' AND (
               NEW.run_id <> OLD.run_id OR NEW.tutor_id <> OLD.tutor_id OR NEW.base_amount <> OLD.base_amount
            OR NEW.adjustments <> OLD.adjustments OR NEW.breakdown <> OLD.breakdown OR NEW.batch_share <> OLD.batch_share
            OR NEW.classes <> OLD.classes OR NEW.minutes <> OLD.minutes OR NEW.students <> OLD.students) THEN
            RAISE EXCEPTION 'This payroll is approved. Reopen it to make changes.' USING ERRCODE = 'P0001';
        END IF;
        IF OLD.status = 'paid' AND NEW.status <> 'paid' THEN
            RAISE EXCEPTION 'This tutor is already paid.' USING ERRCODE = 'P0001';
        END IF;
        IF OLD.status = 'pending' AND NEW.status = 'paid' AND current_setting('svr.payroll_paying', true) IS DISTINCT FROM 'on' THEN
            RAISE EXCEPTION 'Use "Mark paid" so the salary is also booked as an expense.' USING ERRCODE = 'P0001';
        END IF;
    ELSIF v_status IS NOT NULL AND v_status <> 'draft' THEN
        RAISE EXCEPTION 'This payroll is approved. Reopen it to make changes.' USING ERRCODE = 'P0001';
    ELSIF NEW.status = 'paid' THEN
        RAISE EXCEPTION 'Use "Mark paid" so the salary is also booked as an expense.' USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payroll_lines_guard ON public.payroll_lines;
CREATE TRIGGER trg_payroll_lines_guard BEFORE INSERT OR UPDATE OR DELETE ON public.payroll_lines
    FOR EACH ROW EXECUTE FUNCTION public.payroll_lines_guard();

-- Classes a tutor took: one per (batch, date) attendance register they marked. Admin only.
CREATE OR REPLACE FUNCTION public.payroll_class_days(p_from date, p_to date)
RETURNS TABLE (tutor_id uuid, batch_id uuid, date date, present integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF public.get_auth_role() IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'Only admins can run payroll' USING ERRCODE = '42501';
    END IF;
    IF p_to < p_from OR p_to - p_from > 62 THEN
        RAISE EXCEPTION 'Choose a period of at most two months' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY
        SELECT a.marked_by, a.batch_id, a.date, (count(*) FILTER (WHERE a.status IN ('present', 'late')))::integer
          FROM public.attendance a
          JOIN public.profiles p ON p.id = a.marked_by AND p.role = 'tutor'
         WHERE a.date BETWEEN p_from AND p_to
         GROUP BY a.marked_by, a.batch_id, a.date;
END;
$$;

-- =========================================================================================================
-- 4. Owner settings (approval rules + 2FA policy) and approval requests
-- =========================================================================================================
CREATE TABLE IF NOT EXISTS public.owner_settings (
    id                smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    -- {type: {required: bool, threshold: paise}}: a request is needed when required and amount >= threshold.
    approval_rules    jsonb NOT NULL DEFAULT '{
        "refund":          {"required": true,  "threshold": 0},
        "discount":        {"required": true,  "threshold": 0},
        "fee_waiver":      {"required": true,  "threshold": 0},
        "delete_student":  {"required": true,  "threshold": 0},
        "payroll_payment": {"required": false, "threshold": 0}
    }'::jsonb CHECK (jsonb_typeof(approval_rules) = 'object'),
    require_admin_mfa boolean NOT NULL DEFAULT false,
    updated_by        uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at        timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.owner_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.owner_settings_touch()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    NEW.updated_by := auth.uid();
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_owner_settings_touch ON public.owner_settings;
CREATE TRIGGER trg_owner_settings_touch BEFORE UPDATE ON public.owner_settings
    FOR EACH ROW EXECUTE FUNCTION public.owner_settings_touch();

-- True when [p_type] needs the owner's approval for [p_amount] paise. The owner (full admin) never needs one.
CREATE OR REPLACE FUNCTION public.approval_required(p_type text, p_amount bigint DEFAULT NULL)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT NOT public.is_full_admin() AND COALESCE((
        SELECT COALESCE((s.approval_rules -> p_type ->> 'required')::boolean, false)
           AND COALESCE(p_amount, 0) >= COALESCE((s.approval_rules -> p_type ->> 'threshold')::bigint, 0)
          FROM public.owner_settings s WHERE s.id = 1), false);
$$;

CREATE TABLE IF NOT EXISTS public.approval_requests (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    type         text NOT NULL CHECK (type IN ('refund', 'discount', 'fee_waiver', 'delete_student', 'payroll_payment', 'other')),
    payload      jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(payload) = 'object'),
    amount       integer CHECK (amount IS NULL OR amount >= 0),
    summary      text NOT NULL CHECK (length(trim(summary)) BETWEEN 1 AND 300),
    reason       text CHECK (reason IS NULL OR length(reason) <= 1000),
    requested_by uuid NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
    status       text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'failed', 'cancelled')),
    decided_by   uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    decided_at   timestamptz,
    note         text CHECK (note IS NULL OR length(note) <= 1000),
    result       jsonb,
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_approval_requests_status ON public.approval_requests (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_approval_requests_requester ON public.approval_requests (requested_by, created_at DESC);

-- Payroll payment: needs the owner's approval when the rule says so (enforced here, not only in the app).
CREATE OR REPLACE FUNCTION public.payroll_mark_paid(p_line_id uuid, p_paid_on date, p_method text, p_reference text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    l         public.payroll_lines%ROWTYPE;
    r         public.payroll_runs%ROWTYPE;
    v_name    text;
    v_expense uuid;
    v_closed  boolean := false;
BEGIN
    IF public.get_auth_role() IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'Only admins can pay salaries' USING ERRCODE = '42501';
    END IF;
    IF p_method IS NULL OR p_method NOT IN ('cash', 'upi', 'bank', 'card', 'other') THEN
        RAISE EXCEPTION 'Choose how the salary was paid' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO l FROM public.payroll_lines WHERE id = p_line_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payroll line not found' USING ERRCODE = 'P0002';
    END IF;
    SELECT * INTO r FROM public.payroll_runs WHERE id = l.run_id FOR UPDATE;
    IF r.status = 'draft' THEN
        RAISE EXCEPTION 'Approve this payroll before paying it.' USING ERRCODE = 'P0001';
    END IF;
    IF l.status = 'paid' THEN
        RETURN jsonb_build_object('already_paid', true, 'expense_id', l.expense_id);
    END IF;
    IF public.approval_required('payroll_payment', l.net_amount) THEN
        RAISE EXCEPTION 'This salary payment needs the owner''s approval.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(NULLIF(trim(full_name), ''), email) INTO v_name FROM public.profiles WHERE id = l.tutor_id;
    IF l.net_amount > 0 THEN
        INSERT INTO public.expenses (category, title, amount, expense_date, payment_method, paid_to, tutor_id, reference_no, notes)
        VALUES ('salary',
                left('Salary · ' || COALESCE(v_name, 'Tutor') || ' · ' || to_char(make_date(r.year, r.month, 1), 'Mon YYYY'), 120),
                l.net_amount,
                COALESCE(p_paid_on, (now() AT TIME ZONE 'Asia/Kolkata')::date),
                p_method,
                left(COALESCE(v_name, 'Tutor'), 120),
                l.tutor_id,
                left(NULLIF(trim(COALESCE(p_reference, '')), ''), 80),
                'Booked automatically by Tutor Payroll')
        RETURNING id INTO v_expense;
    END IF;

    PERFORM set_config('svr.payroll_paying', 'on', true);
    UPDATE public.payroll_lines
       SET status = 'paid',
           paid_on = COALESCE(p_paid_on, (now() AT TIME ZONE 'Asia/Kolkata')::date),
           payment_method = p_method,
           reference_no = left(NULLIF(trim(COALESCE(p_reference, '')), ''), 80),
           expense_id = v_expense,
           paid_by = auth.uid()
     WHERE id = l.id;
    PERFORM set_config('svr.payroll_paying', 'off', true);

    IF NOT EXISTS (SELECT 1 FROM public.payroll_lines WHERE run_id = r.id AND status <> 'paid') THEN
        UPDATE public.payroll_runs SET status = 'paid' WHERE id = r.id AND status = 'approved';
        v_closed := true;
    END IF;
    RETURN jsonb_build_object('expense_id', v_expense, 'run_paid', v_closed);
END;
$$;

-- =========================================================================================================
-- 5. Audit log
-- =========================================================================================================
CREATE TABLE IF NOT EXISTS public.audit_log (
    id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    actor      uuid,           -- auth.uid(); NULL = the server / a cron job. No FK: history outlives accounts.
    action     text NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    table_name text NOT NULL,
    row_id     text,
    diff       jsonb NOT NULL DEFAULT '{}'::jsonb, -- {column: {old, new}}
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_audit_log_created ON public.audit_log (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_log_table ON public.audit_log (table_name, id DESC);
CREATE INDEX IF NOT EXISTS idx_audit_log_actor ON public.audit_log (actor, id DESC);
CREATE INDEX IF NOT EXISTS idx_audit_log_row ON public.audit_log (row_id);

CREATE OR REPLACE FUNCTION public.audit_trim(v jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
        WHEN v IS NULL THEN NULL
        WHEN jsonb_typeof(v) = 'string' AND length(v #>> '{}') > 200 THEN to_jsonb(left(v #>> '{}', 200) || '…')
        WHEN jsonb_typeof(v) IN ('object', 'array') AND length(v::text) > 400 THEN to_jsonb(left(v::text, 400) || '…')
        ELSE v
    END;
$$;

-- Generic row trigger. TG_ARGV[0] (optional) = comma-separated columns to watch (e.g. profiles: role,is_active);
-- otherwise every column but timestamps / bulky ones. An audit failure never blocks the real write.
CREATE OR REPLACE FUNCTION public.audit_row_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    o        jsonb := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
    n        jsonb := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
    only_cols text[] := CASE WHEN TG_NARGS > 0 AND TG_ARGV[0] <> '' THEN string_to_array(TG_ARGV[0], ',') END;
    skip     text[] := ARRAY['updated_at', 'created_at', 'notification_prefs', 'search_vector', 'embedding', 'fts'];
    d        jsonb := '{}'::jsonb;
    e        jsonb;
    k        text;
BEGIN
    FOR k IN SELECT jsonb_object_keys(COALESCE(n, o)) LOOP
        CONTINUE WHEN k = ANY (skip);
        CONTINUE WHEN only_cols IS NOT NULL AND NOT (k = ANY (only_cols));
        IF TG_OP = 'UPDATE' AND (o -> k) IS NOT DISTINCT FROM (n -> k) THEN
            CONTINUE;
        END IF;
        e := jsonb_strip_nulls(jsonb_build_object('old', public.audit_trim(o -> k), 'new', public.audit_trim(n -> k)));
        CONTINUE WHEN e = '{}'::jsonb; -- NULL on both sides (an empty column of a new / deleted row)
        d := d || jsonb_build_object(k, e);
    END LOOP;
    IF TG_OP = 'UPDATE' AND d = '{}'::jsonb THEN
        RETURN NULL;
    END IF;
    INSERT INTO public.audit_log (actor, action, table_name, row_id, diff)
    VALUES (auth.uid(), TG_OP, TG_TABLE_NAME, COALESCE(n ->> 'id', o ->> 'id'), d);
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'audit_row_change on % failed: %', TG_TABLE_NAME, SQLERRM;
    RETURN NULL;
END;
$$;

DO $$
DECLARE
    t record;
BEGIN
    FOR t IN SELECT * FROM (VALUES
        ('profiles', 'role,is_active'), ('payments', ''), ('enrollments', ''), ('batches', ''), ('marks', ''),
        ('batch_tutors', ''), ('parent_student', ''), ('expenses', ''), ('other_income', ''), ('admin_scopes', ''),
        ('tutor_pay_rules', ''), ('payroll_runs', ''), ('payroll_lines', ''), ('owner_settings', ''),
        ('rooms', ''), ('holidays', ''),
        -- fee tables (only when present; re-run this file after a fee migration adds them)
        ('fee_plans', ''), ('student_fee_overrides', ''), ('fee_rules', ''), ('fee_status', ''), ('leads', 'status,source,converted_student_id')
    ) AS v(tbl, cols) LOOP
        IF to_regclass('public.' || t.tbl) IS NOT NULL THEN
            EXECUTE format('DROP TRIGGER IF EXISTS trg_audit ON public.%I', t.tbl);
            EXECUTE format('CREATE TRIGGER trg_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.audit_row_change(%L)', t.tbl, t.cols);
        END IF;
    END LOOP;
END $$;

-- Owner-only search with keyset paging (p_before = last id of the previous page).
CREATE OR REPLACE FUNCTION public.audit_search(
    p_table text DEFAULT NULL, p_actor uuid DEFAULT NULL, p_from date DEFAULT NULL, p_to date DEFAULT NULL,
    p_q text DEFAULT NULL, p_before bigint DEFAULT NULL, p_limit integer DEFAULT 50)
RETURNS SETOF public.audit_log
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT l.*
      FROM public.audit_log l
     WHERE public.is_full_admin()
       AND (p_table IS NULL OR l.table_name = p_table)
       AND (p_actor IS NULL OR l.actor = p_actor)
       AND (p_from IS NULL OR l.created_at >= (p_from::timestamp AT TIME ZONE 'Asia/Kolkata'))
       AND (p_to IS NULL OR l.created_at < ((p_to + 1)::timestamp AT TIME ZONE 'Asia/Kolkata'))
       AND (p_before IS NULL OR l.id < p_before)
       AND (COALESCE(trim(p_q), '') = ''
            OR l.row_id = trim(p_q)
            -- ponytail: unindexed text scan, fine with a date range; add pg_trgm on diff::text if the log grows huge.
            OR l.diff::text ILIKE '%' || replace(replace(replace(trim(p_q), '\', '\\'), '%', '\%'), '_', '\_') || '%')
     ORDER BY l.id DESC
     LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
$$;

-- =========================================================================================================
-- 6. Backup runs (written by the server with the service key)
-- =========================================================================================================
CREATE TABLE IF NOT EXISTS public.backup_runs (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    trigger          text NOT NULL CHECK (trigger IN ('manual', 'cron', 'download')),
    status           text NOT NULL DEFAULT 'running' CHECK (status IN ('running', 'success', 'failed')),
    triggered_by     uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    started_at       timestamptz NOT NULL DEFAULT now(),
    finished_at      timestamptz,
    table_counts     jsonb,
    size_bytes       bigint,
    drive_folder_url text,
    drive_file_url   text,
    error            text
);
CREATE INDEX IF NOT EXISTS idx_backup_runs_started ON public.backup_runs (started_at DESC);

-- =========================================================================================================
-- 7. Growth analytics (admin only; heavy aggregation stays in the database)
-- =========================================================================================================
CREATE OR REPLACE FUNCTION public.admin_growth(p_months integer DEFAULT 12, p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_today   date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_cur     date := date_trunc('month', (now() AT TIME ZONE 'Asia/Kolkata'))::date;
    v_months  integer := LEAST(GREATEST(COALESCE(p_months, 12), 3), 24);
    v_start   date;
    v_start_ts timestamptz;
    v_from    date;
    v_to      date;
    v_from_ts timestamptz;
    v_to_ts   timestamptz;
    v_out     jsonb;
    v_funnel  jsonb := NULL;
    v_source  jsonb := NULL;
    v_plan    bigint := NULL;
    v_link    text;
BEGIN
    IF public.get_auth_role() IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'Only admins can view growth analytics' USING ERRCODE = '42501';
    END IF;
    v_start := (v_cur - make_interval(months => v_months - 1))::date;
    v_start_ts := v_start::timestamp AT TIME ZONE 'Asia/Kolkata';
    v_from := COALESCE(p_from, v_cur);
    v_to := LEAST(COALESCE(p_to, v_today), v_today);
    IF v_to < v_from THEN v_to := v_from; END IF;
    v_from_ts := v_from::timestamp AT TIME ZONE 'Asia/Kolkata';
    v_to_ts := (v_to + 1)::timestamp AT TIME ZONE 'Asia/Kolkata';

    WITH
    months AS (SELECT generate_series(v_start, v_cur, interval '1 month')::date AS m),
    act AS (
        SELECT DISTINCT a.student_id, a.batch_id, date_trunc('month', a.date)::date AS m
          FROM public.attendance a
         WHERE a.date >= (v_start - interval '1 month')::date AND a.status IN ('present', 'late')),
    act_s AS (SELECT DISTINCT student_id, m FROM act),
    rev AS (
        SELECT date_trunc('month', COALESCE(p.paid_at, p.created_at) AT TIME ZONE 'Asia/Kolkata')::date AS m,
               sum(p.amount)::bigint AS amount, count(DISTINCT p.student_id) AS payers
          FROM public.payments p
         WHERE p.status = 'paid' AND p.amount > 0 AND COALESCE(p.paid_at, p.created_at) >= v_start_ts
         GROUP BY 1),
    st AS (
        SELECT id, date_trunc('month', created_at AT TIME ZONE 'Asia/Kolkata')::date AS cm
          FROM public.profiles WHERE role = 'student' AND created_at >= v_start_ts),
    coh AS (SELECT cm, count(*) AS size FROM st GROUP BY cm),
    paid_all AS (
        SELECT student_id, sum(amount)::bigint AS total
          FROM public.payments WHERE status = 'paid' AND amount > 0 GROUP BY student_id),
    fees_p AS (
        SELECT p.student_id, sum(p.amount)::bigint AS amt
          FROM public.payments p
         WHERE p.status = 'paid' AND p.amount > 0
           AND COALESCE(p.paid_at, p.created_at) >= v_from_ts AND COALESCE(p.paid_at, p.created_at) < v_to_ts
         GROUP BY 1),
    sb AS (
        SELECT student_id, batch_id, count(*) OVER (PARTITION BY student_id) AS n
          FROM public.enrollments WHERE is_active),
    fee_b AS (SELECT sb.batch_id, round(sum(f.amt::numeric / sb.n))::bigint AS fees FROM fees_p f JOIN sb USING (student_id) GROUP BY 1),
    pay_b AS (
        SELECT e.key::uuid AS batch_id, sum(e.value::bigint) AS cost
          FROM public.payroll_lines l
          JOIN public.payroll_runs r ON r.id = l.run_id
          CROSS JOIN LATERAL jsonb_each_text(l.batch_share) e
         WHERE r.status IN ('approved', 'paid')
           AND make_date(r.year, r.month, 1) BETWEEN date_trunc('month', v_from)::date AND v_to
           AND e.key ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
         GROUP BY 1),
    exp AS (
        SELECT x.batch_id, x.amount FROM public.expenses x
         WHERE x.expense_date BETWEEN v_from AND v_to
           AND NOT EXISTS (SELECT 1 FROM public.payroll_lines l WHERE l.expense_id = x.id)),
    exp_b AS (SELECT batch_id, sum(amount)::bigint AS amt FROM exp WHERE batch_id IS NOT NULL GROUP BY 1),
    seats AS (SELECT batch_id, count(*) AS n FROM public.enrollments WHERE is_active GROUP BY 1),
    active_b AS (SELECT b.id, b.name, b.capacity, COALESCE(s.n, 0) AS seats FROM public.batches b LEFT JOIN seats s ON s.batch_id = b.id WHERE b.is_active),
    pool AS (
        SELECT (SELECT COALESCE(sum(amount), 0) FROM exp WHERE batch_id IS NULL)::numeric AS amt,
               GREATEST((SELECT COALESCE(sum(seats), 0) FROM active_b), 1)::numeric AS seats),
    latest_fee AS (
        SELECT DISTINCT ON (p.student_id) p.student_id, p.amount
          FROM public.payments p
          JOIN public.profiles s ON s.id = p.student_id AND s.role = 'student' AND s.is_active
         WHERE p.status = 'paid' AND p.amount > 0
         ORDER BY p.student_id, COALESCE(p.paid_at, p.created_at) DESC)
    SELECT jsonb_build_object(
        'generated_at', now(),
        'period', jsonb_build_object('from', v_from, 'to', v_to),
        'series', (
            SELECT jsonb_agg(jsonb_build_object(
                'month', to_char(months.m, 'YYYY-MM'),
                'active', (SELECT count(*) FROM act_s WHERE act_s.m = months.m),
                'prev_active', (SELECT count(*) FROM act_s WHERE act_s.m = (months.m - interval '1 month')::date),
                'churned', (SELECT count(*) FROM act_s p WHERE p.m = (months.m - interval '1 month')::date
                              AND NOT EXISTS (SELECT 1 FROM act_s c WHERE c.student_id = p.student_id AND c.m = months.m)),
                'new_students', (SELECT COALESCE(sum(size), 0) FROM coh WHERE coh.cm = months.m),
                'revenue', COALESCE((SELECT amount FROM rev WHERE rev.m = months.m), 0),
                'payers', COALESCE((SELECT payers FROM rev WHERE rev.m = months.m), 0)
            ) ORDER BY months.m) FROM months),
        'cohorts', (
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'cohort', to_char(coh.cm, 'YYYY-MM'),
                'size', coh.size,
                'active', (
                    SELECT jsonb_agg((SELECT count(*) FROM act_s a JOIN st s ON s.id = a.student_id
                                       WHERE s.cm = coh.cm AND a.m = (coh.cm + make_interval(months => k))::date) ORDER BY k)
                      FROM generate_series(0, ((extract(year FROM age(v_cur, coh.cm)) * 12 + extract(month FROM age(v_cur, coh.cm)))::integer)) k)
            ) ORDER BY coh.cm), '[]'::jsonb) FROM coh),
        'ltv', jsonb_build_object(
            'paying_students', (SELECT count(*) FROM paid_all),
            'total', (SELECT COALESCE(sum(total), 0) FROM paid_all),
            'by_batch', (
                SELECT COALESCE(jsonb_agg(x ORDER BY (x ->> 'total')::bigint DESC), '[]'::jsonb) FROM (
                    SELECT jsonb_build_object('batch_id', b.id, 'name', b.name, 'is_active', b.is_active,
                                              'students', count(DISTINCT e.student_id),
                                              'total', COALESCE(sum(pa.total), 0)) AS x
                      FROM public.batches b
                      JOIN public.enrollments e ON e.batch_id = b.id
                      LEFT JOIN paid_all pa ON pa.student_id = e.student_id
                     GROUP BY b.id, b.name, b.is_active) q)),
        'profit', (
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'batch_id', ab.id, 'name', ab.name, 'students', ab.seats,
                'fees', COALESCE(fb.fees, 0),
                'payroll', COALESCE(pb.cost, 0),
                'expenses', COALESCE(eb.amt, 0) + round((SELECT amt FROM pool) * ab.seats / (SELECT seats FROM pool))::bigint
            ) ORDER BY ab.name), '[]'::jsonb)
              FROM active_b ab
              LEFT JOIN fee_b fb ON fb.batch_id = ab.id
              LEFT JOIN pay_b pb ON pb.batch_id = ab.id
              LEFT JOIN exp_b eb ON eb.batch_id = ab.id),
        'unassigned_fees', (SELECT COALESCE(sum(f.amt), 0) FROM fees_p f WHERE NOT EXISTS (SELECT 1 FROM sb WHERE sb.student_id = f.student_id)),
        'seat_fill', (
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'batch_id', ab.id, 'name', ab.name, 'capacity', ab.capacity, 'active', ab.seats,
                'trend', (SELECT jsonb_agg((SELECT count(DISTINCT a.student_id) FROM act a WHERE a.batch_id = ab.id AND a.m = mm.m) ORDER BY mm.m)
                            FROM (SELECT m FROM months ORDER BY m DESC LIMIT 6) mm)
            ) ORDER BY ab.name), '[]'::jsonb) FROM active_b ab),
        'forecast_inputs', jsonb_build_object(
            'active_students', (SELECT count(*) FROM public.profiles WHERE role = 'student' AND is_active),
            'expected_monthly', (SELECT COALESCE(sum(amount), 0) FROM latest_fee),
            'students_with_fee', (SELECT count(*) FROM latest_fee))
    ) INTO v_out;

    -- Admissions funnel + LTV by source: only when a `leads` table exists (another module owns it).
    IF to_regclass('public.leads') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'leads' AND column_name = 'status') THEN
            BEGIN
                EXECUTE 'SELECT COALESCE(jsonb_object_agg(s, n), ''{}''::jsonb) FROM (SELECT status::text AS s, count(*) AS n FROM public.leads GROUP BY 1) q'
                   INTO v_funnel;
            EXCEPTION WHEN OTHERS THEN v_funnel := NULL;
            END;
        END IF;
        SELECT column_name INTO v_link FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = 'leads' AND column_name IN ('student_id', 'converted_student_id', 'profile_id')
         ORDER BY column_name LIMIT 1;
        IF v_link IS NOT NULL AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'leads' AND column_name = 'source') THEN
            BEGIN
                EXECUTE format(
                    'SELECT COALESCE(jsonb_agg(jsonb_build_object(''source'', s, ''students'', n, ''total'', t) ORDER BY t DESC), ''[]''::jsonb)
                       FROM (SELECT COALESCE(NULLIF(trim(l.source::text), ''''), ''Unknown'') AS s, count(DISTINCT l.%1$I) AS n,
                                    COALESCE(sum(pa.total), 0) AS t
                               FROM public.leads l
                               LEFT JOIN (SELECT student_id, sum(amount)::bigint AS total FROM public.payments
                                           WHERE status = ''paid'' AND amount > 0 GROUP BY student_id) pa ON pa.student_id = l.%1$I
                              WHERE l.%1$I IS NOT NULL GROUP BY 1) q', v_link)
                   INTO v_source;
            EXCEPTION WHEN OTHERS THEN v_source := NULL;
            END;
        END IF;
    END IF;
    -- Fee plans (20261006_fee_automation.sql): this month's fee of every active student = latest plan of each active
    -- batch, replaced by a custom fee / reduced by a discount override. ponytail: students with an override but no
    -- batch plan are left out.
    IF to_regclass('public.fee_plans') IS NOT NULL AND to_regclass('public.student_fee_overrides') IS NOT NULL THEN
        BEGIN
            EXECUTE $q$
                WITH s AS (
                    SELECT e.student_id, sum(fp.monthly_fee)::bigint AS plan
                      FROM public.enrollments e
                      JOIN public.profiles p ON p.id = e.student_id AND p.is_active AND p.role = 'student'
                      JOIN LATERAL (SELECT f.monthly_fee FROM public.fee_plans f
                                     WHERE f.batch_id = e.batch_id AND f.effective_from <= $1
                                     ORDER BY f.effective_from DESC LIMIT 1) fp ON true
                     WHERE e.is_active
                     GROUP BY e.student_id),
                o AS (
                    SELECT DISTINCT ON (student_id) student_id, custom_fee, discount_type, discount_value
                      FROM public.student_fee_overrides
                     WHERE valid_from <= $1 AND (valid_to IS NULL OR valid_to >= $1)
                     ORDER BY student_id, valid_from DESC)
                SELECT COALESCE(sum(GREATEST(0, CASE o.discount_type
                           WHEN 'percent' THEN round(COALESCE(o.custom_fee, s.plan) * (100 - o.discount_value) / 100.0)
                           WHEN 'flat' THEN COALESCE(o.custom_fee, s.plan) - o.discount_value
                           ELSE COALESCE(o.custom_fee, s.plan) END)), 0)::bigint
                  FROM s LEFT JOIN o USING (student_id)
            $q$ INTO v_plan USING v_cur;
        EXCEPTION WHEN OTHERS THEN v_plan := NULL;
        END;
    END IF;
    RETURN v_out || jsonb_build_object('funnel', v_funnel, 'ltv_by_source', v_source, 'plan_monthly', v_plan);
END;
$$;

-- Drill-down lists behind every growth number (max 500 rows).
--  kind: cohort (key YYYY-MM[:offset]) | active (YYYY-MM) | churned (YYYY-MM) | payers (YYYY-MM)
--        | ltv (batch id, '' = everyone who paid) | batch (batch id: active students, value = fees paid in period)
CREATE OR REPLACE FUNCTION public.admin_growth_list(p_kind text, p_key text DEFAULT '', p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (id uuid, name text, value bigint, detail text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_m      date;
    v_off    integer := 0;
    v_batch  uuid;
    v_today  date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_from   date := COALESCE(p_from, date_trunc('month', (now() AT TIME ZONE 'Asia/Kolkata'))::date);
    v_to     date := COALESCE(p_to, (now() AT TIME ZONE 'Asia/Kolkata')::date);
BEGIN
    IF public.get_auth_role() IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'Only admins can view growth analytics' USING ERRCODE = '42501';
    END IF;
    IF p_kind IN ('cohort', 'active', 'churned', 'payers') THEN
        BEGIN
            v_m := to_date(split_part(p_key, ':', 1) || '-01', 'YYYY-MM-DD');
            v_off := COALESCE(NULLIF(split_part(p_key, ':', 2), '')::integer, 0);
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Invalid month' USING ERRCODE = '22023';
        END;
    ELSIF p_kind IN ('ltv', 'batch') AND COALESCE(p_key, '') <> '' THEN
        BEGIN
            v_batch := p_key::uuid;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Invalid batch' USING ERRCODE = '22023';
        END;
    END IF;

    IF p_kind = 'cohort' THEN
        RETURN QUERY
            SELECT s.id, COALESCE(NULLIF(trim(s.full_name), ''), s.email),
                   (SELECT count(DISTINCT a.date) FROM public.attendance a
                     WHERE a.student_id = s.id AND a.status IN ('present', 'late')
                       AND date_trunc('month', a.date)::date = (v_m + make_interval(months => v_off))::date)::bigint AS v,
                   CASE WHEN s.is_active THEN 'Account active' ELSE 'Account inactive' END
              FROM public.profiles s
             WHERE s.role = 'student' AND date_trunc('month', s.created_at AT TIME ZONE 'Asia/Kolkata')::date = v_m
             ORDER BY v DESC, 2 LIMIT 500;
    ELSIF p_kind = 'active' THEN
        RETURN QUERY
            SELECT s.id, COALESCE(NULLIF(trim(s.full_name), ''), s.email), count(DISTINCT a.date)::bigint, 'days attended'
              FROM public.attendance a JOIN public.profiles s ON s.id = a.student_id
             WHERE a.status IN ('present', 'late') AND date_trunc('month', a.date)::date = v_m
             GROUP BY s.id ORDER BY 3 DESC, 2 LIMIT 500;
    ELSIF p_kind = 'churned' THEN
        RETURN QUERY
            SELECT s.id, COALESCE(NULLIF(trim(s.full_name), ''), s.email), 0::bigint,
                   'Last attended ' || to_char(max(a.date), 'DD Mon YYYY')
              FROM public.attendance a JOIN public.profiles s ON s.id = a.student_id
             WHERE a.status IN ('present', 'late') AND date_trunc('month', a.date)::date = (v_m - interval '1 month')::date
               AND NOT EXISTS (SELECT 1 FROM public.attendance c WHERE c.student_id = a.student_id AND c.status IN ('present', 'late')
                                 AND date_trunc('month', c.date)::date = v_m)
             GROUP BY s.id ORDER BY 2 LIMIT 500;
    ELSIF p_kind = 'payers' THEN
        RETURN QUERY
            SELECT s.id, COALESCE(NULLIF(trim(s.full_name), ''), s.email), sum(p.amount)::bigint, count(*) || ' payment(s)'
              FROM public.payments p JOIN public.profiles s ON s.id = p.student_id
             WHERE p.status = 'paid' AND p.amount > 0
               AND date_trunc('month', COALESCE(p.paid_at, p.created_at) AT TIME ZONE 'Asia/Kolkata')::date = v_m
             GROUP BY s.id ORDER BY 3 DESC LIMIT 500;
    ELSIF p_kind = 'ltv' THEN
        RETURN QUERY
            SELECT s.id, COALESCE(NULLIF(trim(s.full_name), ''), s.email), COALESCE(sum(p.amount), 0)::bigint,
                   CASE WHEN s.is_active THEN 'Active' ELSE 'Inactive' END
              FROM public.profiles s
              LEFT JOIN public.payments p ON p.student_id = s.id AND p.status = 'paid' AND p.amount > 0
             WHERE s.role = 'student'
               AND (v_batch IS NULL OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.student_id = s.id AND e.batch_id = v_batch))
             GROUP BY s.id
            HAVING v_batch IS NOT NULL OR COALESCE(sum(p.amount), 0) > 0
             ORDER BY 3 DESC LIMIT 500;
    ELSIF p_kind = 'batch' THEN
        RETURN QUERY
            SELECT s.id, COALESCE(NULLIF(trim(s.full_name), ''), s.email),
                   (SELECT COALESCE(sum(p.amount), 0) FROM public.payments p
                     WHERE p.student_id = s.id AND p.status = 'paid' AND p.amount > 0
                       AND COALESCE(p.paid_at, p.created_at) >= (v_from::timestamp AT TIME ZONE 'Asia/Kolkata')
                       AND COALESCE(p.paid_at, p.created_at) < ((LEAST(v_to, v_today) + 1)::timestamp AT TIME ZONE 'Asia/Kolkata'))::bigint AS v,
                   'paid in period'
              FROM public.enrollments e JOIN public.profiles s ON s.id = e.student_id
             WHERE e.batch_id = v_batch AND e.is_active
             ORDER BY v DESC, 2 LIMIT 500;
    ELSE
        RAISE EXCEPTION 'Unknown list' USING ERRCODE = '22023';
    END IF;
END;
$$;

-- =========================================================================================================
-- 8. Row level security
-- =========================================================================================================
ALTER TABLE public.rooms             ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.holidays          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tutor_pay_rules   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payroll_runs      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payroll_lines     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_settings    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.approval_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_log         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.backup_runs       ENABLE ROW LEVEL SECURITY;

-- Rooms / holidays: everyone signed in reads (timetables, attendance), admins write.
DROP POLICY IF EXISTS "Signed-in users read rooms" ON public.rooms;
CREATE POLICY "Signed-in users read rooms" ON public.rooms FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins manage rooms" ON public.rooms;
CREATE POLICY "Admins manage rooms" ON public.rooms FOR ALL TO authenticated
    USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');

DROP POLICY IF EXISTS "Signed-in users read holidays" ON public.holidays;
CREATE POLICY "Signed-in users read holidays" ON public.holidays FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins manage holidays" ON public.holidays;
CREATE POLICY "Admins manage holidays" ON public.holidays FOR ALL TO authenticated
    USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');

-- Payroll: admins everything; a tutor reads their own rules and their own lines of approved / paid runs.
DROP POLICY IF EXISTS "Admins manage pay rules" ON public.tutor_pay_rules;
CREATE POLICY "Admins manage pay rules" ON public.tutor_pay_rules FOR ALL TO authenticated
    USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');
DROP POLICY IF EXISTS "Tutors read own pay rules" ON public.tutor_pay_rules;
CREATE POLICY "Tutors read own pay rules" ON public.tutor_pay_rules FOR SELECT TO authenticated
    USING (tutor_id = (select auth.uid()));

DROP POLICY IF EXISTS "Admins manage payroll runs" ON public.payroll_runs;
CREATE POLICY "Admins manage payroll runs" ON public.payroll_runs FOR ALL TO authenticated
    USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');
DROP POLICY IF EXISTS "Tutors read released payroll runs" ON public.payroll_runs;
CREATE POLICY "Tutors read released payroll runs" ON public.payroll_runs FOR SELECT TO authenticated
    USING (status <> 'draft' AND (select public.get_auth_role()) = 'tutor');

DROP POLICY IF EXISTS "Admins manage payroll lines" ON public.payroll_lines;
CREATE POLICY "Admins manage payroll lines" ON public.payroll_lines FOR ALL TO authenticated
    USING ((select public.get_auth_role()) = 'admin') WITH CHECK ((select public.get_auth_role()) = 'admin');
DROP POLICY IF EXISTS "Tutors read own payslips" ON public.payroll_lines;
CREATE POLICY "Tutors read own payslips" ON public.payroll_lines FOR SELECT TO authenticated
    USING (tutor_id = (select auth.uid())
           AND EXISTS (SELECT 1 FROM public.payroll_runs r WHERE r.id = run_id AND r.status <> 'draft'));

-- Owner settings: every admin / tutor reads (the app checks rules before asking); only the owner writes.
DROP POLICY IF EXISTS "Staff read owner settings" ON public.owner_settings;
CREATE POLICY "Staff read owner settings" ON public.owner_settings FOR SELECT TO authenticated
    USING ((select public.get_auth_role()) IN ('admin', 'tutor'));
DROP POLICY IF EXISTS "Owner updates owner settings" ON public.owner_settings;
CREATE POLICY "Owner updates owner settings" ON public.owner_settings FOR UPDATE TO authenticated
    USING ((select public.is_full_admin())) WITH CHECK ((select public.is_full_admin()));

-- Approval requests: staff file their own; the owner sees and decides all; a requester may cancel a pending one.
DROP POLICY IF EXISTS "Read approval requests" ON public.approval_requests;
CREATE POLICY "Read approval requests" ON public.approval_requests FOR SELECT TO authenticated
    USING ((select public.is_full_admin()) OR requested_by = (select auth.uid()));
DROP POLICY IF EXISTS "Staff file approval requests" ON public.approval_requests;
CREATE POLICY "Staff file approval requests" ON public.approval_requests FOR INSERT TO authenticated
    WITH CHECK ((select public.get_auth_role()) IN ('admin', 'tutor') AND requested_by = (select auth.uid())
                AND status = 'pending' AND decided_by IS NULL AND decided_at IS NULL AND result IS NULL);
DROP POLICY IF EXISTS "Owner decides approval requests" ON public.approval_requests;
CREATE POLICY "Owner decides approval requests" ON public.approval_requests FOR UPDATE TO authenticated
    USING ((select public.is_full_admin())) WITH CHECK ((select public.is_full_admin()));
DROP POLICY IF EXISTS "Requester cancels approval requests" ON public.approval_requests;
CREATE POLICY "Requester cancels approval requests" ON public.approval_requests FOR UPDATE TO authenticated
    USING (requested_by = (select auth.uid()) AND status = 'pending')
    WITH CHECK (requested_by = (select auth.uid()) AND status IN ('pending', 'cancelled'));

-- Audit log + backup runs: owner reads; rows are written by the trigger / the server only.
DROP POLICY IF EXISTS "Owner reads audit log" ON public.audit_log;
CREATE POLICY "Owner reads audit log" ON public.audit_log FOR SELECT TO authenticated USING ((select public.is_full_admin()));
DROP POLICY IF EXISTS "Owner reads backup runs" ON public.backup_runs;
CREATE POLICY "Owner reads backup runs" ON public.backup_runs FOR SELECT TO authenticated USING ((select public.is_full_admin()));

REVOKE ALL ON public.rooms, public.holidays, public.tutor_pay_rules, public.payroll_runs, public.payroll_lines,
              public.owner_settings, public.approval_requests, public.audit_log, public.backup_runs FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.rooms, public.holidays, public.tutor_pay_rules, public.payroll_runs,
      public.payroll_lines, public.approval_requests TO authenticated;
GRANT SELECT, UPDATE ON public.owner_settings TO authenticated;
GRANT SELECT ON public.audit_log, public.backup_runs TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.audit_log, public.backup_runs FROM authenticated;

DO $$
DECLARE fn text;
BEGIN
    FOREACH fn IN ARRAY ARRAY[
        'public.payroll_class_days(date, date)',
        'public.payroll_mark_paid(uuid, date, text, text)',
        'public.approval_required(text, bigint)',
        'public.audit_search(text, uuid, date, date, text, bigint, integer)',
        'public.admin_growth(integer, date, date)',
        'public.admin_growth_list(text, text, date, date)'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', fn);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', fn);
    END LOOP;
    FOREACH fn IN ARRAY ARRAY[
        'public.holidays_sync_timings()', 'public.payroll_runs_guard()', 'public.payroll_lines_guard()',
        'public.owner_settings_touch()', 'public.audit_row_change()'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', fn);
    END LOOP;
END $$;

-- =========================================================================================================
-- 9. Let PostgREST see the new tables / functions without a restart
-- =========================================================================================================
NOTIFY pgrst, 'reload schema';
