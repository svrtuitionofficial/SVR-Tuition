-- Allow tutors to access submissions for both:
-- 1) batch-assigned test papers via batch_tutors, and
-- 2) individually assigned test papers uploaded by that tutor.

DROP POLICY IF EXISTS "Tutors can view batch test submissions" ON public.test_submissions;
CREATE POLICY "Tutors can view test submissions" ON public.test_submissions
  FOR SELECT USING (
    EXISTS (
      SELECT 1
      FROM public.test_papers tp
      LEFT JOIN public.batch_tutors bt ON bt.batch_id = tp.batch_id
      WHERE tp.id = public.test_submissions.test_paper_id
        AND (
          bt.tutor_id = auth.uid()
          OR tp.uploaded_by = auth.uid()
        )
    )
  );

DROP POLICY IF EXISTS "Tutors can grade test submissions" ON public.test_submissions;
CREATE POLICY "Tutors can grade test submissions" ON public.test_submissions
  FOR UPDATE USING (
    EXISTS (
      SELECT 1
      FROM public.test_papers tp
      LEFT JOIN public.batch_tutors bt ON bt.batch_id = tp.batch_id
      WHERE tp.id = public.test_submissions.test_paper_id
        AND (
          bt.tutor_id = auth.uid()
          OR tp.uploaded_by = auth.uid()
        )
    )
  );
