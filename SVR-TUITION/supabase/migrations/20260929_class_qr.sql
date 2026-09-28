-- Class QR codes for attendance. The admin creates one code per batch (or one for the whole centre), prints it and
-- hands it to the tutor; the tutor app scans it daily before marking attendance. Students carry nothing.
-- Payload printed on the code: svr:class:v1:<id>:<batch_id|all>:<secret>
-- The QR is always OPTIONAL: a tutor may scan it or mark attendance without it. /api/tutor/attendance/save-sheet
-- still rejects a code that is sent but invalid, and logs every tutor save in attendance_checkins: source 'save'
-- (with qr_id) when a valid code was sent, 'manual' (qr_id NULL) otherwise, so the admin sees QR-verified vs manual.
-- Idempotent. Apply via Supabase SQL Editor.

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

CREATE TABLE IF NOT EXISTS public.class_qr_codes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- NULL = one code for the whole centre (valid for every batch the scanning tutor teaches).
    batch_id UUID REFERENCES public.batches(id) ON DELETE CASCADE,
    label TEXT CHECK (label IS NULL OR length(label) <= 120),
    -- ':'-free so the payload stays parseable; regenerating it invalidates every old printout.
    secret TEXT NOT NULL DEFAULT encode(extensions.gen_random_bytes(16), 'hex') CHECK (secret ~ '^[A-Za-z0-9_-]{16,128}$'),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    rotated_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_class_qr_codes_batch ON public.class_qr_codes(batch_id);

CREATE TABLE IF NOT EXISTS public.attendance_checkins (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    qr_id UUID REFERENCES public.class_qr_codes(id) ON DELETE SET NULL,
    -- NULL for a whole-centre scan; the sheet's batch for a save.
    batch_id UUID REFERENCES public.batches(id) ON DELETE SET NULL,
    tutor_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    checkin_date DATE NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Kolkata')::date,
    source TEXT NOT NULL CHECK (source IN ('scan', 'save', 'manual')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- Databases that ran an earlier version of this file: widen the source check.
ALTER TABLE public.attendance_checkins DROP CONSTRAINT IF EXISTS attendance_checkins_source_check;
ALTER TABLE public.attendance_checkins ADD CONSTRAINT attendance_checkins_source_check CHECK (source IN ('scan', 'save', 'manual'));

CREATE INDEX IF NOT EXISTS idx_attendance_checkins_created ON public.attendance_checkins(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_attendance_checkins_tutor_date ON public.attendance_checkins(tutor_id, checkin_date);

ALTER TABLE public.class_qr_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_checkins ENABLE ROW LEVEL SECURITY;

-- Secrets: admins only. Tutors never read this table; they verify a scanned code through class_qr_verify().
DROP POLICY IF EXISTS "Admins manage class QR codes" ON public.class_qr_codes;
CREATE POLICY "Admins manage class QR codes" ON public.class_qr_codes
    FOR ALL TO authenticated
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

-- Check-ins: admin reads all, a tutor reads their own. No client writes (class_qr_verify() / service role only).
DROP POLICY IF EXISTS "View attendance check-ins" ON public.attendance_checkins;
CREATE POLICY "View attendance check-ins" ON public.attendance_checkins
    FOR SELECT TO authenticated
    USING (tutor_id = (select auth.uid()) OR public.get_auth_role() = 'admin');

-- Explicit privileges (Supabase's default ACL grants anon/authenticated everything on new tables).
REVOKE ALL ON public.class_qr_codes FROM anon;
REVOKE ALL ON public.attendance_checkins FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.class_qr_codes TO authenticated;
GRANT SELECT ON public.attendance_checkins TO authenticated;

-- Tutor (or admin) scanned a printed code: check it, list the batches it opens, log the check-in.
-- Returns {qr_id, label, batch_id (null = whole centre), batches: [{id, name}]}.
CREATE OR REPLACE FUNCTION public.class_qr_verify(p_qr_id UUID, p_secret TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT := public.get_auth_role()::text;
    v_code public.class_qr_codes%ROWTYPE;
    v_batches JSONB;
BEGIN
    IF v_uid IS NULL OR v_role IS NULL OR v_role NOT IN ('tutor', 'admin') THEN
        RAISE EXCEPTION 'Only tutors can scan class QR codes' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_code FROM public.class_qr_codes WHERE id = p_qr_id;
    IF NOT FOUND OR NOT v_code.is_active OR p_secret IS NULL OR v_code.secret <> p_secret THEN
        RAISE EXCEPTION 'This QR code is not valid anymore';
    END IF;

    IF v_code.batch_id IS NOT NULL THEN
        IF v_role <> 'admin' AND NOT EXISTS (
            SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = v_code.batch_id AND bt.tutor_id = v_uid
        ) THEN
            RAISE EXCEPTION 'This QR is for a batch you do not teach' USING ERRCODE = '42501';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.batches b WHERE b.id = v_code.batch_id AND b.is_active) THEN
            RAISE EXCEPTION 'This QR is for a batch that is no longer active';
        END IF;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) ORDER BY b.name), '[]'::jsonb)
    INTO v_batches
    FROM public.batches b
    WHERE b.is_active
      AND (v_code.batch_id IS NULL OR b.id = v_code.batch_id)
      AND (v_role = 'admin' OR EXISTS (
          SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = b.id AND bt.tutor_id = v_uid
      ));

    INSERT INTO public.attendance_checkins (qr_id, batch_id, tutor_id, checkin_date, source)
    VALUES (v_code.id, v_code.batch_id, v_uid, (now() AT TIME ZONE 'Asia/Kolkata')::date, 'scan');

    RETURN jsonb_build_object('qr_id', v_code.id, 'label', v_code.label, 'batch_id', v_code.batch_id, 'batches', v_batches);
END;
$$;

REVOKE ALL ON FUNCTION public.class_qr_verify(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.class_qr_verify(UUID, TEXT) TO authenticated;

NOTIFY pgrst, 'reload schema';
