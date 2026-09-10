-- Support assigning homework to an individual student inside a batch.
ALTER TABLE public.homework
ADD COLUMN IF NOT EXISTS student_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS idx_homework_student ON public.homework(student_id);

DROP POLICY IF EXISTS "Users can view homework" ON public.homework;
CREATE POLICY "Users can view homework" ON public.homework
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role IN ('admin', 'tutor')) OR
        (
            student_id IS NULL AND
            EXISTS (
                SELECT 1
                FROM public.enrollments
                WHERE student_id = auth.uid()
                  AND batch_id = homework.batch_id
                  AND is_active = true
            )
        ) OR
        student_id = auth.uid()
    );
