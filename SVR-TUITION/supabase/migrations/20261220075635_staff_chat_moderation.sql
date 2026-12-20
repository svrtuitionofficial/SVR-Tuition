CREATE FUNCTION private.audit_chat_removal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  actor_id uuid := auth.uid();
  staff_role text;
BEGIN
  IF NEW.deleted_at IS NOT DISTINCT FROM OLD.deleted_at THEN RETURN NEW; END IF;
  SELECT role::text INTO staff_role FROM public.profiles WHERE id = actor_id AND is_active;
  IF OLD.deleted_at IS NOT NULL OR NEW.deleted_at IS NULL
    OR staff_role IS NULL OR staff_role NOT IN ('admin','tutor')
    OR (staff_role = 'tutor' AND (OLD.batch_id IS NOT NULL OR (actor_id IS DISTINCT FROM OLD.sender_id AND actor_id IS DISTINCT FROM OLD.receiver_id))) THEN
    RAISE EXCEPTION 'Message removal is not permitted' USING ERRCODE = '42501';
  END IF;
  NEW.deleted_at := now();
  NEW.text := NULL;
  NEW.attachment_url := NULL;
  NEW.attachment_name := NULL;
  INSERT INTO public.audit_log (actor, action, table_name, row_id, diff)
  VALUES (actor_id, 'DELETE', 'messages', OLD.id::text,
    jsonb_build_object('sender_id', jsonb_build_object('old', OLD.sender_id),
      'receiver_id', jsonb_build_object('old', OLD.receiver_id),
      'had_attachment', jsonb_build_object('old', OLD.attachment_url IS NOT NULL)));
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.audit_chat_removal() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER audit_chat_removal BEFORE UPDATE OF deleted_at ON public.messages
FOR EACH ROW EXECUTE FUNCTION private.audit_chat_removal();

CREATE FUNCTION public.staff_remove_chat_message(p_message_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_user uuid := auth.uid();
  v_role text;
BEGIN
  SELECT role::text INTO v_role FROM public.profiles WHERE id = v_user AND is_active;
  IF v_role IS NULL OR v_role NOT IN ('admin','tutor') THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;
  UPDATE public.messages SET deleted_at = now()
  WHERE id = p_message_id AND deleted_at IS NULL AND batch_id IS NULL
    AND (v_role = 'admin' OR v_user IN (sender_id, receiver_id));
  RETURN FOUND;
END;
$$;

CREATE FUNCTION public.chat_forward_tutors()
RETURNS TABLE(id uuid, full_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT p.id, p.full_name FROM public.profiles p
  WHERE p.role = 'tutor' AND p.is_active AND p.id <> auth.uid()
    AND EXISTS (SELECT 1 FROM public.profiles a WHERE a.id = auth.uid() AND a.is_active AND a.role IN ('admin','tutor'))
  ORDER BY p.full_name, p.id LIMIT 200;
$$;

CREATE FUNCTION public.staff_forward_chat_text(p_message_id uuid, p_tutor_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_role text;
  v_actor_name text;
  v_student_name text;
  v_message public.messages;
BEGIN
  SELECT role::text, full_name INTO v_role, v_actor_name FROM public.profiles WHERE id = v_actor AND is_active;
  IF v_role IS NULL OR v_role NOT IN ('admin','tutor') THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_message FROM public.messages
    WHERE id = p_message_id AND batch_id IS NULL AND deleted_at IS NULL
      AND (v_role = 'admin' OR v_actor IN (sender_id, receiver_id)) FOR SHARE;
  IF NOT FOUND OR nullif(btrim(v_message.text), '') IS NULL THEN RETURN false; END IF;
  SELECT full_name INTO v_student_name FROM public.profiles WHERE id = v_message.sender_id AND role = 'student';
  IF NOT FOUND OR p_tutor_id = v_actor OR NOT EXISTS (
    SELECT 1 FROM public.profiles WHERE id = p_tutor_id AND role = 'tutor' AND is_active
  ) THEN RETURN false; END IF;

  INSERT INTO public.notifications (user_id, sender_id, sender_name, title, message, type, priority, read)
  VALUES (p_tutor_id, v_actor, v_actor_name, 'Forwarded student message',
    coalesce(v_student_name, 'Student') || ' wrote: ' || left(v_message.text, 1000), 'system', 'normal', false);
  INSERT INTO public.audit_log (actor, action, table_name, row_id, diff)
  VALUES (v_actor, 'INSERT', 'chat_forwards', p_message_id::text,
    jsonb_build_object('recipient_id', jsonb_build_object('new', p_tutor_id),
      'source_student_id', jsonb_build_object('new', v_message.sender_id)));
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.staff_remove_chat_message(uuid), public.chat_forward_tutors(), public.staff_forward_chat_text(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_remove_chat_message(uuid), public.chat_forward_tutors(), public.staff_forward_chat_text(uuid, uuid) TO authenticated;
