-- ==============================================================================
-- Migration: Work Done Enhancements
-- Description:
--   1. Adds optional chapter_id FK to public.syllabus_chapters for tying daily
--      work-done entries directly to syllabus tracker progress.
--   2. Adds covering indexes for created_by / updated_by / chapter_id FKs.
--   3. Adds public.copy_work_done_week_to_month() RPC so tutors/admins can copy
--      a source week's schedule onto every matching weekday in a target month
--      (keeping Mon/Wed/Fri subjects aligned instead of shifting by date number).
-- ==============================================================================

ALTER TABLE public.work_done_entries
  ADD COLUMN IF NOT EXISTS chapter_id UUID REFERENCES public.syllabus_chapters(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_work_done_chapter
  ON public.work_done_entries(chapter_id)
  WHERE chapter_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_work_done_created_by
  ON public.work_done_entries(created_by)
  WHERE created_by IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_work_done_updated_by
  ON public.work_done_entries(updated_by)
  WHERE updated_by IS NOT NULL;

-- Copy every entry from the 7-day window starting at p_source_week_start onto all
-- matching weekdays in the month containing p_target_month. Copied entries start
-- hidden (show_to_student = false) with portions & page numbers cleared.
CREATE OR REPLACE FUNCTION public.copy_work_done_week_to_month(
  p_scope_type TEXT,
  p_batch_id UUID,
  p_student_id UUID,
  p_source_week_start DATE,
  p_target_month DATE
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_role public.user_role := public.get_auth_role();
  v_src_end DATE := p_source_week_start + 6;
  v_tgt_start DATE := date_trunc('month', p_target_month)::date;
  v_tgt_end DATE := (date_trunc('month', p_target_month) + interval '1 month - 1 day')::date;
  v_inserted INTEGER := 0;
BEGIN
  IF v_uid IS NULL OR v_role NOT IN ('admin'::public.user_role, 'tutor'::public.user_role) THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;

  IF p_source_week_start IS NULL OR p_target_month IS NULL THEN
    RAISE EXCEPTION 'Source week and target month are required';
  END IF;

  IF p_scope_type = 'batch' THEN
    IF p_batch_id IS NULL THEN RAISE EXCEPTION 'Batch is required'; END IF;
    IF v_role = 'tutor'::public.user_role AND NOT public.is_tutor_of_batch(p_batch_id) THEN
      RAISE EXCEPTION 'Not allowed for this batch' USING ERRCODE = '42501';
    END IF;
  ELSIF p_scope_type = 'student' THEN
    IF p_student_id IS NULL THEN RAISE EXCEPTION 'Student is required'; END IF;
    IF v_role = 'tutor'::public.user_role AND NOT public.is_tutor_of_student(p_student_id) THEN
      RAISE EXCEPTION 'Not allowed for this student' USING ERRCODE = '42501';
    END IF;
  ELSE
    RAISE EXCEPTION 'Invalid scope type';
  END IF;

  INSERT INTO public.work_done_entries (
    scope_type, batch_id, student_id, chapter_id, entry_date, start_time, end_time,
    subject, topic, portions_completed, pages_completed, notes,
    tutor_id, show_to_student,
    show_subject, show_timing, show_topic, show_portions, show_pages, show_tutor, show_notes,
    created_by, updated_by
  )
  SELECT
    w.scope_type,
    w.batch_id,
    w.student_id,
    w.chapter_id,
    d.dt::date,
    w.start_time,
    w.end_time,
    w.subject,
    w.topic,
    NULL,
    NULL,
    w.notes,
    w.tutor_id,
    false,
    w.show_subject,
    w.show_timing,
    w.show_topic,
    w.show_portions,
    w.show_pages,
    w.show_tutor,
    w.show_notes,
    v_uid,
    v_uid
  FROM public.work_done_entries w
  JOIN generate_series(v_tgt_start, v_tgt_end, interval '1 day') AS d(dt)
    ON EXTRACT(DOW FROM d.dt) = EXTRACT(DOW FROM w.entry_date)
  WHERE w.scope_type = p_scope_type
    AND w.entry_date BETWEEN p_source_week_start AND v_src_end
    AND (
      (p_scope_type = 'batch' AND w.batch_id = p_batch_id)
      OR (p_scope_type = 'student' AND w.student_id = p_student_id)
    );

  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  RETURN v_inserted;
END;
$$;
ALTER FUNCTION public.copy_work_done_week_to_month(TEXT, UUID, UUID, DATE, DATE) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.copy_work_done_week_to_month(TEXT, UUID, UUID, DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.copy_work_done_week_to_month(TEXT, UUID, UUID, DATE, DATE) TO authenticated;
