-- Attendance writes: admins only through PostgREST (was: any tutor, any batch). Idempotent.
-- Reads are unchanged ("Users can view relevant attendance" in schema.sql). Every app (web, RN, Flutter) writes
-- attendance only through /api/tutor/attendance/save-sheet (service role, batch-checked, class-QR-checked), so this
-- breaks no app flow; it closes direct PostgREST writes by a tutor, which would skip the batch and class-QR checks.

DROP POLICY IF EXISTS "Tutors and admins can manage attendance" ON public.attendance;
DROP POLICY IF EXISTS "Tutors manage own batch attendance" ON public.attendance;

DROP POLICY IF EXISTS "Admins manage attendance" ON public.attendance;
CREATE POLICY "Admins manage attendance" ON public.attendance
    FOR ALL
    USING (public.get_auth_role() = 'admin')
    WITH CHECK (public.get_auth_role() = 'admin');

NOTIFY pgrst, 'reload schema';
