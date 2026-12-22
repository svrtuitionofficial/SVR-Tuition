-- Performance Optimization Script for SVR Tuition

-- 1. ADD MISSING FOREIGN KEY INDEXES
-- These improve JOIN performance and DELETE cascades
CREATE INDEX IF NOT EXISTS idx_attendance_student_id ON public.attendance(student_id);
CREATE INDEX IF NOT EXISTS idx_attendance_batch_id ON public.attendance(batch_id);
CREATE INDEX IF NOT EXISTS idx_marks_student_id ON public.marks(student_id);
CREATE INDEX IF NOT EXISTS idx_marks_exam_id ON public.marks(exam_id);
CREATE INDEX IF NOT EXISTS idx_messages_sender_id ON public.messages(sender_id);
CREATE INDEX IF NOT EXISTS idx_messages_receiver_id ON public.messages(receiver_id);
CREATE INDEX IF NOT EXISTS idx_payments_student_id ON public.payments(student_id);
CREATE INDEX IF NOT EXISTS idx_enrollments_student_id ON public.enrollments(student_id);
CREATE INDEX IF NOT EXISTS idx_enrollments_batch_id ON public.enrollments(batch_id);
CREATE INDEX IF NOT EXISTS idx_batch_tutors_batch_id ON public.batch_tutors(batch_id);
CREATE INDEX IF NOT EXISTS idx_batch_tutors_tutor_id ON public.batch_tutors(tutor_id);

-- 2. OPTIMIZE RLS POLICIES (INITPLAN)
-- Wrapping auth.uid() in a subquery lets Postgres cache the value once per query
-- instead of re-evaluating it for every single row.

-- Profiles
DROP POLICY IF EXISTS "Users can view own profile" ON public.profiles;
CREATE POLICY "Users can view own profile" ON public.profiles
    FOR SELECT USING (id = (select auth.uid()));

-- Messages
DROP POLICY IF EXISTS "Users can view their own messages" ON public.messages;
CREATE POLICY "Users can view their own messages" ON public.messages
    FOR SELECT USING (
        sender_id = (select auth.uid()) 
        OR receiver_id = (select auth.uid())
    );

-- Attendance
DROP POLICY IF EXISTS "Students can view own attendance" ON public.attendance;
CREATE POLICY "Students can view own attendance" ON public.attendance
    FOR SELECT USING (student_id = (select auth.uid()));

-- Notifications
DROP POLICY IF EXISTS "Users can view own notifications" ON public.notifications;
CREATE POLICY "Users can view own notifications" ON public.notifications
    FOR SELECT USING (user_id = (select auth.uid()));

-- 3. HARDEN SECURITY DEFINER FUNCTIONS
-- Adding SET search_path prevents search path hijacking

ALTER FUNCTION public.handle_new_user() SET search_path = public;

-- Ensure audit functions exist and are hardened
CREATE OR REPLACE FUNCTION public.log_marks_change()
RETURNS TRIGGER 
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND (OLD.score != NEW.score OR OLD.remarks IS DISTINCT FROM NEW.remarks) THEN
        INSERT INTO public.marks_history (
            marks_id, exam_id, student_id,
            old_score, new_score, old_remarks, new_remarks,
            changed_by, changed_at
        ) VALUES (
            NEW.id, NEW.exam_id, NEW.student_id,
            OLD.score, NEW.score, OLD.remarks, NEW.remarks,
            COALESCE(auth.uid(), NEW.graded_by), NOW()
        );
    ELSIF TG_OP = 'INSERT' THEN
        INSERT INTO public.marks_history (
            marks_id, exam_id, student_id,
            old_score, new_score, old_remarks, new_remarks,
            changed_by, changed_at
        ) VALUES (
            NEW.id, NEW.exam_id, NEW.student_id,
            NULL, NEW.score, NULL, NEW.remarks,
            COALESCE(auth.uid(), NEW.graded_by), NOW()
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.log_attendance_change()
RETURNS TRIGGER 
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.status != NEW.status THEN
        INSERT INTO public.attendance_history (
            attendance_id, student_id, batch_id, date,
            status, old_status, changed_by, changed_at
        ) VALUES (
            NEW.id, NEW.student_id, NEW.batch_id, NEW.date,
            NEW.status, OLD.status, COALESCE(auth.uid(), NEW.marked_by), NOW()
        );
    ELSIF TG_OP = 'INSERT' THEN
        INSERT INTO public.attendance_history (
            attendance_id, student_id, batch_id, date,
            status, old_status, changed_by, changed_at
        ) VALUES (
            NEW.id, NEW.student_id, NEW.batch_id, NEW.date,
            NEW.status, NULL, COALESCE(auth.uid(), NEW.marked_by), NOW()
        );
    END IF;
    RETURN NEW;
END;
$$;
