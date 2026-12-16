-- Retain immutable event identifiers after a payment is deleted. payment_audit
-- separately records the actor and deleted payment snapshot.
ALTER TABLE public.payment_events DROP CONSTRAINT payment_events_payment_id_fkey;

ALTER TABLE public.tuition_timings
  ADD COLUMN morning_subject text CHECK (length(morning_subject) <= 200),
  ADD COLUMN evening_subject text CHECK (length(evening_subject) <= 200);

-- Staff review uses the existing batch-scoped quiz and submission SELECT policies.
CREATE OR REPLACE FUNCTION public.staff_quiz_review(p_quiz_id uuid, p_student_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE q public.quizzes; s public.quiz_submissions;
BEGIN
  IF auth.uid() IS NULL OR public.get_auth_role() NOT IN ('admin', 'tutor') THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO q FROM public.quizzes WHERE id = p_quiz_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quiz not found or access denied'; END IF;
  SELECT * INTO s FROM public.quiz_submissions
    WHERE quiz_id = p_quiz_id AND student_id = p_student_id AND submitted_at IS NOT NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Submitted attempt not found'; END IF;
  RETURN jsonb_build_object('questions', q.questions, 'answers', s.answers,
    'score', s.score, 'max_score', s.max_score, 'submitted_at', s.submitted_at);
END $$;
REVOKE ALL ON FUNCTION public.staff_quiz_review(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_quiz_review(uuid,uuid) TO authenticated;

CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE public.assignment_push_queue (
  id uuid PRIMARY KEY REFERENCES public.notifications(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  title text NOT NULL, message text NOT NULL, link text NOT NULL, kind text NOT NULL,
  attempts integer NOT NULL DEFAULT 0, available_at timestamptz NOT NULL DEFAULT now(),
  delivered_at timestamptz, last_error text, created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.assignment_push_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.assignment_push_queue FROM anon, authenticated;
GRANT ALL ON public.assignment_push_queue TO service_role;
CREATE INDEX assignment_push_pending ON public.assignment_push_queue(available_at) WHERE delivered_at IS NULL;

-- Runs inside the assignment transaction: in-app notifications cannot be lost
-- if the publishing client closes before requesting push delivery.
CREATE FUNCTION private.queue_assignment_notifications() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE recipient uuid; student_ids uuid[]; kind text; target_link text; heading text; nid uuid;
BEGIN
  IF TG_TABLE_NAME = 'quizzes' THEN
    IF NOT NEW.is_published THEN RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' AND OLD.is_published AND NEW.student_ids IS NOT DISTINCT FROM OLD.student_ids THEN RETURN NEW; END IF;
    SELECT array_agg(e.student_id) INTO student_ids FROM enrollments e
      WHERE e.batch_id=NEW.batch_id AND e.is_active AND (NEW.student_ids IS NULL OR e.student_id=ANY(NEW.student_ids));
    kind := 'test'; target_link := '/student/quizzes/' || NEW.id; heading := 'New quiz: ' || NEW.title;
  ELSE
    IF TG_OP = 'UPDATE' AND NEW.student_id IS NOT DISTINCT FROM OLD.student_id AND NEW.batch_id IS NOT DISTINCT FROM OLD.batch_id THEN RETURN NEW; END IF;
    SELECT array_agg(e.student_id) INTO student_ids FROM enrollments e
      WHERE e.batch_id=NEW.batch_id AND e.is_active AND (NEW.student_id IS NULL OR e.student_id=NEW.student_id);
    kind := 'homework'; target_link := '/student/homework/' || NEW.id || '/view'; heading := 'New homework: ' || NEW.title;
  END IF;
  FOR recipient IN SELECT DISTINCT unnest(student_ids) LOOP
    INSERT INTO notifications(user_id,sender_id,sender_name,title,message,type,link,related_id,read)
      VALUES(recipient,NEW.created_by,'SVR Tuition',heading,'A new assignment is ready. Open to view details.',kind,target_link,NEW.id,false) RETURNING id INTO nid;
    INSERT INTO assignment_push_queue(id,user_id,title,message,link,kind)
      VALUES(nid,recipient,heading,'A new assignment is ready. Open to view details.',target_link,kind);
  END LOOP;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.queue_assignment_notifications() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER quiz_assignment_notifications AFTER INSERT OR UPDATE OF is_published,student_ids ON public.quizzes
  FOR EACH ROW EXECUTE FUNCTION private.queue_assignment_notifications();
CREATE TRIGGER homework_assignment_notifications AFTER INSERT OR UPDATE OF student_id,batch_id ON public.homework
  FOR EACH ROW EXECUTE FUNCTION private.queue_assignment_notifications();

CREATE FUNCTION public.claim_assignment_push() RETURNS SETOF public.assignment_push_queue
LANGUAGE sql SECURITY INVOKER SET search_path = public AS $$
  UPDATE assignment_push_queue SET available_at=now()+interval '2 minutes', attempts=attempts+1
  WHERE id IN (SELECT id FROM assignment_push_queue WHERE delivered_at IS NULL AND available_at<=now()
    AND attempts<10 ORDER BY available_at LIMIT 40 FOR UPDATE SKIP LOCKED) RETURNING *;
$$;
REVOKE ALL ON FUNCTION public.claim_assignment_push() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_assignment_push() TO service_role;

CREATE TABLE public.user_activity (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  last_seen_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.user_activity ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON public.user_activity TO authenticated;
REVOKE ALL ON public.user_activity FROM anon;
CREATE POLICY activity_owner ON public.user_activity FOR ALL TO authenticated
  USING (user_id=(select auth.uid())) WITH CHECK (user_id=(select auth.uid()));
CREATE POLICY activity_staff ON public.user_activity FOR SELECT TO authenticated USING (
  EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=user_id AND p.show_online_status IS DISTINCT FROM false)
  AND ((select public.get_auth_role())='admin' OR
    ((select public.get_auth_role())='tutor' AND EXISTS(SELECT 1 FROM public.enrollments e
      JOIN public.batch_tutors bt ON bt.batch_id=e.batch_id
      WHERE e.student_id=user_id AND e.is_active AND bt.tutor_id=(select auth.uid()))))
);
CREATE FUNCTION private.stamp_user_activity() RETURNS trigger LANGUAGE plpgsql SET search_path=public AS $$
BEGIN NEW.last_seen_at := now(); RETURN NEW; END $$;
CREATE TRIGGER stamp_user_activity BEFORE INSERT OR UPDATE ON public.user_activity
 FOR EACH ROW EXECUTE FUNCTION private.stamp_user_activity();
CREATE FUNCTION public.touch_activity() RETURNS void LANGUAGE sql SECURITY INVOKER SET search_path=public AS $$
 INSERT INTO user_activity(user_id) VALUES(auth.uid()) ON CONFLICT(user_id) DO UPDATE SET last_seen_at=now();
$$;
REVOKE ALL ON FUNCTION public.touch_activity() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.touch_activity() TO authenticated;

CREATE FUNCTION public.edit_chat_message(p_id uuid, p_text text) RETURNS public.messages
LANGUAGE plpgsql SECURITY INVOKER SET search_path=public AS $$
DECLARE result public.messages;
BEGIN
 IF auth.uid() IS NULL OR length(trim(p_text)) NOT BETWEEN 1 AND 4000 THEN RAISE EXCEPTION 'Enter a message of 1–4000 characters'; END IF;
 UPDATE messages SET text=trim(p_text), edited_at=now()
 WHERE id=p_id AND sender_id=auth.uid() AND deleted_at IS NULL RETURNING * INTO result;
 IF NOT FOUND THEN RAISE EXCEPTION 'Only your own undeleted messages can be edited' USING ERRCODE='42501'; END IF;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.edit_chat_message(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.edit_chat_message(uuid,text) TO authenticated;
