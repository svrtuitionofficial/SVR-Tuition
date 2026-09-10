-- Enhance test_papers to support individual student assignments

-- 1. Add student_id column
ALTER TABLE public.test_papers 
ADD COLUMN student_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE;

-- 2. Make batch_id nullable
ALTER TABLE public.test_papers 
ALTER COLUMN batch_id DROP NOT NULL;

-- 3. Update RLS policies
DROP POLICY IF EXISTS "Users can view test papers" ON public.test_papers;
CREATE POLICY "Users can view test papers" ON public.test_papers
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role IN ('admin', 'tutor')) OR
        (batch_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.enrollments WHERE student_id = auth.uid() AND batch_id = test_papers.batch_id)) OR
        (student_id = auth.uid())
    );

-- Add index for student_id
CREATE INDEX IF NOT EXISTS idx_test_papers_student ON public.test_papers(student_id);
