CREATE FUNCTION private.audit_academic_delete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_row jsonb := to_jsonb(OLD);
BEGIN
  INSERT INTO public.audit_log (actor, action, table_name, row_id, diff)
  VALUES (
    auth.uid(), 'DELETE', TG_TABLE_NAME, v_row ->> 'id',
    jsonb_strip_nulls(jsonb_build_object(
      'title', jsonb_build_object('old', left(coalesce(v_row ->> 'title', v_row ->> 'name'), 200)),
      'batch_id', jsonb_build_object('old', v_row ->> 'batch_id')
    ))
  );
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION private.audit_academic_delete() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER audit_academic_delete AFTER DELETE ON public.homework
FOR EACH ROW EXECUTE FUNCTION private.audit_academic_delete();
CREATE TRIGGER audit_academic_delete AFTER DELETE ON public.exams
FOR EACH ROW EXECUTE FUNCTION private.audit_academic_delete();
CREATE TRIGGER audit_academic_delete AFTER DELETE ON public.quizzes
FOR EACH ROW EXECUTE FUNCTION private.audit_academic_delete();
CREATE TRIGGER audit_academic_delete AFTER DELETE ON public.test_papers
FOR EACH ROW EXECUTE FUNCTION private.audit_academic_delete();
