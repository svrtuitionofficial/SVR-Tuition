-- =====================================================
-- SVR Tuition - Seed Data Script
-- =====================================================
-- This script creates initial seed data for development
-- =====================================================

-- 1. SAMPLE BATCHES
INSERT INTO batches (name, subject, grade, schedule, fee_amount, is_active) VALUES
('Class 10 Mathematics', 'Mathematics', 10, '{"days": ["monday", "wednesday", "friday"], "time": "4:00 PM - 5:30 PM"}', 250000, true),
('Class 10 Science', 'Science', 10, '{"days": ["tuesday", "thursday", "saturday"], "time": "4:00 PM - 5:30 PM"}', 250000, true),
('Class 12 Physics', 'Physics', 12, '{"days": ["monday", "wednesday", "friday"], "time": "6:00 PM - 7:30 PM"}', 300000, true),
('Class 12 Chemistry', 'Chemistry', 12, '{"days": ["tuesday", "thursday", "saturday"], "time": "6:00 PM - 7:30 PM"}', 300000, true),
('Class 12 Mathematics', 'Mathematics', 12, '{"days": ["monday", "wednesday", "friday"], "time": "5:00 PM - 6:30 PM"}', 300000, true),
('Class 8 Foundation', 'All Subjects', 8, '{"days": ["monday", "tuesday", "wednesday", "thursday", "friday"], "time": "3:00 PM - 4:30 PM"}', 200000, true)
ON CONFLICT DO NOTHING;

-- 2. SAMPLE TEST PAPERS
INSERT INTO test_papers (batch_id, title, file_url, is_locked, uploaded_by)
SELECT 
  b.id,
  'Unit Test 1 - Quadratic Equations',
  'test-papers/math-unit-1.pdf',
  false,
  (SELECT id FROM profiles WHERE role = 'tutor' LIMIT 1)
FROM batches b WHERE b.name = 'Class 10 Mathematics'
LIMIT 1;

INSERT INTO test_papers (batch_id, title, file_url, is_locked, uploaded_by)
SELECT 
  b.id,
  'Monthly Test - Mechanics',
  'test-papers/physics-monthly-1.pdf',
  false,
  (SELECT id FROM profiles WHERE role = 'tutor' LIMIT 1)
FROM batches b WHERE b.name = 'Class 12 Physics'
LIMIT 1;

-- 3. SAMPLE EXAMS
INSERT INTO exams (batch_id, name, exam_date, total_marks)
SELECT 
  b.id,
  'Mid-Term Examination',
  CURRENT_DATE + INTERVAL '30 days',
  100
FROM batches b WHERE b.name = 'Class 10 Mathematics'
LIMIT 1;

INSERT INTO exams (batch_id, name, exam_date, total_marks)
SELECT 
  b.id,
  'Quarterly Assessment',
  CURRENT_DATE + INTERVAL '45 days',
  100
FROM batches b WHERE b.name = 'Class 12 Physics'
LIMIT 1;

-- 4. CHAT SETTINGS (Already inserted by migration, but ensuring values)
INSERT INTO chat_settings (setting_key, setting_value) VALUES
    ('global_chat_enabled', 'true'),
    ('allow_file_attachments', 'true'),
    ('max_message_length', '2000'),
    ('students_can_initiate_chat', 'true'),
    ('chat_start_time', '"09:00"'),
    ('chat_end_time', '"21:00"')
ON CONFLICT (setting_key) DO UPDATE SET setting_value = EXCLUDED.setting_value;

-- 5. FILE LIMITS (Already inserted by migration, but ensuring values)
INSERT INTO file_limits (entity_type, max_file_size_mb, max_files_per_entity, allowed_extensions) VALUES
    ('homework', 10, 1, ARRAY['pdf', 'doc', 'docx']),
    ('homework_submission', 10, 3, ARRAY['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png']),
    ('test_paper', 20, 1, ARRAY['pdf']),
    ('test_submission', 15, 5, ARRAY['pdf', 'jpg', 'jpeg', 'png']),
    ('chat_attachment', 5, 1, ARRAY['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx']),
    ('avatar', 2, 1, ARRAY['jpg', 'jpeg', 'png', 'webp'])
ON CONFLICT (entity_type) DO NOTHING;

-- 6. INITIAL ANALYTICS RECORD
INSERT INTO analytics_daily (
  date, 
  active_students, 
  active_tutors, 
  attendance_rate, 
  payments_collected, 
  new_enrollments, 
  homework_submitted, 
  messages_sent
) VALUES (
  CURRENT_DATE,
  0,
  0,
  0,
  0,
  0,
  0,
  0
) ON CONFLICT (date) DO NOTHING;
