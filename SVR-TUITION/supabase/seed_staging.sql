-- =====================================================
-- SVR Tuition - Staging Synthetic Seed Script
-- =====================================================
-- Run ONLY against a dedicated staging Supabase database
-- (never production). Aligned with schema.sql + migrations.
-- Contains strictly synthetic data and synthetic UPI config.
-- =====================================================

-- 1. SYNTHETIC BATCHES
INSERT INTO batches (name, subject, capacity, schedule, is_active) VALUES
('[STAGING] Class 10 Mathematics', 'Mathematics', 30, '{"days": ["monday", "wednesday", "friday"], "time": "16:00-17:30"}', true),
('[STAGING] Class 10 Science', 'Science', 30, '{"days": ["tuesday", "thursday", "saturday"], "time": "16:00-17:30"}', true),
('[STAGING] Class 12 Physics', 'Physics', 25, '{"days": ["monday", "wednesday", "friday"], "time": "18:00-19:30"}', true)
ON CONFLICT DO NOTHING;

-- 2. STAGING SETTINGS (Synthetic UPI VPA - never production merchant ID)
INSERT INTO chat_settings (setting_key, setting_value) VALUES
    ('global_chat_enabled', 'true'),
    ('allow_file_attachments', 'true'),
    ('max_message_length', '2000'),
    ('students_can_initiate_chat', 'true'),
    ('chat_start_time', '"09:00"'),
    ('chat_end_time', '"21:00"'),
    ('payment_upi_config', '{"accounts":[{"id":"staging-upi","label":"Staging Test UPI (Sandboxed)","upiId":"staging-test@upi","phone":"0000000000","merchantName":"SVR Tuition (Staging)","isDefault":true}]}')
ON CONFLICT (setting_key) DO UPDATE SET setting_value = EXCLUDED.setting_value;

-- 3. FILE LIMITS
INSERT INTO file_limits (entity_type, max_file_size_mb, max_files_per_entity, allowed_extensions) VALUES
    ('homework', 10, 1, ARRAY['pdf', 'doc', 'docx']),
    ('homework_submission', 10, 3, ARRAY['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png']),
    ('test_paper', 20, 1, ARRAY['pdf']),
    ('test_submission', 15, 5, ARRAY['pdf', 'jpg', 'jpeg', 'png']),
    ('chat_attachment', 5, 1, ARRAY['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx']),
    ('avatar', 2, 1, ARRAY['jpg', 'jpeg', 'png', 'webp'])
ON CONFLICT (entity_type) DO NOTHING;

-- 4. SYNTHETIC ANALYTICS ROW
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
