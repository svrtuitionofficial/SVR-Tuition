-- Support tutor/admin corrected files (PDF, text, or any non-executable file)
-- and feedback notes on homework_submissions & test_submissions, with automatic
-- student notifications and Web Push dispatch.

ALTER TABLE public.homework_submissions
  ADD COLUMN IF NOT EXISTS corrected_file_url text NULL,
  ADD COLUMN IF NOT EXISTS corrected_file_name text NULL;

ALTER TABLE public.test_submissions
  ADD COLUMN IF NOT EXISTS corrected_file_url text NULL,
  ADD COLUMN IF NOT EXISTS corrected_file_name text NULL;

-- Ensure tutors can update test_submissions cleanly via WITH CHECK matching USING,
-- and tutors/admins can view and update corrected files on any assigned paper.
DROP POLICY IF EXISTS "Tutors can grade test submissions" ON public.test_submissions;
CREATE POLICY "Tutors can grade test submissions" ON public.test_submissions
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1
      FROM public.test_papers tp
      LEFT JOIN public.batch_tutors bt ON bt.batch_id = tp.batch_id
      WHERE tp.id = test_submissions.test_paper_id
        AND (bt.tutor_id = (SELECT auth.uid()) OR tp.uploaded_by = (SELECT auth.uid()))
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM public.test_papers tp
      LEFT JOIN public.batch_tutors bt ON bt.batch_id = tp.batch_id
      WHERE tp.id = test_submissions.test_paper_id
        AND (bt.tutor_id = (SELECT auth.uid()) OR tp.uploaded_by = (SELECT auth.uid()))
    )
  );

CREATE OR REPLACE FUNCTION private.queue_submission_feedback_notifications() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  item_title text;
  grader_name text;
  kind text;
  target_link text;
  heading text;
  body text;
  nid uuid;
  has_grade boolean;
  has_feedback boolean;
  has_file boolean;
BEGIN
  IF (NEW.grade IS NOT DISTINCT FROM OLD.grade)
     AND (NEW.feedback IS NOT DISTINCT FROM OLD.feedback)
     AND (NEW.corrected_file_url IS NOT DISTINCT FROM OLD.corrected_file_url) THEN
    RETURN NEW;
  END IF;

  has_grade := coalesce(nullif(btrim(NEW.grade), ''), '') <> '';
  has_feedback := coalesce(nullif(btrim(NEW.feedback), ''), '') <> '';
  has_file := coalesce(nullif(btrim(NEW.corrected_file_url), ''), '') <> '';

  IF NOT (has_grade OR has_feedback OR has_file) THEN
    RETURN NEW;
  END IF;

  IF TG_TABLE_NAME = 'homework_submissions' THEN
    SELECT coalesce(title, 'Homework') INTO item_title FROM public.homework WHERE id = NEW.homework_id;
    kind := 'homework';
    target_link := '/student/homework/' || NEW.homework_id || '/view';
    heading := 'Homework checked: ' || coalesce(item_title, 'Homework');
  ELSE
    SELECT coalesce(title, 'Test Paper') INTO item_title FROM public.test_papers WHERE id = NEW.test_paper_id;
    kind := 'test';
    target_link := '/student/test-papers';
    heading := 'Test evaluated: ' || coalesce(item_title, 'Test Paper');
  END IF;

  IF NEW.graded_by IS NOT NULL THEN
    SELECT coalesce(nullif(btrim(full_name), ''), 'SVR Tuition') INTO grader_name
    FROM public.profiles WHERE id = NEW.graded_by;
  END IF;
  grader_name := coalesce(grader_name, 'SVR Tuition');

  body := CASE
    WHEN has_grade AND has_file THEN 'Grade: ' || btrim(NEW.grade) || ' · Corrected file attached.'
    WHEN has_grade AND has_feedback THEN 'Grade: ' || btrim(NEW.grade) || ' · Remark: ' || left(btrim(NEW.feedback), 120)
    WHEN has_grade THEN 'Grade: ' || btrim(NEW.grade)
    WHEN has_file AND has_feedback THEN 'Corrected file & notes: ' || left(btrim(NEW.feedback), 120)
    WHEN has_file THEN 'Your tutor shared a corrected file. Tap to view or download.'
    ELSE 'Tutor feedback: ' || left(btrim(NEW.feedback), 140)
  END;

  INSERT INTO public.notifications(
    user_id, sender_id, sender_name, title, message, type, link, related_id, read, is_read
  ) VALUES (
    NEW.student_id,
    NEW.graded_by,
    grader_name,
    heading,
    body,
    kind,
    target_link,
    NEW.id,
    false,
    false
  )
  RETURNING id INTO nid;

  INSERT INTO public.assignment_push_queue(id, user_id, title, message, link, kind)
  VALUES (nid, NEW.student_id, heading, body, target_link, kind);

  RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION private.queue_submission_feedback_notifications() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS homework_submission_feedback_notifications ON public.homework_submissions;
CREATE TRIGGER homework_submission_feedback_notifications
  AFTER UPDATE ON public.homework_submissions
  FOR EACH ROW EXECUTE FUNCTION private.queue_submission_feedback_notifications();

DROP TRIGGER IF EXISTS test_submission_feedback_notifications ON public.test_submissions;
CREATE TRIGGER test_submission_feedback_notifications
  AFTER UPDATE ON public.test_submissions
  FOR EACH ROW EXECUTE FUNCTION private.queue_submission_feedback_notifications();
