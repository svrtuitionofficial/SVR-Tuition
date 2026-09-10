-- 2026-09-10: Allow authenticated users to view allowed storage objects
-- 1. Avatars (public read)
-- 2. Owner's own files
-- 3. Academic files (test-papers, homework)
-- 4. Admins and tutors (all objects)

DROP POLICY IF EXISTS "Authenticated users can select storage objects" ON storage.objects;
CREATE POLICY "Authenticated users can select storage objects"
ON storage.objects FOR SELECT
TO authenticated
USING (
  bucket_id = 'avatars'
  OR auth.uid() = owner
  OR bucket_id IN ('test-papers', 'homework')
  OR public.get_auth_role() IN ('admin', 'tutor')
);
