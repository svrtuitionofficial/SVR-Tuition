-- Tuition finance (2026-09-29): expenses, other income and monthly expense budgets for the admin
-- Finance screens. Idempotent. Apply via Supabase SQL Editor (as postgres).
--
--  * Fee income is NOT copied here: it stays in public.payments (status 'paid', dated by paid_at).
--  * Amounts are integer PAISE, like payments.amount.
--  * Admin only: every table is readable and writable by public.get_auth_role() = 'admin' and nobody else.
--  * The app works before this runs: fee income still shows and the expense/other-income screens show an
--    "apply the finance migration" notice instead of failing.

-- 1. Expenses ------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.expenses (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    category       text NOT NULL CHECK (category IN (
                       'salary', 'rent', 'electricity', 'internet', 'stationery', 'printing', 'marketing',
                       'maintenance', 'software', 'travel', 'refreshments', 'equipment', 'tax', 'misc')),
    title          text NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 120),
    amount         integer NOT NULL CHECK (amount > 0),
    expense_date   date NOT NULL DEFAULT ((now() AT TIME ZONE 'Asia/Kolkata')::date),
    payment_method text NOT NULL DEFAULT 'cash' CHECK (payment_method IN ('cash', 'upi', 'bank', 'card', 'other')),
    paid_to        text CHECK (paid_to IS NULL OR length(paid_to) <= 120),
    -- Salary payouts: the tutor who was paid.
    tutor_id       uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    batch_id       uuid REFERENCES public.batches(id) ON DELETE SET NULL,
    reference_no   text CHECK (reference_no IS NULL OR length(reference_no) <= 80),
    notes          text CHECK (notes IS NULL OR length(notes) <= 1000),
    -- /api/files/payment-proof/<id> (private Drive copy) or a private payment-proofs storage object.
    receipt_url    text CHECK (receipt_url IS NULL OR length(receipt_url) <= 1000),
    is_recurring   boolean NOT NULL DEFAULT false,
    created_by     uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at     timestamptz NOT NULL DEFAULT now(),
    updated_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_expenses_date ON public.expenses (expense_date DESC);
CREATE INDEX IF NOT EXISTS idx_expenses_category_date ON public.expenses (category, expense_date DESC);
CREATE INDEX IF NOT EXISTS idx_expenses_tutor ON public.expenses (tutor_id) WHERE tutor_id IS NOT NULL;

-- 2. Other income (admission fees, material sales, ...) ------------------------------------------------
CREATE TABLE IF NOT EXISTS public.other_income (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    category       text NOT NULL CHECK (category IN ('admission_fee', 'material_sale', 'exam_fee', 'donation', 'other')),
    title          text NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 120),
    amount         integer NOT NULL CHECK (amount > 0),
    income_date    date NOT NULL DEFAULT ((now() AT TIME ZONE 'Asia/Kolkata')::date),
    payment_method text NOT NULL DEFAULT 'cash' CHECK (payment_method IN ('cash', 'upi', 'bank', 'card', 'other')),
    notes          text CHECK (notes IS NULL OR length(notes) <= 1000),
    created_by     uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_other_income_date ON public.other_income (income_date DESC);

-- 3. Monthly budget per expense category ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.expense_budgets (
    category      text PRIMARY KEY CHECK (category IN (
                      'salary', 'rent', 'electricity', 'internet', 'stationery', 'printing', 'marketing',
                      'maintenance', 'software', 'travel', 'refreshments', 'equipment', 'tax', 'misc')),
    monthly_limit integer NOT NULL CHECK (monthly_limit > 0),
    updated_at    timestamptz NOT NULL DEFAULT now()
);

-- 4. updated_at ----------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.finance_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_expenses_updated_at ON public.expenses;
CREATE TRIGGER trg_expenses_updated_at BEFORE UPDATE ON public.expenses
    FOR EACH ROW EXECUTE FUNCTION public.finance_touch_updated_at();

DROP TRIGGER IF EXISTS trg_expense_budgets_updated_at ON public.expense_budgets;
CREATE TRIGGER trg_expense_budgets_updated_at BEFORE UPDATE ON public.expense_budgets
    FOR EACH ROW EXECUTE FUNCTION public.finance_touch_updated_at();

-- 5. Access: admins only -------------------------------------------------------------------------------
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.other_income ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expense_budgets ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins manage expenses" ON public.expenses;
CREATE POLICY "Admins manage expenses" ON public.expenses
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Admins manage other income" ON public.other_income;
CREATE POLICY "Admins manage other income" ON public.other_income
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Admins manage expense budgets" ON public.expense_budgets;
CREATE POLICY "Admins manage expense budgets" ON public.expense_budgets
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

REVOKE ALL ON public.expenses, public.other_income, public.expense_budgets FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.expenses, public.other_income, public.expense_budgets TO authenticated;

-- 6. Let PostgREST see the new tables without a restart -------------------------------------------------
NOTIFY pgrst, 'reload schema';
