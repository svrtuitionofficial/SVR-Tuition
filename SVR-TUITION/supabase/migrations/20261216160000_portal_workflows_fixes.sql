-- Follow-up hardening for portal workflows (idempotent).
-- Safe to run after 20261216140739_portal_workflows.sql.

ALTER TABLE public.payment_events DROP CONSTRAINT IF EXISTS payment_events_payment_id_fkey;

CREATE INDEX IF NOT EXISTS idx_tuition_timings_date_batch
  ON public.tuition_timings(date, batch_id);

-- Publish tuition_timings to Supabase Realtime so student and parent portals
-- reflect daily subject updates immediately.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (
       SELECT 1 FROM pg_publication_tables
       WHERE pubname = 'supabase_realtime'
         AND schemaname = 'public'
         AND tablename = 'tuition_timings'
     ) THEN
    EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.tuition_timings';
  END IF;
END $$;

-- Keep both read and is_read flags aligned when queueing assignment alerts.
CREATE OR REPLACE FUNCTION private.queue_assignment_notifications() RETURNS trigger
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
    INSERT INTO notifications(user_id,sender_id,sender_name,title,message,type,link,related_id,read,is_read)
      VALUES(recipient,NEW.created_by,'SVR Tuition',heading,'A new assignment is ready. Open to view details.',kind,target_link,NEW.id,false,false) RETURNING id INTO nid;
    INSERT INTO assignment_push_queue(id,user_id,title,message,link,kind)
      VALUES(nid,recipient,heading,'A new assignment is ready. Open to view details.',target_link,kind);
  END LOOP;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.queue_assignment_notifications() FROM PUBLIC, anon, authenticated;

-- Allow students to resolve chat peers (e.g. an admin who messaged them) and view
-- peer last_seen_at when show_online_status is enabled.
CREATE OR REPLACE FUNCTION public.has_message_with(p_peer uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT p_peer IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.messages m
    WHERE (m.sender_id = (select auth.uid()) AND m.receiver_id = p_peer)
       OR (m.receiver_id = (select auth.uid()) AND m.sender_id = p_peer)
  );
$$;
ALTER FUNCTION public.has_message_with(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.has_message_with(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.has_message_with(uuid) TO authenticated;

DROP POLICY IF EXISTS "Profiles select chat peers" ON public.profiles;
CREATE POLICY "Profiles select chat peers" ON public.profiles
  FOR SELECT TO authenticated
  USING (public.has_message_with(profiles.id));

DROP POLICY IF EXISTS "activity_student_peers" ON public.user_activity;
CREATE POLICY "activity_student_peers" ON public.user_activity
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = user_activity.user_id
        AND p.show_online_status IS DISTINCT FROM false
    )
    AND (
      public.teaches_my_batch(user_activity.user_id)
      OR public.has_message_with(user_activity.user_id)
    )
  );
