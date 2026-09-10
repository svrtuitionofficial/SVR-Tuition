-- Update test_papers RLS policy to allow students to see individually assigned tests
DROP POLICY IF EXISTS "Users can view test papers" ON public.test_papers;
CREATE POLICY "Users can view test papers" ON public.test_papers
    FOR SELECT TO authenticated
    USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role IN ('admin', 'tutor')) OR
        batch_id IN (SELECT batch_id FROM enrollments WHERE student_id = auth.uid() AND is_active = true) OR
        student_id = auth.uid() -- ADDED: Allow access if specifically assigned to this student
    );

-- Also ensure students can see their own notifications (already exists but double check)
DROP POLICY IF EXISTS "Users view own notifications" ON public.notifications;
CREATE POLICY "Users view own notifications" ON public.notifications
    FOR SELECT TO authenticated
    USING (user_id = auth.uid());
