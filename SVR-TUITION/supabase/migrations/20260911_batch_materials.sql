-- Class notes / materials uploaded by tutors per batch. Idempotent.

CREATE TABLE IF NOT EXISTS public.batch_materials (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_id UUID NOT NULL REFERENCES public.batches(id) ON DELETE CASCADE,
    uploaded_by UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    description TEXT,
    file_url TEXT NOT NULL,
    file_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_batch_materials_batch ON public.batch_materials(batch_id, created_at DESC);

ALTER TABLE public.batch_materials ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins manage batch materials" ON public.batch_materials;
CREATE POLICY "Admins manage batch materials" ON public.batch_materials
    FOR ALL USING (public.get_auth_role() = 'admin');

DROP POLICY IF EXISTS "Tutors manage own batch materials" ON public.batch_materials;
CREATE POLICY "Tutors manage own batch materials" ON public.batch_materials
    FOR ALL USING (
        public.get_auth_role() = 'tutor' AND EXISTS (
            SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = batch_materials.batch_id AND bt.tutor_id = (select auth.uid())
        )
    ) WITH CHECK (
        public.get_auth_role() = 'tutor' AND uploaded_by = (select auth.uid()) AND EXISTS (
            SELECT 1 FROM public.batch_tutors bt WHERE bt.batch_id = batch_materials.batch_id AND bt.tutor_id = (select auth.uid())
        )
    );

DROP POLICY IF EXISTS "Students view batch materials" ON public.batch_materials;
CREATE POLICY "Students view batch materials" ON public.batch_materials
    FOR SELECT USING (
        EXISTS (
            SELECT 1 FROM public.enrollments e
            WHERE e.batch_id = batch_materials.batch_id AND e.student_id = (select auth.uid()) AND e.is_active = true
        )
        OR EXISTS (
            SELECT 1 FROM public.parent_student ps
            JOIN public.enrollments e ON e.student_id = ps.student_id AND e.is_active = true
            WHERE ps.parent_id = (select auth.uid()) AND e.batch_id = batch_materials.batch_id
        )
    );

GRANT SELECT, INSERT, UPDATE, DELETE ON public.batch_materials TO authenticated;
