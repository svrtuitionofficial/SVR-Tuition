CREATE FUNCTION private.guard_chat_content()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF (NEW.sender_id, NEW.receiver_id, NEW.batch_id) IS DISTINCT FROM (OLD.sender_id, OLD.receiver_id, OLD.batch_id) THEN
    RAISE EXCEPTION 'Message participants cannot be changed' USING ERRCODE = '42501';
  END IF;
  IF NEW.deleted_at IS DISTINCT FROM OLD.deleted_at THEN RETURN NEW; END IF;
  IF (NEW.attachment_url, NEW.attachment_name) IS DISTINCT FROM (OLD.attachment_url, OLD.attachment_name) THEN
    RAISE EXCEPTION 'Message attachments cannot be changed' USING ERRCODE = '42501';
  END IF;
  IF NEW.text IS DISTINCT FROM OLD.text THEN
    IF OLD.deleted_at IS NOT NULL OR auth.uid() IS DISTINCT FROM OLD.sender_id OR nullif(btrim(NEW.text),'') IS NULL THEN
      RAISE EXCEPTION 'Message text cannot be changed' USING ERRCODE = '42501';
    END IF;
    NEW.edited_at := now();
    INSERT INTO public.audit_log (actor, action, table_name, row_id, diff)
    VALUES (auth.uid(), 'UPDATE', 'messages', OLD.id::text,
      jsonb_build_object('edited_at', jsonb_build_object('old', OLD.edited_at, 'new', NEW.edited_at)));
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_chat_content() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_chat_content BEFORE UPDATE ON public.messages
FOR EACH ROW EXECUTE FUNCTION private.guard_chat_content();
