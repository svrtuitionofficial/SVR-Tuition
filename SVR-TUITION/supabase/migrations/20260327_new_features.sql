-- SVR Tuition Database Schema Fixes and New Tables
-- Run this migration to add missing tables for new features

-- ============================================
-- 1. Live Classes (Video Conferencing)
-- ============================================

CREATE TABLE IF NOT EXISTS live_classes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
  tutor_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  room_name TEXT NOT NULL UNIQUE,
  started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  ended_at TIMESTAMPTZ,
  status TEXT DEFAULT 'active' CHECK (status IN ('active', 'ended')),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_live_classes_batch ON live_classes(batch_id);
CREATE INDEX IF NOT EXISTS idx_live_classes_status ON live_classes(status);
CREATE INDEX IF NOT EXISTS idx_live_classes_tutor ON live_classes(tutor_id);

-- Live class attendance tracking
CREATE TABLE IF NOT EXISTS live_class_attendance (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  live_class_id UUID NOT NULL REFERENCES live_classes(id) ON DELETE CASCADE,
  student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  left_at TIMESTAMPTZ,
  UNIQUE(live_class_id, student_id, joined_at)
);

CREATE INDEX IF NOT EXISTS idx_live_attendance_class ON live_class_attendance(live_class_id);
CREATE INDEX IF NOT EXISTS idx_live_attendance_student ON live_class_attendance(student_id);

-- ============================================
-- 2. Files & Secure Access
-- ============================================

CREATE TABLE IF NOT EXISTS files (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  type TEXT, -- mime type
  category TEXT CHECK (category IN ('test_paper', 'question_paper', 'answer_script', 'homework', 'material', 'certificate', 'other')),
  drive_file_id TEXT, -- Google Drive file ID
  url TEXT, -- Alternative URL if not using Drive
  batch_id UUID REFERENCES batches(id) ON DELETE SET NULL,
  uploaded_by UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  visibility TEXT DEFAULT 'restricted' CHECK (visibility IN ('public', 'restricted', 'private')),
  metadata JSONB DEFAULT '{}',
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_files_batch ON files(batch_id);
CREATE INDEX IF NOT EXISTS idx_files_category ON files(category);
CREATE INDEX IF NOT EXISTS idx_files_uploaded_by ON files(uploaded_by);

-- File access logging for security auditing
CREATE TABLE IF NOT EXISTS file_access_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  file_id UUID NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  action TEXT NOT NULL CHECK (action IN ('view', 'download', 'download_denied')),
  ip_address TEXT,
  user_agent TEXT,
  details TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_file_access_file ON file_access_logs(file_id);
CREATE INDEX IF NOT EXISTS idx_file_access_user ON file_access_logs(user_id);
CREATE INDEX IF NOT EXISTS idx_file_access_time ON file_access_logs(created_at);

-- ============================================
-- 3. Push Notifications
-- ============================================

CREATE TABLE IF NOT EXISTS push_subscriptions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE UNIQUE,
  endpoint TEXT NOT NULL,
  p256dh TEXT,
  auth TEXT,
  expires_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_push_subscriptions_user ON push_subscriptions(user_id);

-- Notifications table
CREATE TABLE IF NOT EXISTS notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  sender_id UUID REFERENCES profiles(id) ON DELETE SET NULL,
  sender_name TEXT,
  title TEXT NOT NULL,
  message TEXT NOT NULL,
  type TEXT DEFAULT 'announcement' CHECK (type IN ('announcement', 'homework', 'test', 'payment', 'class', 'system')),
  priority TEXT DEFAULT 'normal' CHECK (priority IN ('low', 'normal', 'high')),
  related_id UUID, -- Can reference homework_id, test_id, etc.
  read BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications(user_id);
CREATE INDEX IF NOT EXISTS idx_notifications_read ON notifications(user_id, read);
CREATE INDEX IF NOT EXISTS idx_notifications_time ON notifications(created_at);

-- ============================================
-- 4. Payments (Enhanced)
-- ============================================

-- Add columns to existing payments table if they don't exist
ALTER TABLE payments ADD COLUMN IF NOT EXISTS paid_by UUID REFERENCES profiles(id);
ALTER TABLE payments ADD COLUMN IF NOT EXISTS payment_method TEXT DEFAULT 'upi';
ALTER TABLE payments ADD COLUMN IF NOT EXISTS reference_id TEXT;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS transaction_id TEXT;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS verified_by UUID REFERENCES profiles(id);
ALTER TABLE payments ADD COLUMN IF NOT EXISTS verified_at TIMESTAMPTZ;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS notes TEXT;

-- Fee status tracking
CREATE TABLE IF NOT EXISTS fee_status (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  month INTEGER NOT NULL CHECK (month >= 1 AND month <= 12),
  year INTEGER NOT NULL,
  paid BOOLEAN DEFAULT FALSE,
  payment_id UUID REFERENCES payments(id),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(student_id, month, year)
);

CREATE INDEX IF NOT EXISTS idx_fee_status_student ON fee_status(student_id);
CREATE INDEX IF NOT EXISTS idx_fee_status_period ON fee_status(year, month);

-- ============================================
-- 5. Admin Actions Log
-- ============================================

CREATE TABLE IF NOT EXISTS admin_actions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  action TEXT NOT NULL,
  target_type TEXT, -- 'payment', 'student', 'batch', etc.
  target_id UUID,
  details JSONB,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_admin_actions_admin ON admin_actions(admin_id);
CREATE INDEX IF NOT EXISTS idx_admin_actions_time ON admin_actions(created_at);

-- ============================================
-- 6. Row Level Security (RLS) Policies
-- ============================================

-- Enable RLS on new tables
ALTER TABLE live_classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE live_class_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE files ENABLE ROW LEVEL SECURITY;
ALTER TABLE file_access_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE push_subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE fee_status ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_actions ENABLE ROW LEVEL SECURITY;

-- Live Classes Policies
CREATE POLICY "Tutors can manage their live classes"
  ON live_classes FOR ALL
  USING (tutor_id = auth.uid())
  WITH CHECK (tutor_id = auth.uid());

CREATE POLICY "Students can view live classes for their batches"
  ON live_classes FOR SELECT
  USING (
    batch_id IN (
      SELECT batch_id FROM batch_students WHERE student_id = auth.uid()
    )
  );

CREATE POLICY "Admins can view all live classes"
  ON live_classes FOR SELECT
  USING (
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
  );

-- Live Class Attendance Policies
CREATE POLICY "Students can log their own attendance"
  ON live_class_attendance FOR INSERT
  WITH CHECK (student_id = auth.uid());

CREATE POLICY "Students can view their own attendance"
  ON live_class_attendance FOR SELECT
  USING (student_id = auth.uid());

CREATE POLICY "Tutors can view attendance for their classes"
  ON live_class_attendance FOR SELECT
  USING (
    live_class_id IN (
      SELECT id FROM live_classes WHERE tutor_id = auth.uid()
    )
  );

-- Files Policies
CREATE POLICY "Tutors and admins can manage files"
  ON files FOR ALL
  USING (
    uploaded_by = auth.uid() OR
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role IN ('admin', 'tutor'))
  );

CREATE POLICY "Students can view files for their batches"
  ON files FOR SELECT
  USING (
    batch_id IN (
      SELECT batch_id FROM batch_students WHERE student_id = auth.uid()
    )
    OR visibility = 'public'
  );

-- Push Subscriptions Policies
CREATE POLICY "Users can manage their own subscriptions"
  ON push_subscriptions FOR ALL
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- Notifications Policies
CREATE POLICY "Users can view their own notifications"
  ON notifications FOR SELECT
  USING (user_id = auth.uid());

CREATE POLICY "Users can update their own notifications"
  ON notifications FOR UPDATE
  USING (user_id = auth.uid());

CREATE POLICY "Tutors and admins can create notifications"
  ON notifications FOR INSERT
  WITH CHECK (
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role IN ('admin', 'tutor'))
  );

-- Fee Status Policies
CREATE POLICY "Students can view their own fee status"
  ON fee_status FOR SELECT
  USING (student_id = auth.uid());

CREATE POLICY "Parents can view their children's fee status"
  ON fee_status FOR SELECT
  USING (
    student_id IN (
      SELECT student_id FROM parent_students WHERE parent_id = auth.uid()
    )
  );

CREATE POLICY "Admins can manage all fee status"
  ON fee_status FOR ALL
  USING (
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
  );

-- Admin Actions Policies
CREATE POLICY "Only admins can view admin actions"
  ON admin_actions FOR SELECT
  USING (
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
  );

CREATE POLICY "Only admins can create admin actions"
  ON admin_actions FOR INSERT
  WITH CHECK (
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'admin')
  );

-- ============================================
-- 7. Update Functions and Triggers
-- ============================================

-- Function to update updated_at timestamp
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ language 'plpgsql';

-- Apply triggers to tables with updated_at
CREATE TRIGGER update_files_updated_at
    BEFORE UPDATE ON files
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_push_subscriptions_updated_at
    BEFORE UPDATE ON push_subscriptions
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_fee_status_updated_at
    BEFORE UPDATE ON fee_status
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at_column();
