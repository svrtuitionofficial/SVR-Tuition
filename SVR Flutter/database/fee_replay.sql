-- Review against deployed function before staging. Requires the v4 schema.
begin;
create table if not exists public.fee_submission_receipts (
  fingerprint bytea primary key,
  payment_ids uuid[] not null,
  created_at timestamptz not null default now()
);
alter table public.fee_submission_receipts enable row level security;
alter table public.fee_submission_receipts owner to postgres;
revoke all on public.fee_submission_receipts from public, anon, authenticated;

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
SET search_path = pg_catalog, pg_temp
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
    v_key bytea;
    v_previous uuid[];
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
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_items) AS item
        GROUP BY (item->>'year')::int, (item->>'month')::int
        HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Each fee period may appear only once per submission' USING errcode = '22023';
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
    -- Serialize the complete bundle, including periods with no existing row.
    perform pg_advisory_xact_lock(hashtextextended(p_student_id::text, 42));
    v_key := sha256(convert_to(jsonb_build_array(p_student_id,
      coalesce(v_txn, v_proof),
      (select jsonb_agg(jsonb_build_array((x->>'year')::int, (x->>'month')::int, (x->>'amount')::int)
        order by (x->>'year')::int, (x->>'month')::int)
       from jsonb_array_elements(p_items) x))::text, 'UTF8'));
    select payment_ids into v_previous from public.fee_submission_receipts where fingerprint = v_key;
    if found then
      if (select count(*) from public.payments
          where id = any(v_previous) and student_id = p_student_id
          and status::text in ('pending','paid','confirmed')
          and (case when v_txn is null then proof_url = v_proof else transaction_id = v_txn end))
          = cardinality(v_previous) then
        return v_previous;
      end if;
      raise exception 'Submission changed. Refresh the ledger before submitting new evidence.';
    end if;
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
        LIMIT 1 FOR UPDATE;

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

    insert into public.fee_submission_receipts(fingerprint, payment_ids) values(v_key, v_ids);
    RETURN v_ids;
END;
$$;

ALTER FUNCTION public.submit_fee_payment(uuid, jsonb, text, text, text, timestamptz, text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.submit_fee_payment(uuid, jsonb, text, text, text, timestamptz, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_fee_payment(uuid, jsonb, text, text, text, timestamptz, text) TO authenticated;
commit;
