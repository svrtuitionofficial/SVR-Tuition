CREATE TABLE public.quiz_staff_remarks (
  submission_id uuid PRIMARY KEY REFERENCES public.quiz_submissions(id) ON DELETE CASCADE,
  remark text NOT NULL CHECK (char_length(remark) BETWEEN 1 AND 1000),
  updated_by uuid NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.quiz_staff_remarks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.quiz_staff_remarks FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.staff_quiz_remark(p_quiz_id uuid, p_student_id uuid, p_remark text DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_role text;
  v_submission uuid;
  v_batch uuid;
  v_old text;
  v_new text;
BEGIN
  SELECT role::text INTO v_role FROM public.profiles WHERE id = v_actor AND is_active;
  IF v_role IS NULL OR v_role NOT IN ('admin', 'tutor') THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;

  SELECT s.id, q.batch_id INTO v_submission, v_batch
  FROM public.quiz_submissions s JOIN public.quizzes q ON q.id = s.quiz_id
  WHERE s.quiz_id = p_quiz_id AND s.student_id = p_student_id AND s.submitted_at IS NOT NULL
  FOR UPDATE OF s;

  IF NOT FOUND OR (v_role = 'tutor' AND NOT coalesce(public.is_tutor_of_batch(v_batch), false)) THEN
    RAISE EXCEPTION 'Submitted attempt not found or access denied' USING ERRCODE = '42501';
  END IF;

  SELECT remark INTO v_old FROM public.quiz_staff_remarks WHERE submission_id = v_submission;
  IF p_remark IS NULL THEN RETURN v_old; END IF;
  v_new := nullif(btrim(p_remark), '');
  IF char_length(v_new) > 1000 THEN
    RAISE EXCEPTION 'Keep the remark under 1001 characters' USING ERRCODE = '22023';
  END IF;
  IF v_old IS NOT DISTINCT FROM v_new THEN RETURN v_new; END IF;

  IF v_new IS NULL THEN
    DELETE FROM public.quiz_staff_remarks WHERE submission_id = v_submission;
  ELSE
    INSERT INTO public.quiz_staff_remarks (submission_id, remark, updated_by)
    VALUES (v_submission, v_new, v_actor)
    ON CONFLICT (submission_id) DO UPDATE
      SET remark = excluded.remark, updated_by = excluded.updated_by, updated_at = now();
  END IF;

  INSERT INTO public.audit_log (actor, action, table_name, row_id, diff)
  VALUES (v_actor,
    CASE WHEN v_new IS NULL THEN 'DELETE' WHEN v_old IS NULL THEN 'INSERT' ELSE 'UPDATE' END,
    'quiz_staff_remarks', v_submission::text,
    jsonb_build_object('remark', jsonb_build_object('old', v_old, 'new', v_new)));
  RETURN v_new;
END;
$$;

REVOKE ALL ON FUNCTION public.staff_quiz_remark(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_quiz_remark(uuid, uuid, text) TO authenticated;
