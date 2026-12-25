-- ==============================================================================
-- Migration: Work Done / Batch & Student Schedule Calendar
-- Description: Dedicated schedule & daily work-done tracker supporting multiple
--              subject sessions per day, batch OR individual student scope,
--              full-month planning, copy-previous-month, and server-enforced
--              field-level privacy controls for students and linked parents.
--
-- Security model:
--   * Students and parents have ZERO direct SELECT policy on work_done_entries.
--   * All student/parent reads go through public.get_shared_work_done(), which
--     filters to show_to_student = true AND projects each optional field as
--     NULL when its matching show_* boolean is false.
--   * Staff (admin = all; tutor = assigned batches & enrolled students) have
--     full CRUD with no date lock so past/present/future entries stay editable.
-- ==============================================================================

-- 1. Helper: is the caller an active tutor of a student via any shared batch?
CREATE OR REPLACE FUNCTION public.is_tutor_of_student(p_student_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p_student_id IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.enrollments e
    JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
    WHERE e.student_id = p_student_id
      AND e.is_active = true
      AND bt.tutor_id = (SELECT auth.uid())
  );
$$;
ALTER FUNCTION public.is_tutor_of_student(UUID) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_tutor_of_student(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_tutor_of_student(UUID) TO authenticated;

-- 2. Main table: public.work_done_entries
CREATE TABLE IF NOT EXISTS public.work_done_entries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  scope_type TEXT NOT NULL CHECK (scope_type IN ('batch', 'student')),
  batch_id UUID REFERENCES public.batches(id) ON DELETE CASCADE,
  student_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
  entry_date DATE NOT NULL,
  start_time TEXT CHECK (start_time IS NULL OR start_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
  end_time TEXT CHECK (end_time IS NULL OR end_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
  subject TEXT NOT NULL CHECK (length(trim(subject)) BETWEEN 1 AND 120),
  topic TEXT CHECK (topic IS NULL OR length(topic) <= 240),
  portions_completed TEXT CHECK (portions_completed IS NULL OR length(portions_completed) <= 2000),
  pages_completed TEXT CHECK (pages_completed IS NULL OR length(pages_completed) <= 120),
  notes TEXT CHECK (notes IS NULL OR length(notes) <= 2000),
  tutor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  tutor_name_snapshot TEXT CHECK (tutor_name_snapshot IS NULL OR length(tutor_name_snapshot) <= 120),

  -- Privacy controls (hidden from students/parents by default)
  show_to_student BOOLEAN NOT NULL DEFAULT false,
  show_subject BOOLEAN NOT NULL DEFAULT true,
  show_timing BOOLEAN NOT NULL DEFAULT true,
  show_topic BOOLEAN NOT NULL DEFAULT true,
  show_portions BOOLEAN NOT NULL DEFAULT true,
  show_pages BOOLEAN NOT NULL DEFAULT true,
  show_tutor BOOLEAN NOT NULL DEFAULT true,
  show_notes BOOLEAN NOT NULL DEFAULT false,

  created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  CONSTRAINT work_done_scope_check CHECK (
    (scope_type = 'batch' AND batch_id IS NOT NULL AND student_id IS NULL)
    OR (scope_type = 'student' AND student_id IS NOT NULL)
  ),
  CONSTRAINT work_done_time_order CHECK (
    start_time IS NULL OR end_time IS NULL OR end_time > start_time
  ),
  CONSTRAINT work_done_shared_has_field CHECK (
    NOT show_to_student
    OR (show_subject OR show_timing OR show_topic OR show_portions OR show_pages OR show_tutor OR show_notes)
  )
);

-- 3. Indexes
CREATE INDEX IF NOT EXISTS idx_work_done_batch_date
  ON public.work_done_entries(batch_id, entry_date)
  WHERE scope_type = 'batch';

CREATE INDEX IF NOT EXISTS idx_work_done_student_date
  ON public.work_done_entries(student_id, entry_date)
  WHERE scope_type = 'student';

CREATE INDEX IF NOT EXISTS idx_work_done_date_shared
  ON public.work_done_entries(entry_date, show_to_student);

CREATE INDEX IF NOT EXISTS idx_work_done_tutor
  ON public.work_done_entries(tutor_id);

-- 4. Trigger: audit timestamps, actor IDs, and tutor name snapshot
CREATE OR REPLACE FUNCTION public.stamp_work_done_entry()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_name TEXT;
BEGIN
  NEW.subject := trim(NEW.subject);
  NEW.topic := NULLIF(trim(COALESCE(NEW.topic, '')), '');
  NEW.portions_completed := NULLIF(trim(COALESCE(NEW.portions_completed, '')), '');
  NEW.pages_completed := NULLIF(trim(COALESCE(NEW.pages_completed, '')), '');
  NEW.notes := NULLIF(trim(COALESCE(NEW.notes, '')), '');
  NEW.updated_at := now();
  NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);

  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(NEW.created_by, auth.uid());
    NEW.tutor_id := COALESCE(NEW.tutor_id, auth.uid());
  END IF;

  IF NEW.tutor_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.tutor_id IS DISTINCT FROM OLD.tutor_id OR NEW.tutor_name_snapshot IS NULL) THEN
    SELECT COALESCE(NULLIF(trim(p.full_name), ''), p.email)
      INTO v_name
      FROM public.profiles p
      WHERE p.id = NEW.tutor_id;
    NEW.tutor_name_snapshot := left(v_name, 120);
  ELSIF NEW.tutor_id IS NULL THEN
    NEW.tutor_name_snapshot := NULL;
  END IF;

  RETURN NEW;
END;
$$;
ALTER FUNCTION public.stamp_work_done_entry() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.stamp_work_done_entry() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_stamp_work_done_entry ON public.work_done_entries;
CREATE TRIGGER trg_stamp_work_done_entry
  BEFORE INSERT OR UPDATE ON public.work_done_entries
  FOR EACH ROW
  EXECUTE FUNCTION public.stamp_work_done_entry();

-- 5. Minimal Grants & Staff-Only RLS
ALTER TABLE public.work_done_entries ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.work_done_entries FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.work_done_entries TO authenticated;

DROP POLICY IF EXISTS "svr_authenticated_select" ON public.work_done_entries;
CREATE POLICY "svr_authenticated_select" ON public.work_done_entries
  FOR SELECT TO authenticated
  USING (
    (SELECT public.get_auth_role()) = 'admin'::public.user_role
    OR (
      (SELECT public.get_auth_role()) = 'tutor'::public.user_role
      AND (
        (scope_type = 'batch' AND public.is_tutor_of_batch(batch_id))
        OR (scope_type = 'student' AND public.is_tutor_of_student(student_id))
      )
    )
  );

DROP POLICY IF EXISTS "svr_authenticated_insert" ON public.work_done_entries;
CREATE POLICY "svr_authenticated_insert" ON public.work_done_entries
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.get_auth_role()) = 'admin'::public.user_role
    OR (
      (SELECT public.get_auth_role()) = 'tutor'::public.user_role
      AND (
        (scope_type = 'batch' AND public.is_tutor_of_batch(batch_id))
        OR (scope_type = 'student' AND public.is_tutor_of_student(student_id))
      )
    )
  );

DROP POLICY IF EXISTS "svr_authenticated_update" ON public.work_done_entries;
CREATE POLICY "svr_authenticated_update" ON public.work_done_entries
  FOR UPDATE TO authenticated
  USING (
    (SELECT public.get_auth_role()) = 'admin'::public.user_role
    OR (
      (SELECT public.get_auth_role()) = 'tutor'::public.user_role
      AND (
        (scope_type = 'batch' AND public.is_tutor_of_batch(batch_id))
        OR (scope_type = 'student' AND public.is_tutor_of_student(student_id))
      )
    )
  )
  WITH CHECK (
    (SELECT public.get_auth_role()) = 'admin'::public.user_role
    OR (
      (SELECT public.get_auth_role()) = 'tutor'::public.user_role
      AND (
        (scope_type = 'batch' AND public.is_tutor_of_batch(batch_id))
        OR (scope_type = 'student' AND public.is_tutor_of_student(student_id))
      )
    )
  );

DROP POLICY IF EXISTS "svr_authenticated_delete" ON public.work_done_entries;
CREATE POLICY "svr_authenticated_delete" ON public.work_done_entries
  FOR DELETE TO authenticated
  USING (
    (SELECT public.get_auth_role()) = 'admin'::public.user_role
    OR (
      (SELECT public.get_auth_role()) = 'tutor'::public.user_role
      AND (
        (scope_type = 'batch' AND public.is_tutor_of_batch(batch_id))
        OR (scope_type = 'student' AND public.is_tutor_of_student(student_id))
      )
    )
  );

-- 6. Student / Parent Redacted Projection RPC
CREATE OR REPLACE FUNCTION public.get_shared_work_done(
  p_month_start DATE,
  p_month_end DATE,
  p_student_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id UUID,
  scope_type TEXT,
  batch_id UUID,
  batch_name TEXT,
  student_id UUID,
  entry_date DATE,
  start_time TEXT,
  end_time TEXT,
  subject TEXT,
  topic TEXT,
  portions_completed TEXT,
  pages_completed TEXT,
  notes TEXT,
  tutor_name TEXT,
  updated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_role public.user_role := public.get_auth_role();
  v_target UUID := COALESCE(p_student_id, v_uid);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF p_month_start IS NULL OR p_month_end IS NULL OR p_month_end < p_month_start OR (p_month_end - p_month_start) > 93 THEN
    RAISE EXCEPTION 'Invalid date range (max 93 days)';
  END IF;

  IF NOT (
    v_target = v_uid
    OR v_role = 'admin'::public.user_role
    OR public.is_parent_of(v_target)
    OR (v_role = 'tutor'::public.user_role AND public.is_tutor_of_student(v_target))
  ) THEN
    RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    w.id,
    w.scope_type,
    w.batch_id,
    b.name AS batch_name,
    w.student_id,
    w.entry_date,
    CASE WHEN w.show_timing THEN w.start_time ELSE NULL END AS start_time,
    CASE WHEN w.show_timing THEN w.end_time ELSE NULL END AS end_time,
    CASE WHEN w.show_subject THEN w.subject ELSE NULL END AS subject,
    CASE WHEN w.show_topic THEN w.topic ELSE NULL END AS topic,
    CASE WHEN w.show_portions THEN w.portions_completed ELSE NULL END AS portions_completed,
    CASE WHEN w.show_pages THEN w.pages_completed ELSE NULL END AS pages_completed,
    CASE WHEN w.show_notes THEN w.notes ELSE NULL END AS notes,
    CASE WHEN w.show_tutor THEN w.tutor_name_snapshot ELSE NULL END AS tutor_name,
    w.updated_at
  FROM public.work_done_entries w
  LEFT JOIN public.batches b ON b.id = w.batch_id
  WHERE w.show_to_student = true
    AND w.entry_date BETWEEN p_month_start AND p_month_end
    AND (
      (w.scope_type = 'student' AND w.student_id = v_target)
      OR (w.scope_type = 'batch' AND EXISTS (
        SELECT 1
        FROM public.enrollments e
        WHERE e.batch_id = w.batch_id
          AND e.student_id = v_target
          AND e.is_active = true
      ))
    )
  ORDER BY w.entry_date ASC, w.start_time ASC NULLS LAST, w.created_at ASC;
END;
$$;
ALTER FUNCTION public.get_shared_work_done(DATE, DATE, UUID) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.get_shared_work_done(DATE, DATE, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_shared_work_done(DATE, DATE, UUID) TO authenticated;

-- 7. Copy previous month helper RPC (copies as hidden drafts so staff review before sharing)
CREATE OR REPLACE FUNCTION public.copy_work_done_month(
  p_scope_type TEXT,
  p_batch_id UUID,
  p_student_id UUID,
  p_from_month DATE,
  p_to_month DATE
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_role public.user_role := public.get_auth_role();
  v_from_start DATE := date_trunc('month', p_from_month)::date;
  v_from_end DATE := (date_trunc('month', p_from_month) + interval '1 month - 1 day')::date;
  v_to_start DATE := date_trunc('month', p_to_month)::date;
  v_to_days INTEGER := EXTRACT(DAY FROM (date_trunc('month', p_to_month) + interval '1 month - 1 day'))::int;
  v_inserted INTEGER := 0;
BEGIN
  IF v_uid IS NULL OR v_role NOT IN ('admin'::public.user_role, 'tutor'::public.user_role) THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;

  IF p_scope_type = 'batch' THEN
    IF p_batch_id IS NULL THEN
      RAISE EXCEPTION 'Batch is required';
    END IF;
    IF v_role = 'tutor'::public.user_role AND NOT public.is_tutor_of_batch(p_batch_id) THEN
      RAISE EXCEPTION 'Not allowed for this batch' USING ERRCODE = '42501';
    END IF;
  ELSIF p_scope_type = 'student' THEN
    IF p_student_id IS NULL THEN
      RAISE EXCEPTION 'Student is required';
    END IF;
    IF v_role = 'tutor'::public.user_role AND NOT public.is_tutor_of_student(p_student_id) THEN
      RAISE EXCEPTION 'Not allowed for this student' USING ERRCODE = '42501';
    END IF;
  ELSE
    RAISE EXCEPTION 'Invalid scope type';
  END IF;

  INSERT INTO public.work_done_entries (
    scope_type, batch_id, student_id, entry_date, start_time, end_time,
    subject, topic, portions_completed, pages_completed, notes,
    tutor_id, show_to_student,
    show_subject, show_timing, show_topic, show_portions, show_pages, show_tutor, show_notes,
    created_by, updated_by
  )
  SELECT
    w.scope_type,
    w.batch_id,
    w.student_id,
    (v_to_start + (EXTRACT(DAY FROM w.entry_date)::int - 1))::date,
    w.start_time,
    w.end_time,
    w.subject,
    w.topic,
    NULL, -- Portions completed reset for the new month
    NULL, -- Page numbers reset for the new month
    w.notes,
    w.tutor_id,
    false, -- Always start hidden until reviewed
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
  WHERE w.scope_type = p_scope_type
    AND w.entry_date BETWEEN v_from_start AND v_from_end
    AND EXTRACT(DAY FROM w.entry_date)::int <= v_to_days
    AND (
      (p_scope_type = 'batch' AND w.batch_id = p_batch_id)
      OR (p_scope_type = 'student' AND w.student_id = p_student_id)
    );

  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  RETURN v_inserted;
END;
$$;
ALTER FUNCTION public.copy_work_done_month(TEXT, UUID, UUID, DATE, DATE) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.copy_work_done_month(TEXT, UUID, UUID, DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.copy_work_done_month(TEXT, UUID, UUID, DATE, DATE) TO authenticated;

-- 8. Publish to Supabase Realtime (RLS ensures only staff receive events)
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (
       SELECT 1 FROM pg_publication_tables
       WHERE pubname = 'supabase_realtime'
         AND schemaname = 'public'
         AND tablename = 'work_done_entries'
     ) THEN
    EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.work_done_entries';
  END IF;
END $$;
