-- ============================================
-- SVR TUITION - PRODUCTION MIGRATION
-- Institution-grade, Payment-safe, Audit-ready
-- ============================================

-- ============================================
-- 1. AUDIT & HISTORY TABLES
-- ============================================

-- Attendance History (shadow table for audit trail)
CREATE TABLE IF NOT EXISTS attendance_history (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    attendance_id UUID NOT NULL,
    student_id UUID NOT NULL,
    batch_id UUID NOT NULL,
    date DATE NOT NULL,
    status attendance_status NOT NULL,
    old_status attendance_status,
    changed_by UUID NOT NULL REFERENCES profiles(id),
    change_reason TEXT,
    changed_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_attendance_history_attendance ON attendance_history(attendance_id);
CREATE INDEX IF NOT EXISTS idx_attendance_history_student ON attendance_history(student_id);
CREATE INDEX IF NOT EXISTS idx_attendance_history_changed_at ON attendance_history(changed_at DESC);

-- Marks History (shadow table for grade changes)
CREATE TABLE IF NOT EXISTS marks_history (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    marks_id UUID NOT NULL,
    exam_id UUID NOT NULL,
    student_id UUID NOT NULL,
    old_score INTEGER,
    new_score INTEGER NOT NULL,
    old_remarks TEXT,
    new_remarks TEXT,
    changed_by UUID NOT NULL REFERENCES profiles(id),
    change_reason TEXT,
    changed_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_marks_history_marks ON marks_history(marks_id);
CREATE INDEX IF NOT EXISTS idx_marks_history_student ON marks_history(student_id);
CREATE INDEX IF NOT EXISTS idx_marks_history_changed_at ON marks_history(changed_at DESC);

-- Payment Events (immutable payment audit log)
CREATE TABLE IF NOT EXISTS payment_events (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    payment_id UUID NOT NULL REFERENCES payments(id),
    event_type TEXT NOT NULL, -- 'created', 'paid', 'overdue', 'waived', 'refunded', 'grace_extended'
    old_status payment_status,
    new_status payment_status,
    amount_change INTEGER DEFAULT 0,
    metadata JSONB DEFAULT '{}',
    created_by UUID REFERENCES profiles(id),
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_payment_events_payment ON payment_events(payment_id);
CREATE INDEX IF NOT EXISTS idx_payment_events_type ON payment_events(event_type);
CREATE INDEX IF NOT EXISTS idx_payment_events_created ON payment_events(created_at DESC);

-- ============================================
-- 2. ACADEMIC INTEGRITY CONTROLS
-- ============================================

-- Add is_locked to test_papers (immutable after publishing)
ALTER TABLE test_papers ADD COLUMN IF NOT EXISTS is_locked BOOLEAN DEFAULT false;
ALTER TABLE test_papers ADD COLUMN IF NOT EXISTS locked_at TIMESTAMPTZ;
ALTER TABLE test_papers ADD COLUMN IF NOT EXISTS locked_by UUID REFERENCES profiles(id);

-- Add is_locked to homework (immutable after deadline)
ALTER TABLE homework ADD COLUMN IF NOT EXISTS is_locked BOOLEAN DEFAULT false;
ALTER TABLE homework ADD COLUMN IF NOT EXISTS auto_lock_after_due BOOLEAN DEFAULT true;
ALTER TABLE homework ADD COLUMN IF NOT EXISTS student_id UUID REFERENCES profiles(id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS idx_homework_student ON homework(student_id);

-- Add is_locked to homework_submissions (no re-submission after grading)
ALTER TABLE homework_submissions ADD COLUMN IF NOT EXISTS is_locked BOOLEAN DEFAULT false;

-- Add is_locked to test_submissions (no modification after grading)
ALTER TABLE test_submissions ADD COLUMN IF NOT EXISTS is_locked BOOLEAN DEFAULT false;

-- Add version tracking for test papers
ALTER TABLE test_papers ADD COLUMN IF NOT EXISTS version INTEGER DEFAULT 1;
ALTER TABLE test_papers ADD COLUMN IF NOT EXISTS test_type TEXT DEFAULT 'hometest';

UPDATE test_papers
SET test_type = 'hometest'
WHERE test_type IS NULL;

ALTER TABLE test_papers ALTER COLUMN test_type SET NOT NULL;
ALTER TABLE test_papers ALTER COLUMN test_type SET DEFAULT 'hometest';

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'test_papers_test_type_check'
    ) THEN
        ALTER TABLE test_papers
            ADD CONSTRAINT test_papers_test_type_check
            CHECK (test_type IN ('hometest', 'tuition'));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_test_papers_test_type ON test_papers(test_type);

-- ============================================
-- 3. PAYMENT ENFORCEMENT
-- ============================================

-- Add payment enforcement fields
ALTER TABLE payments ADD COLUMN IF NOT EXISTS grace_period_days INTEGER DEFAULT 7;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS is_overdue BOOLEAN DEFAULT false;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS overdue_at TIMESTAMPTZ;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS reminder_sent_at TIMESTAMPTZ;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS waived_by UUID REFERENCES profiles(id);
ALTER TABLE payments ADD COLUMN IF NOT EXISTS waived_at TIMESTAMPTZ;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS waived_reason TEXT;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS payment_method TEXT DEFAULT 'cash';
ALTER TABLE payments ADD COLUMN IF NOT EXISTS transaction_id TEXT;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS paid_by UUID REFERENCES profiles(id);
ALTER TABLE payments ADD COLUMN IF NOT EXISTS reference_id TEXT;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS verified_by UUID REFERENCES profiles(id);
ALTER TABLE payments ADD COLUMN IF NOT EXISTS verified_at TIMESTAMPTZ;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS notes TEXT;

-- Student account lock status (for payment defaults)
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS is_payment_locked BOOLEAN DEFAULT false;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS payment_locked_at TIMESTAMPTZ;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS payment_lock_reason TEXT;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS father_name TEXT;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS father_phone TEXT;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS mother_name TEXT;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS mother_phone TEXT;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS address TEXT;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS date_of_birth DATE;

-- ============================================
-- 4. PARENT VISIBILITY LAYER
-- ============================================

-- Parent-student relationships
CREATE TABLE IF NOT EXISTS parent_student (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    parent_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    relationship TEXT DEFAULT 'parent', -- parent, guardian, etc.
    is_primary BOOLEAN DEFAULT false,
    can_receive_notifications BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    UNIQUE(parent_id, student_id)
);

CREATE INDEX IF NOT EXISTS idx_parent_student_parent ON parent_student(parent_id);
CREATE INDEX IF NOT EXISTS idx_parent_student_student ON parent_student(student_id);

-- Add 'parent' to user_role enum (if not exists)
DO $$ 
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_enum WHERE enumlabel = 'parent' AND enumtypid = 'user_role'::regtype) THEN
        ALTER TYPE user_role ADD VALUE 'parent';
    END IF;
END $$;

-- ============================================
-- 5. CHAT DISCIPLINE
-- ============================================

-- Add chat constraints
ALTER TABLE messages ADD COLUMN IF NOT EXISTS batch_id UUID REFERENCES batches(id) ON DELETE CASCADE;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS is_muted BOOLEAN DEFAULT false;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS muted_by UUID REFERENCES profiles(id);
ALTER TABLE messages ADD COLUMN IF NOT EXISTS muted_at TIMESTAMPTZ;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS is_flagged BOOLEAN DEFAULT false;
ALTER TABLE messages ADD COLUMN IF NOT EXISTS flagged_reason TEXT;

-- Chat windows (time-based restrictions)
CREATE TABLE IF NOT EXISTS chat_windows (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    batch_id UUID REFERENCES batches(id) ON DELETE CASCADE,
    day_of_week INTEGER CHECK (day_of_week >= 0 AND day_of_week <= 6), -- 0=Sunday
    start_time TIME NOT NULL DEFAULT '08:00',
    end_time TIME NOT NULL DEFAULT '20:00',
    is_active BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- Global chat settings
CREATE TABLE IF NOT EXISTS chat_settings (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    setting_key TEXT UNIQUE NOT NULL,
    setting_value JSONB NOT NULL,
    updated_by UUID REFERENCES profiles(id),
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- Insert default chat settings
INSERT INTO chat_settings (setting_key, setting_value) VALUES
    ('global_chat_enabled', 'true'),
    ('allow_file_attachments', 'true'),
    ('max_message_length', '2000'),
    ('students_can_initiate_chat', 'true'),
    ('chat_start_time', '"08:00"'),
    ('chat_end_time', '"20:00"')
ON CONFLICT (setting_key) DO NOTHING;

-- ============================================
-- 6. FILE GOVERNANCE
-- ============================================

-- File upload tracking
CREATE TABLE IF NOT EXISTS file_uploads (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    uploaded_by UUID NOT NULL REFERENCES profiles(id),
    bucket_name TEXT NOT NULL,
    file_path TEXT NOT NULL,
    file_name TEXT NOT NULL,
    file_size INTEGER NOT NULL, -- in bytes
    mime_type TEXT,
    entity_type TEXT, -- 'homework', 'test_paper', 'submission', 'chat', 'avatar'
    entity_id UUID,
    is_deleted BOOLEAN DEFAULT false,
    deleted_at TIMESTAMPTZ,
    deleted_by UUID REFERENCES profiles(id),
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_file_uploads_user ON file_uploads(uploaded_by);
CREATE INDEX IF NOT EXISTS idx_file_uploads_entity ON file_uploads(entity_type, entity_id);
CREATE INDEX IF NOT EXISTS idx_file_uploads_bucket ON file_uploads(bucket_name);

-- File limits configuration
CREATE TABLE IF NOT EXISTS file_limits (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    entity_type TEXT UNIQUE NOT NULL,
    max_file_size_mb INTEGER NOT NULL DEFAULT 10,
    max_files_per_entity INTEGER NOT NULL DEFAULT 5,
    allowed_extensions TEXT[] DEFAULT ARRAY['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png'],
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- Insert default file limits
INSERT INTO file_limits (entity_type, max_file_size_mb, max_files_per_entity, allowed_extensions) VALUES
    ('homework', 10, 1, ARRAY['pdf', 'doc', 'docx']),
    ('homework_submission', 10, 3, ARRAY['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png']),
    ('test_paper', 20, 1, ARRAY['pdf']),
    ('test_submission', 15, 5, ARRAY['pdf', 'jpg', 'jpeg', 'png']),
    ('chat_attachment', 5, 1, ARRAY['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx']),
    ('avatar', 2, 1, ARRAY['jpg', 'jpeg', 'png', 'webp'])
ON CONFLICT (entity_type) DO NOTHING;

-- ============================================
-- 7. ADMIN ANALYTICS
-- ============================================

-- Daily analytics snapshots
CREATE TABLE IF NOT EXISTS analytics_daily (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    date DATE UNIQUE NOT NULL DEFAULT CURRENT_DATE,
    total_students INTEGER DEFAULT 0,
    active_students INTEGER DEFAULT 0,
    total_tutors INTEGER DEFAULT 0,
    active_tutors INTEGER DEFAULT 0,
    total_batches INTEGER DEFAULT 0,
    active_batches INTEGER DEFAULT 0,
    attendance_rate DECIMAL(5,2) DEFAULT 0,
    payments_collected INTEGER DEFAULT 0, -- in paise
    payments_pending INTEGER DEFAULT 0,
    new_enrollments INTEGER DEFAULT 0,
    homework_submitted INTEGER DEFAULT 0,
    tests_taken INTEGER DEFAULT 0,
    messages_sent INTEGER DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_analytics_daily_date ON analytics_daily(date DESC);

-- Export jobs tracking
CREATE TABLE IF NOT EXISTS export_jobs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    export_type TEXT NOT NULL, -- 'students', 'attendance', 'payments', 'marks'
    status TEXT DEFAULT 'pending', -- 'pending', 'processing', 'completed', 'failed'
    filters JSONB DEFAULT '{}',
    file_url TEXT,
    file_name TEXT,
    record_count INTEGER,
    requested_by UUID NOT NULL REFERENCES profiles(id),
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    error_message TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_export_jobs_user ON export_jobs(requested_by);
CREATE INDEX IF NOT EXISTS idx_export_jobs_status ON export_jobs(status);

-- ============================================
-- 8. SUSPENSION & ACCESS CONTROL
-- ============================================

-- Add suspension fields to profiles
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS is_suspended BOOLEAN DEFAULT false;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS suspended_by UUID REFERENCES profiles(id);
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS suspension_reason TEXT;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS suspension_ends_at TIMESTAMPTZ;

-- Access logs for audit
CREATE TABLE IF NOT EXISTS access_logs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES profiles(id),
    action TEXT NOT NULL, -- 'login', 'logout', 'failed_login', 'password_change', etc.
    ip_address TEXT,
    user_agent TEXT,
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_access_logs_user ON access_logs(user_id);
CREATE INDEX IF NOT EXISTS idx_access_logs_action ON access_logs(action);
CREATE INDEX IF NOT EXISTS idx_access_logs_created ON access_logs(created_at DESC);

-- ============================================
-- 9. TRIGGERS FOR AUDIT LOGGING
-- ============================================

-- Trigger function for attendance history
CREATE OR REPLACE FUNCTION log_attendance_change()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.status != NEW.status THEN
        INSERT INTO attendance_history (
            attendance_id, student_id, batch_id, date, 
            status, old_status, changed_by, changed_at
        ) VALUES (
            NEW.id, NEW.student_id, NEW.batch_id, NEW.date,
            NEW.status, OLD.status, COALESCE(auth.uid(), NEW.marked_by), NOW()
        );
    ELSIF TG_OP = 'INSERT' THEN
        INSERT INTO attendance_history (
            attendance_id, student_id, batch_id, date,
            status, old_status, changed_by, changed_at
        ) VALUES (
            NEW.id, NEW.student_id, NEW.batch_id, NEW.date,
            NEW.status, NULL, COALESCE(auth.uid(), NEW.marked_by), NOW()
        );
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS attendance_audit_trigger ON attendance;
CREATE TRIGGER attendance_audit_trigger
    AFTER INSERT OR UPDATE ON attendance
    FOR EACH ROW EXECUTE FUNCTION log_attendance_change();

-- Trigger function for marks history
CREATE OR REPLACE FUNCTION log_marks_change()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND (OLD.score != NEW.score OR OLD.remarks IS DISTINCT FROM NEW.remarks) THEN
        INSERT INTO marks_history (
            marks_id, exam_id, student_id,
            old_score, new_score, old_remarks, new_remarks,
            changed_by, changed_at
        ) VALUES (
            NEW.id, NEW.exam_id, NEW.student_id,
            OLD.score, NEW.score, OLD.remarks, NEW.remarks,
            COALESCE(auth.uid(), NEW.graded_by), NOW()
        );
    ELSIF TG_OP = 'INSERT' THEN
        INSERT INTO marks_history (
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
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS marks_audit_trigger ON marks;
CREATE TRIGGER marks_audit_trigger
    AFTER INSERT OR UPDATE ON marks
    FOR EACH ROW EXECUTE FUNCTION log_marks_change();

-- Trigger function for payment events
CREATE OR REPLACE FUNCTION log_payment_event()
RETURNS TRIGGER AS $$
DECLARE
    event_type_val TEXT;
BEGIN
    IF TG_OP = 'INSERT' THEN
        event_type_val := 'created';
    ELSIF TG_OP = 'UPDATE' AND OLD.status != NEW.status THEN
        event_type_val := NEW.status::TEXT;
    ELSE
        RETURN NEW;
    END IF;
    
    INSERT INTO payment_events (
        payment_id, event_type, old_status, new_status,
        amount_change, created_by, created_at
    ) VALUES (
        NEW.id, event_type_val, OLD.status, NEW.status,
        CASE WHEN TG_OP = 'INSERT' THEN NEW.amount ELSE 0 END,
        auth.uid(), NOW()
    );
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS payment_event_trigger ON payments;
CREATE TRIGGER payment_event_trigger
    AFTER INSERT OR UPDATE ON payments
    FOR EACH ROW EXECUTE FUNCTION log_payment_event();

-- Trigger for auto-locking homework submissions after grading
CREATE OR REPLACE FUNCTION lock_submission_after_grading()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.grade IS NOT NULL AND OLD.grade IS NULL THEN
        NEW.is_locked := true;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS homework_submission_lock_trigger ON homework_submissions;
CREATE TRIGGER homework_submission_lock_trigger
    BEFORE UPDATE ON homework_submissions
    FOR EACH ROW EXECUTE FUNCTION lock_submission_after_grading();

-- Same for test submissions
DROP TRIGGER IF EXISTS test_submission_lock_trigger ON test_submissions;
CREATE TRIGGER test_submission_lock_trigger
    BEFORE UPDATE ON test_submissions
    FOR EACH ROW EXECUTE FUNCTION lock_submission_after_grading();

-- Trigger function for chat message discipline
CREATE OR REPLACE FUNCTION enforce_chat_discipline()
RETURNS TRIGGER AS $$
BEGIN
    -- Skip check for admins
    IF EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin') THEN
        RETURN NEW;
    END IF;

    -- Enforce time window
    IF NOT public.is_chat_allowed() THEN
        RAISE EXCEPTION 'Chat is currently disabled or outside allowed hours.';
    END IF;

    -- Enforce suspension & payment checks
    IF EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND (is_suspended = true OR is_payment_locked = true)) THEN
        RAISE EXCEPTION 'Your account is restricted from sending messages.';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS chat_discipline_trigger ON messages;
CREATE TRIGGER chat_discipline_trigger
    BEFORE INSERT ON messages
    FOR EACH ROW EXECUTE FUNCTION enforce_chat_discipline();

-- ============================================
-- 10. RLS POLICIES FOR NEW TABLES
-- ============================================

-- Enable RLS
ALTER TABLE attendance_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE marks_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE parent_student ENABLE ROW LEVEL SECURITY;
ALTER TABLE chat_windows ENABLE ROW LEVEL SECURITY;
ALTER TABLE chat_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE file_uploads ENABLE ROW LEVEL SECURITY;
ALTER TABLE file_limits ENABLE ROW LEVEL SECURITY;
ALTER TABLE analytics_daily ENABLE ROW LEVEL SECURITY;
ALTER TABLE export_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE access_logs ENABLE ROW LEVEL SECURITY;

-- Attendance History Policies
CREATE POLICY "Admins can view all attendance history" ON attendance_history
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

CREATE POLICY "Tutors can view attendance history" ON attendance_history
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'tutor')
    );

-- Marks History Policies
CREATE POLICY "Admins can view all marks history" ON marks_history
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

CREATE POLICY "Tutors can view marks history" ON marks_history
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'tutor')
    );

CREATE POLICY "Students can view own marks history" ON marks_history
    FOR SELECT USING (student_id = auth.uid());

-- Payment Events Policies
CREATE POLICY "Admins can view all payment events" ON payment_events
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

CREATE POLICY "Students can view own payment events" ON payment_events
    FOR SELECT USING (
        EXISTS (
            SELECT 1 FROM payments p 
            WHERE p.id = payment_events.payment_id 
            AND p.student_id = auth.uid()
        )
    );

-- Parent-Student Policies
CREATE POLICY "Parents can view their linked students" ON parent_student
    FOR SELECT USING (parent_id = auth.uid());

CREATE POLICY "Admins can manage parent-student links" ON parent_student
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

-- Parent Visibility Policies (add to existing tables)
CREATE POLICY "Parents can view linked student attendance" ON attendance
    FOR SELECT USING (
        EXISTS (
            SELECT 1 FROM parent_student ps 
            WHERE ps.parent_id = auth.uid() 
            AND ps.student_id = attendance.student_id
        )
    );

CREATE POLICY "Parents can view linked student marks" ON marks
    FOR SELECT USING (
        EXISTS (
            SELECT 1 FROM parent_student ps 
            WHERE ps.parent_id = auth.uid() 
            AND ps.student_id = marks.student_id
        )
    );

CREATE POLICY "Parents can view linked student payments" ON payments
    FOR SELECT USING (
        EXISTS (
            SELECT 1 FROM parent_student ps 
            WHERE ps.parent_id = auth.uid() 
            AND ps.student_id = payments.student_id
        )
    );

-- Chat Settings Policies
CREATE POLICY "Anyone can view chat settings" ON chat_settings
    FOR SELECT USING (true);

CREATE POLICY "Admins can manage chat settings" ON chat_settings
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

-- Chat Windows Policies
CREATE POLICY "Anyone can view chat windows" ON chat_windows
    FOR SELECT USING (true);

CREATE POLICY "Admins can manage chat windows" ON chat_windows
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

-- File Uploads Policies
CREATE POLICY "Users can view own uploads" ON file_uploads
    FOR SELECT USING (uploaded_by = auth.uid());

CREATE POLICY "Admins can view all uploads" ON file_uploads
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

CREATE POLICY "Users can insert own uploads" ON file_uploads
    FOR INSERT WITH CHECK (uploaded_by = auth.uid());

-- File Limits Policies
CREATE POLICY "Anyone can view file limits" ON file_limits
    FOR SELECT USING (true);

CREATE POLICY "Admins can manage file limits" ON file_limits
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

-- Analytics Policies
CREATE POLICY "Admins can view analytics" ON analytics_daily
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

CREATE POLICY "Admins can manage analytics" ON analytics_daily
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

-- Export Jobs Policies
CREATE POLICY "Users can view own export jobs" ON export_jobs
    FOR SELECT USING (requested_by = auth.uid());

CREATE POLICY "Admins can view all export jobs" ON export_jobs
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

CREATE POLICY "Admins can create export jobs" ON export_jobs
    FOR INSERT WITH CHECK (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

-- Access Logs Policies
CREATE POLICY "Users can view own access logs" ON access_logs
    FOR SELECT USING (user_id = auth.uid());

CREATE POLICY "Admins can view all access logs" ON access_logs
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
    );

-- ============================================
-- 11. HELPER VIEWS
-- ============================================

-- View for overdue payments
CREATE OR REPLACE VIEW overdue_payments AS
SELECT 
    p.*,
    pr.full_name as student_name,
    pr.email as student_email,
    pr.phone as student_phone,
    CURRENT_DATE - p.due_date as days_overdue
FROM payments p
JOIN profiles pr ON p.student_id = pr.id
WHERE p.status = 'pending' 
AND p.due_date < CURRENT_DATE
AND p.due_date + COALESCE(p.grace_period_days, 7) < CURRENT_DATE;

-- View for student payment summary
CREATE OR REPLACE VIEW student_payment_summary AS
SELECT 
    pr.id as student_id,
    pr.full_name,
    pr.email,
    COUNT(CASE WHEN p.status = 'pending' THEN 1 END) as pending_count,
    COUNT(CASE WHEN p.status = 'completed' THEN 1 END) as completed_count,
    COALESCE(SUM(CASE WHEN p.status = 'pending' THEN p.amount ELSE 0 END), 0) as pending_amount,
    COALESCE(SUM(CASE WHEN p.status = 'completed' THEN p.amount ELSE 0 END), 0) as paid_amount,
    MAX(CASE WHEN p.status = 'completed' THEN p.paid_at END) as last_payment_date
FROM profiles pr
LEFT JOIN payments p ON pr.id = p.student_id
WHERE pr.role = 'student'
GROUP BY pr.id, pr.full_name, pr.email;

-- View for batch attendance summary
CREATE OR REPLACE VIEW batch_attendance_summary AS
SELECT 
    b.id as batch_id,
    b.name as batch_name,
    a.date,
    COUNT(*) as total_students,
    COUNT(CASE WHEN a.status = 'present' THEN 1 END) as present_count,
    COUNT(CASE WHEN a.status = 'absent' THEN 1 END) as absent_count,
    COUNT(CASE WHEN a.status = 'late' THEN 1 END) as late_count,
    ROUND(
        COUNT(CASE WHEN a.status = 'present' THEN 1 END)::DECIMAL / 
        NULLIF(COUNT(*), 0) * 100, 2
    ) as attendance_rate
FROM batches b
JOIN attendance a ON b.id = a.batch_id
GROUP BY b.id, b.name, a.date;

-- ============================================
-- 12. FUNCTIONS FOR BUSINESS LOGIC
-- ============================================

-- Function to check if chat is within allowed time window
CREATE OR REPLACE FUNCTION is_chat_allowed()
RETURNS BOOLEAN AS $$
DECLARE
    start_time TIME;
    end_time TIME;
    current_time_val TIME;
    chat_enabled BOOLEAN;
BEGIN
    SELECT (setting_value)::BOOLEAN INTO chat_enabled
    FROM chat_settings WHERE setting_key = 'global_chat_enabled';
    
    IF NOT COALESCE(chat_enabled, true) THEN
        RETURN false;
    END IF;
    
    SELECT (setting_value #>> '{}')::TIME INTO start_time
    FROM chat_settings WHERE setting_key = 'chat_start_time';
    
    SELECT (setting_value #>> '{}')::TIME INTO end_time
    FROM chat_settings WHERE setting_key = 'chat_end_time';
    
    current_time_val := CURRENT_TIME;
    
    RETURN current_time_val >= COALESCE(start_time, '08:00'::TIME) 
       AND current_time_val <= COALESCE(end_time, '20:00'::TIME);
END;
$$ LANGUAGE plpgsql;

-- Function to check if user has payment dues
CREATE OR REPLACE FUNCTION has_payment_dues(user_id UUID)
RETURNS BOOLEAN AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM payments 
        WHERE student_id = user_id 
        AND status = 'pending'
        AND due_date < CURRENT_DATE
        AND due_date + COALESCE(grace_period_days, 7) < CURRENT_DATE
    );
END;
$$ LANGUAGE plpgsql;

-- Function to get user's overdue amount
CREATE OR REPLACE FUNCTION get_overdue_amount(user_id UUID)
RETURNS INTEGER AS $$
DECLARE
    total INTEGER;
BEGIN
    SELECT COALESCE(SUM(amount), 0) INTO total
    FROM payments 
    WHERE student_id = user_id 
    AND status = 'pending'
    AND due_date < CURRENT_DATE
    AND due_date + COALESCE(grace_period_days, 7) < CURRENT_DATE;
    
    RETURN total;
END;
$$ LANGUAGE plpgsql;

-- Function to update daily analytics
CREATE OR REPLACE FUNCTION update_daily_analytics()
RETURNS void AS $$
BEGIN
    INSERT INTO analytics_daily (
        date,
        total_students,
        active_students,
        total_tutors,
        active_tutors,
        total_batches,
        active_batches,
        attendance_rate,
        payments_collected,
        payments_pending,
        new_enrollments,
        homework_submitted,
        tests_taken,
        messages_sent
    )
    SELECT 
        CURRENT_DATE,
        (SELECT COUNT(*) FROM profiles WHERE role = 'student'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'student' AND is_active = true),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor'),
        (SELECT COUNT(*) FROM profiles WHERE role = 'tutor' AND is_active = true),
        (SELECT COUNT(*) FROM batches),
        (SELECT COUNT(*) FROM batches WHERE is_active = true),
        (SELECT ROUND(AVG(CASE WHEN status = 'present' THEN 100 ELSE 0 END), 2) 
         FROM attendance WHERE date = CURRENT_DATE),
        (SELECT COALESCE(SUM(amount), 0) FROM payments 
         WHERE status = 'completed' AND DATE(paid_at) = CURRENT_DATE),
        (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE status = 'pending'),
        (SELECT COUNT(*) FROM enrollments WHERE DATE(enrolled_at) = CURRENT_DATE),
        (SELECT COUNT(*) FROM homework_submissions WHERE DATE(submitted_at) = CURRENT_DATE),
        (SELECT COUNT(*) FROM test_submissions WHERE DATE(submitted_at) = CURRENT_DATE),
        (SELECT COUNT(*) FROM messages WHERE DATE(created_at) = CURRENT_DATE)
    ON CONFLICT (date) DO UPDATE SET
        total_students = EXCLUDED.total_students,
        active_students = EXCLUDED.active_students,
        total_tutors = EXCLUDED.total_tutors,
        active_tutors = EXCLUDED.active_tutors,
        total_batches = EXCLUDED.total_batches,
        active_batches = EXCLUDED.active_batches,
        attendance_rate = EXCLUDED.attendance_rate,
        payments_collected = EXCLUDED.payments_collected,
        payments_pending = EXCLUDED.payments_pending,
        new_enrollments = EXCLUDED.new_enrollments,
        homework_submitted = EXCLUDED.homework_submitted,
        tests_taken = EXCLUDED.tests_taken,
        messages_sent = EXCLUDED.messages_sent;
END;
$$ LANGUAGE plpgsql;

-- ============================================
-- TUITION TIMINGS TABLE (Daily Morning & Evening Sessions)
-- ============================================
CREATE TABLE IF NOT EXISTS public.tuition_timings (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    batch_id UUID REFERENCES public.batches(id) ON DELETE CASCADE,
    date DATE NOT NULL,
    morning_start_time TEXT,
    morning_end_time TEXT,
    morning_active BOOLEAN DEFAULT true NOT NULL,
    morning_notes TEXT,
    evening_start_time TEXT,
    evening_end_time TEXT,
    evening_active BOOLEAN DEFAULT true NOT NULL,
    evening_notes TEXT,
    is_holiday BOOLEAN DEFAULT false NOT NULL,
    holiday_reason TEXT,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    
    CONSTRAINT check_morning_start_time CHECK (morning_start_time IS NULL OR morning_start_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_morning_end_time CHECK (morning_end_time IS NULL OR morning_end_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_evening_start_time CHECK (evening_start_time IS NULL OR evening_start_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_evening_end_time CHECK (evening_end_time IS NULL OR evening_end_time ~ '^[0-2][0-9]:[0-5][0-9]$')
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_tuition_timings_batch_date_unique 
    ON public.tuition_timings(batch_id, date) 
    WHERE batch_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_tuition_timings_general_date_unique 
    ON public.tuition_timings(date) 
    WHERE batch_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_tuition_timings_date ON public.tuition_timings(date);
CREATE INDEX IF NOT EXISTS idx_tuition_timings_batch ON public.tuition_timings(batch_id);

ALTER TABLE public.tuition_timings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authenticated users can view tuition timings" ON public.tuition_timings;
CREATE POLICY "Authenticated users can view tuition timings" ON public.tuition_timings
    FOR SELECT USING (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Admins can manage all tuition timings" ON public.tuition_timings;
CREATE POLICY "Admins can manage all tuition timings" ON public.tuition_timings
    FOR ALL USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

DROP POLICY IF EXISTS "Tutors can manage tuition timings" ON public.tuition_timings;
CREATE POLICY "Tutors can manage tuition timings" ON public.tuition_timings
    FOR ALL USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

CREATE OR REPLACE FUNCTION public.handle_tuition_timings_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_tuition_timings_updated_at ON public.tuition_timings;
CREATE TRIGGER trg_tuition_timings_updated_at
    BEFORE UPDATE ON public.tuition_timings
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_tuition_timings_updated_at();

-- ============================================
-- MIGRATION COMPLETE
-- ============================================
-- Run this file in Supabase SQL Editor to apply all changes
-- Make sure to backup your database before running in production


