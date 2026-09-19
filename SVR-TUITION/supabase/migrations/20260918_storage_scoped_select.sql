-- 2026-09-18: Scope Storage reads to the people a file actually belongs to.
-- Idempotent. Apply via Supabase SQL Editor AFTER 20260910_storage_authenticated_select_policy.sql
-- and 20260911_tutor_fee_entry.sql.
--
-- Replaces:
--   * "Authenticated users can select storage objects" (20260910) which let ANY signed-in user list/sign
--     every object in the homework + test-papers buckets (other students' submissions and marksheets).
--   * "Read payment proofs" (20260911) which let ANY tutor read every family's payment screenshot.
--
-- Path conventions used by the apps (mobile src/lib/upload.ts, web /api/drive/upload fallback):
--   homework_submission, chat_attachment, payment_proof : <student_or_sender_id>/<ts>-<file>
--   doubt attachments                                   : doubts/<student_id>/<ts>-<file>
--   tutor uploads (homework, material, marksheet, test_paper) : <batch or folder name>/...  (owner = tutor)
--
-- Who can read (SELECT = list + download + createSignedUrl):
--   admin   : everything
--   anyone  : avatars (public bucket), and objects they uploaded (owner)
--   student : objects under their own <student_id>/ folder
--   parent  : objects under a linked child's folder (parent_student)
--   tutor   : objects under the folder of a student actively enrolled in one of their batches
--
-- Web API routes that serve files use the service-role client after their own authorization checks, so they
-- are unaffected. Files already stored as public-bucket URLs keep working (public URLs bypass RLS);
-- see the note at the bottom about the public buckets.

-- 1. Relationship check, SECURITY DEFINER so it is evaluated once per call without RLS recursion
--    on enrollments / batch_tutors / parent_student.
CREATE OR REPLACE FUNCTION public.can_access_student_files(p_student text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p_student IS NOT NULL AND (select auth.uid()) IS NOT NULL AND (
    p_student = (select auth.uid())::text
    OR EXISTS (
      SELECT 1 FROM public.parent_student ps
      WHERE ps.parent_id = (select auth.uid()) AND ps.student_id::text = p_student
    )
    OR EXISTS (
      SELECT 1 FROM public.enrollments e
      JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
      WHERE bt.tutor_id = (select auth.uid()) AND e.is_active = true AND e.student_id::text = p_student
    )
  );
$$;

ALTER FUNCTION public.can_access_student_files(text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.can_access_student_files(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_access_student_files(text) TO authenticated;

-- 2. Owning student of an object path (handles the doubts/<student_id>/ prefix).
CREATE OR REPLACE FUNCTION public.storage_path_student(p_name text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN (storage.foldername(p_name))[1] = 'doubts' THEN (storage.foldername(p_name))[2]
    ELSE (storage.foldername(p_name))[1]
  END;
$$;

GRANT EXECUTE ON FUNCTION public.storage_path_student(text) TO authenticated;

-- 3. Replace the broad read policies.
DROP POLICY IF EXISTS "Authenticated users can select storage objects" ON storage.objects;
DROP POLICY IF EXISTS "Read payment proofs" ON storage.objects;
DROP POLICY IF EXISTS "Scoped read storage objects" ON storage.objects;

CREATE POLICY "Scoped read storage objects"
ON storage.objects FOR SELECT
TO authenticated
USING (
  bucket_id = 'avatars'
  OR owner = (select auth.uid())
  OR public.get_auth_role() = 'admin'
  OR (
    bucket_id IN ('homework', 'test-submissions', 'chat-attachments', 'payment-proofs')
    AND public.can_access_student_files(public.storage_path_student(name))
  )
);

-- 4. payment-proofs must stay private (re-assert in case it was flipped in the dashboard).
UPDATE storage.buckets SET public = false WHERE id = 'payment-proofs';

-- NOTE (not changed here, needs a coordinated web + mobile release):
-- 'homework', 'test-submissions', 'test-papers' and 'chat-attachments' were created public in
-- 20260327_init_storage.sql. Objects there are reachable by anyone holding the exact URL (paths contain a
-- millisecond timestamp, and listing is now blocked by the policy above). Making them private requires every
-- stored public URL to be re-signed at view time first, otherwise existing homework/chat links break.
