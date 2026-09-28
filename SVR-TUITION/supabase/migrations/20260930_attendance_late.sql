-- Late arrival minutes + attendance audit trail.
--  * attendance.late_minutes (1..600, only meaningful for status 'late'), updated_at, updated_by.
--  * attendance_changes: one row per real insert / change / delete of an attendance row (who, when, old -> new).
-- /api/tutor/attendance/save-sheet writes late_minutes / updated_at / updated_by and falls back to the old columns
-- while this file is not applied. Idempotent. Apply via Supabase SQL Editor.

ALTER TABLE public.attendance ADD COLUMN IF NOT EXISTS late_minutes SMALLINT;
ALTER TABLE public.attendance ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ;
ALTER TABLE public.attendance ADD COLUMN IF NOT EXISTS updated_by UUID;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'attendance_late_minutes_range') THEN
        ALTER TABLE public.attendance
            ADD CONSTRAINT attendance_late_minutes_range CHECK (late_minutes IS NULL OR late_minutes BETWEEN 1 AND 600);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'attendance_updated_by_fkey') THEN
        ALTER TABLE public.attendance
            ADD CONSTRAINT attendance_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;
    END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Audit trail
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.attendance_changes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    -- No FK: the history outlives a deleted attendance row.
    attendance_id UUID,
    student_id UUID,
    batch_id UUID,
    date DATE,
    old_status TEXT,
    new_status TEXT,
    old_late_minutes SMALLINT,
    new_late_minutes SMALLINT,
    old_notes TEXT,
    new_notes TEXT,
    changed_by UUID,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    action TEXT NOT NULL CHECK (action IN ('insert', 'update', 'delete'))
);
CREATE INDEX IF NOT EXISTS idx_attendance_changes_student ON public.attendance_changes(student_id, changed_at DESC);
CREATE INDEX IF NOT EXISTS idx_attendance_changes_batch_date ON public.attendance_changes(batch_id, date);

CREATE OR REPLACE FUNCTION public.log_attendance_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.attendance_changes (attendance_id, student_id, batch_id, date, old_status, new_status,
            old_late_minutes, new_late_minutes, old_notes, new_notes, changed_by, action)
        VALUES (NEW.id, NEW.student_id, NEW.batch_id, NEW.date, NULL, NEW.status::text,
            NULL, NEW.late_minutes, NULL, NEW.notes, coalesce(auth.uid(), NEW.updated_by, NEW.marked_by), 'insert');
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        -- Only real changes (a re-save of the same register writes nothing).
        IF NEW.status IS NOT DISTINCT FROM OLD.status
           AND NEW.late_minutes IS NOT DISTINCT FROM OLD.late_minutes
           AND NEW.notes IS NOT DISTINCT FROM OLD.notes THEN
            RETURN NEW;
        END IF;
        INSERT INTO public.attendance_changes (attendance_id, student_id, batch_id, date, old_status, new_status,
            old_late_minutes, new_late_minutes, old_notes, new_notes, changed_by, action)
        VALUES (NEW.id, NEW.student_id, NEW.batch_id, NEW.date, OLD.status::text, NEW.status::text,
            OLD.late_minutes, NEW.late_minutes, OLD.notes, NEW.notes, coalesce(auth.uid(), NEW.updated_by, NEW.marked_by), 'update');
        RETURN NEW;
    ELSE
        INSERT INTO public.attendance_changes (attendance_id, student_id, batch_id, date, old_status, new_status,
            old_late_minutes, new_late_minutes, old_notes, new_notes, changed_by, action)
        VALUES (OLD.id, OLD.student_id, OLD.batch_id, OLD.date, OLD.status::text, NULL,
            OLD.late_minutes, NULL, OLD.notes, NULL, coalesce(auth.uid(), OLD.updated_by, OLD.marked_by), 'delete');
        RETURN OLD;
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.log_attendance_change() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_attendance_changes ON public.attendance;
CREATE TRIGGER trg_attendance_changes
    AFTER INSERT OR UPDATE OR DELETE ON public.attendance
    FOR EACH ROW EXECUTE FUNCTION public.log_attendance_change();

ALTER TABLE public.attendance_changes ENABLE ROW LEVEL SECURITY;

-- Admin reads all; a tutor reads the history of batches they teach. No client writes (trigger only).
DROP POLICY IF EXISTS "View attendance changes" ON public.attendance_changes;
CREATE POLICY "View attendance changes" ON public.attendance_changes
    FOR SELECT TO authenticated
    USING (
        public.get_auth_role() = 'admin'
        OR EXISTS (
            SELECT 1 FROM public.batch_tutors bt
            WHERE bt.batch_id = attendance_changes.batch_id AND bt.tutor_id = (select auth.uid())
        )
    );

REVOKE ALL ON public.attendance_changes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.attendance_changes TO authenticated;

NOTIFY pgrst, 'reload schema';
