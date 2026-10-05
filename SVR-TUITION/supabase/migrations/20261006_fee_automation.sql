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
