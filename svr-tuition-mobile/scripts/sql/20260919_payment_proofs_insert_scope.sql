-- 2026-09-19: Payment-proof uploads go straight to the private 'payment-proofs' bucket from the mobile app
-- (no more public "anyone with the link" Google Drive copies). Idempotent.
-- Apply via Supabase SQL Editor AFTER 20260911_tutor_fee_entry.sql and 20260918_storage_scoped_select.sql
-- (uses public.can_access_student_files from 20260918).
--
-- Path convention: payment-proofs/<student_id>/<ts>-<file>
--
-- Replaces "Staff upload payment proofs" (20260911), which let ANY tutor write into ANY family's folder and
-- blocked students/parents entirely. Who may upload now:
--   admin   : any folder
--   student : own folder
--   parent  : a linked child's folder (parent_student)
--   tutor   : folder of a student actively enrolled in one of their batches
-- Reads stay governed by "Scoped read storage objects" (20260918).

DROP POLICY IF EXISTS "Staff upload payment proofs" ON storage.objects;
DROP POLICY IF EXISTS "Authenticated Upload Payment Proofs" ON storage.objects;
DROP POLICY IF EXISTS "Scoped upload payment proofs" ON storage.objects;

CREATE POLICY "Scoped upload payment proofs" ON storage.objects
    FOR INSERT TO authenticated WITH CHECK (
        bucket_id = 'payment-proofs' AND (
            public.get_auth_role() = 'admin'
            OR public.can_access_student_files((storage.foldername(name))[1])
        )
    );

UPDATE storage.buckets SET public = false WHERE id = 'payment-proofs';
