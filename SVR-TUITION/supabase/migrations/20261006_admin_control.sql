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
