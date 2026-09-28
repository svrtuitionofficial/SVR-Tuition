-- Student achievements shared with parents (badges, study streaks, weekly goals). One row per (student, key):
-- the API inserts first and notifies only when the insert is new, so a parent hears about each once.
-- Written by /api/student/achievements (service role) only. Idempotent. Apply via Supabase SQL Editor.

CREATE TABLE IF NOT EXISTS public.student_achievements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    key TEXT NOT NULL CHECK (key ~ '^[a-z0-9:_-]{1,64}$'),
    title TEXT NOT NULL CHECK (length(title) BETWEEN 3 AND 80),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (student_id, key)
);

ALTER TABLE public.student_achievements ENABLE ROW LEVEL SECURITY;

-- The student, their linked parents, their tutors and admins may read them; nobody writes from the client.
DROP POLICY IF EXISTS "View student achievements" ON public.student_achievements;
CREATE POLICY "View student achievements" ON public.student_achievements
    FOR SELECT TO authenticated
    USING (
        student_id = (select auth.uid())
        OR (select public.get_auth_role()) = 'admin'
        OR EXISTS (SELECT 1 FROM public.parent_student ps WHERE ps.student_id = student_achievements.student_id AND ps.parent_id = (select auth.uid()))
        OR EXISTS (
            SELECT 1 FROM public.enrollments e JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
            WHERE e.student_id = student_achievements.student_id AND e.is_active AND bt.tutor_id = (select auth.uid())
        )
    );

REVOKE ALL ON public.student_achievements FROM anon, authenticated;
GRANT SELECT ON public.student_achievements TO authenticated;

NOTIFY pgrst, 'reload schema';
