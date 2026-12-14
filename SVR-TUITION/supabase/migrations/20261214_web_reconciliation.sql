-- Reserve a bank credit before verifying a fee through the existing payments endpoint.
-- A failed verification leaves the same linked payment available for safe retry.
CREATE OR REPLACE FUNCTION public.web_reserve_statement_payment(p_line_id uuid, p_payment_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp
AS $$
DECLARE
    line public.statement_lines%ROWTYPE;
    payment public.payments%ROWTYPE;
BEGIN
    IF COALESCE(public.get_auth_role()::text, '') <> 'admin' THEN
        RAISE EXCEPTION 'Admin access required' USING ERRCODE = '42501';
    END IF;
    -- The payment row serializes attempts to allocate one payment to different bank credits.
    SELECT * INTO payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Payment not found'; END IF;
    SELECT * INTO line FROM public.statement_lines WHERE id = p_line_id FOR UPDATE;
    IF NOT FOUND OR line.status <> 'open' THEN RAISE EXCEPTION 'This credit is no longer open'; END IF;
    IF p_payment_id = ANY(line.payment_ids) THEN RETURN; END IF;
    IF payment.status <> 'pending' OR payment.amount <= 0 OR payment.amount > line.amount - line.allocated THEN
        RAISE EXCEPTION 'The pending payment does not fit this credit';
    END IF;
    IF EXISTS (SELECT 1 FROM public.statement_lines s WHERE p_payment_id = ANY(s.payment_ids)) THEN
        RAISE EXCEPTION 'This payment is already allocated to a bank credit';
    END IF;
    UPDATE public.statement_lines
       SET payment_ids = array_append(line.payment_ids, p_payment_id), allocated = line.allocated + payment.amount,
           resolved_by = auth.uid(), resolved_at = now()
     WHERE id = line.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.web_finish_statement_credit(p_line_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp
AS $$
DECLARE
    line public.statement_lines%ROWTYPE;
    verified bigint;
BEGIN
    IF COALESCE(public.get_auth_role()::text, '') <> 'admin' THEN
        RAISE EXCEPTION 'Admin access required' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO line FROM public.statement_lines WHERE id = p_line_id FOR UPDATE;
    IF NOT FOUND OR line.status <> 'open' THEN RETURN; END IF;
    SELECT COALESCE(sum(amount), 0) INTO verified FROM public.payments
      WHERE id = ANY(line.payment_ids) AND status = 'paid';
    IF verified = line.amount AND line.allocated = line.amount THEN
        UPDATE public.statement_lines SET status = 'matched', resolved_at = now() WHERE id = line.id;
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.web_reserve_statement_payment(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.web_finish_statement_credit(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.web_reserve_statement_payment(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.web_finish_statement_credit(uuid) TO authenticated;
