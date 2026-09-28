-- 2026-09-30: Hot-path + foreign-key indexes for heavy traffic. Idempotent, re-runnable.
-- Apply via Supabase SQL Editor (as postgres) AFTER the 20260927-20260929 feature migrations and
-- 20260930_attendance_late.sql; then run 20260930_rls_perf.sql.
--
-- Plain CREATE INDEX (not CONCURRENTLY) because the SQL editor wraps the script in one transaction and the
-- tables are small today. On a large table, run the single statement CONCURRENTLY by hand instead.
--
-- Every index goes through pg_temp.svr_index(), which creates it only when the table and all listed columns
-- exist, so a feature migration that has not been applied yet is skipped (reported in the result), never fatal.
-- Nullable FK columns get a partial "WHERE col IS NOT NULL" index: the FK check on the parent row delete
-- ("col = $1") implies NOT NULL, so the planner still uses it, and all-NULL rows cost nothing.
--
-- Already covered, deliberately NOT added (leading column of an existing PK / UNIQUE / composite index):
--   enrollments(student_id, batch_id) UNIQUE        -> RLS "student_id = uid AND batch_id = X" everywhere
--   batch_tutors(batch_id, tutor_id) UNIQUE         -> every "is tutor of batch" EXISTS in RLS / RPCs
--   parent_student(parent_id, student_id) UNIQUE    -> is_parent_of() / parent EXISTS policies
--   attendance(student_id, batch_id, date) UNIQUE   -> save-sheet upsert conflict target
--   marks(exam_id, student_id), homework_submissions(homework_id, student_id),
--   test_submissions(test_paper_id, student_id), quiz_submissions(quiz_id, student_id) UNIQUE -> per-parent lookups
--   notifications (user_id, is_read|read) WHERE unread (schema.sql / 20260830) -> unread badge counts
--   messages (receiver_id, sender_id) WHERE delivered_at IS NULL (20260909) -> delivered_at stamping
--   chat_timers PK (tutor_id, student_id)           -> set_message_expiry() trigger (both OR branches lead tutor_id)
--   doubts(batch_id, status), doubt_replies(doubt_id, created_at), batch_materials(batch_id, created_at DESC),
--   leave_requests(student_id, start_date, end_date) / (status, created_at DESC), report_card_sends(...),
--   revision_quiz_runs UNIQUE(batch_id, student_id, week_start), tuition_timings UNIQUE(batch_id, date)
-- Left alone (owned by a concurrent change): attendance.late_minutes/updated_at/updated_by, attendance_changes
-- (20260930_attendance_late.sql) and class_qr_codes / attendance_checkins (20260929_class_qr.sql).
-- Superseded but NOT dropped (drop only after pg_stat_user_indexes.idx_scan confirms they are unused):
--   idx_messages_receiver, idx_notifications_user(_id), idx_attendance_student(_id), idx_marks_student(_id),
--   idx_payments_student(_id), idx_payments_status.

CREATE OR REPLACE FUNCTION pg_temp.svr_index(
    p_table  text,
    p_name   text,
    p_cols   text,          -- index column list, SQL
    p_need   text[],        -- columns that must exist
    p_where  text DEFAULT NULL,
    p_method text DEFAULT 'btree'
) RETURNS text
LANGUAGE plpgsql AS $fn$
DECLARE
    v_missing text;
BEGIN
    IF to_regclass(format('public.%I', p_table)) IS NULL THEN
        RETURN format('skip %s: table public.%s missing', p_name, p_table);
    END IF;
    SELECT string_agg(t.col, ', ') INTO v_missing
      FROM unnest(p_need) AS t(col)
     WHERE NOT EXISTS (
         SELECT 1 FROM information_schema.columns ic
          WHERE ic.table_schema = 'public' AND ic.table_name = p_table AND ic.column_name = t.col);
    IF v_missing IS NOT NULL THEN
        RETURN format('skip %s: public.%s has no %s', p_name, p_table, v_missing);
    END IF;
    EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON public.%I USING %s (%s)%s',
                   p_name, p_table, p_method, p_cols, COALESCE(' WHERE ' || p_where, ''));
    RETURN 'ok ' || p_name;
END
$fn$;

-- ============================================================================================================
-- 1. HOT READ PATHS (filter columns first, then the ORDER BY column)
-- ============================================================================================================

-- messages -----------------------------------------------------------------------------------------------------
-- Chat thread page: or(and(sender=me,receiver=peer),and(sender=peer,receiver=me)) ORDER BY created_at DESC LIMIT n
-- (Flutter use_chat_thread.dart, web tutor/student chat); also the sender+receiver mark-read / delivered updates.
SELECT pg_temp.svr_index('messages', 'idx_messages_pair_created', 'sender_id, receiver_id, created_at DESC', '{sender_id,receiver_id,created_at}');
-- Inbox / dashboard / notification feed: receiver_id = me ORDER BY created_at DESC LIMIT n.
SELECT pg_temp.svr_index('messages', 'idx_messages_receiver_created', 'receiver_id, created_at DESC', '{receiver_id,created_at}');
-- Unread-chat badge (notification_bell.dart, HeaderNotificationBell) + "mark all read": receiver_id = me AND is_read = false.
SELECT pg_temp.svr_index('messages', 'idx_messages_receiver_unread', 'receiver_id', '{receiver_id,is_read}', 'is_read = false');

-- notifications ------------------------------------------------------------------------------------------------
-- Feed: user_id = me ORDER BY created_at DESC LIMIT 15/30/50 (all apps, /api/notifications/send GET).
SELECT pg_temp.svr_index('notifications', 'idx_notifications_user_created', 'user_id, created_at DESC', '{user_id,created_at}');
-- Leave-request notify dedup: related_id = X AND title = Y LIMIT 1 (/api/leave-requests/[id]/notify).
SELECT pg_temp.svr_index('notifications', 'idx_notifications_related', 'related_id', '{related_id}', 'related_id IS NOT NULL');

-- attendance ---------------------------------------------------------------------------------------------------
-- Student history / parent month view / report card: student_id (= | IN) AND date range ORDER BY date.
SELECT pg_temp.svr_index('attendance', 'idx_attendance_student_date', 'student_id, date DESC', '{student_id,date}');
-- Tutor sheet + dashboard + CSV export: batch_id (= | IN) AND date (= | >= | range).
SELECT pg_temp.svr_index('attendance', 'idx_attendance_batch_date', 'batch_id, date', '{batch_id,date}');

-- marks ----------------------------------------------------------------------------------------------------------
-- Student / parent results + dashboards: student_id (= | IN) ORDER BY created_at DESC [LIMIT n].
SELECT pg_temp.svr_index('marks', 'idx_marks_student_created', 'student_id, created_at DESC', '{student_id,created_at}');
-- Engagement jobs + churn risk: updated_at >= X ORDER BY updated_at DESC (paged with range()).
SELECT pg_temp.svr_index('marks', 'idx_marks_updated_at', 'updated_at DESC', '{updated_at}');

-- payments -------------------------------------------------------------------------------------------------------
-- Student / parent / tutor fee lists: student_id (= | IN) ORDER BY created_at DESC [LIMIT 500 | range].
SELECT pg_temp.svr_index('payments', 'idx_payments_student_created', 'student_id, created_at DESC', '{student_id,created_at}');
-- submit_student_payment() RPC, tutor dashboard, report card: student_id AND month AND year [AND status].
SELECT pg_temp.svr_index('payments', 'idx_payments_student_period', 'student_id, year, month', '{student_id,year,month}');
-- Admin verify queue: status = X ORDER BY created_at DESC LIMIT 100; pending sums; CSV export by status + date.
SELECT pg_temp.svr_index('payments', 'idx_payments_status_created', 'status, created_at DESC', '{status,created_at}');
-- Admin payments screen + sheets sync: SELECT * ORDER BY created_at DESC (no filter).
SELECT pg_temp.svr_index('payments', 'idx_payments_created', 'created_at DESC', '{created_at}');
-- Admin dashboard revenue + finance: status paid AND paid_at in [month start, next month start).
SELECT pg_temp.svr_index('payments', 'idx_payments_paid_at', 'paid_at', '{paid_at}', 'paid_at IS NOT NULL');

-- doubts ---------------------------------------------------------------------------------------------------------
-- Doubt Desk list: ORDER BY created_at DESC LIMIT 200 (RLS narrows rows; walking newest-first stops early).
SELECT pg_temp.svr_index('doubts', 'idx_doubts_created', 'created_at DESC', '{created_at}');
-- Open-doubt queue: tutor dashboard count status = 'open' + open list per batch.
SELECT pg_temp.svr_index('doubts', 'idx_doubts_open_batch', 'batch_id, created_at DESC', '{batch_id,created_at,status}', $w$status = 'open'$w$);

-- files ----------------------------------------------------------------------------------------------------------
-- /api/doubts/[id]/ai attachment lookup: files WHERE drive_file_id = X LIMIT 1 (files grows with every upload).
SELECT pg_temp.svr_index('files', 'idx_files_drive_file_id', 'drive_file_id', '{drive_file_id}', 'drive_file_id IS NOT NULL');

-- test_papers ----------------------------------------------------------------------------------------------------
-- Tutor "My tests" + calendar: uploaded_by = me; RLS "Tutors can view/grade test submissions" and
-- "Tutors manage own batch test papers" (uploaded_by = uid). Also the FK to profiles.
SELECT pg_temp.svr_index('test_papers', 'idx_test_papers_uploaded_by', 'uploaded_by', '{uploaded_by}', 'uploaded_by IS NOT NULL');

-- ============================================================================================================
-- 2. SERVER-SIDE PEOPLE SEARCH (admin screens: name / email / phone ILIKE '%q%' on profiles)
-- ============================================================================================================
-- Trigram GIN so a leading-wildcard ILIKE does not seq-scan profiles. One index per column: PostgREST
-- .or('full_name.ilike.*q*,email.ilike.*q*,phone.ilike.*q*') becomes a BitmapOr over the three.
-- The opclass is looked up in whatever schema pg_trgm actually lives in (extensions on Supabase).
-- Not added: exams name/description ILIKE '%[TP:<id>]%' (tutor delete of a test paper, rare, small table);
-- messages text ILIKE (always narrowed to one conversation by idx_messages_pair_created first).
CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;

DO $$
DECLARE
    v_schema text;
BEGIN
    SELECT n.nspname INTO v_schema
      FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
     WHERE e.extname = 'pg_trgm';
    IF v_schema IS NULL THEN
        RAISE NOTICE 'pg_trgm not installed; skipping trigram indexes';
        RETURN;
    END IF;
    RAISE NOTICE '%', pg_temp.svr_index('profiles', 'idx_profiles_full_name_trgm', format('full_name %I.gin_trgm_ops', v_schema), '{full_name}', NULL, 'gin');
    RAISE NOTICE '%', pg_temp.svr_index('profiles', 'idx_profiles_email_trgm',     format('email %I.gin_trgm_ops', v_schema),     '{email}',     NULL, 'gin');
    RAISE NOTICE '%', pg_temp.svr_index('profiles', 'idx_profiles_phone_trgm',     format('phone %I.gin_trgm_ops', v_schema),     '{phone}',     NULL, 'gin');
END
$$;

-- ============================================================================================================
-- 3. UNINDEXED FOREIGN KEYS (Supabase advisor "unindexed_foreign_keys")
-- ============================================================================================================
-- Without these, deleting a profile / batch / parent row seq-scans every referencing table (once per FK),
-- and ON DELETE CASCADE / SET NULL does the same. Almost all reference profiles(id).

-- core tables (schema.sql)
SELECT pg_temp.svr_index('attendance',           'idx_attendance_marked_by',          'marked_by',   '{marked_by}',   'marked_by IS NOT NULL');   -- FK profiles
SELECT pg_temp.svr_index('test_submissions',     'idx_test_submissions_graded_by',    'graded_by',   '{graded_by}',   'graded_by IS NOT NULL');   -- FK profiles
SELECT pg_temp.svr_index('exams',                'idx_exams_created_by',              'created_by',  '{created_by}',  'created_by IS NOT NULL');  -- FK profiles
SELECT pg_temp.svr_index('marks',                'idx_marks_graded_by',               'graded_by',   '{graded_by}',   'graded_by IS NOT NULL');   -- FK profiles
SELECT pg_temp.svr_index('homework',             'idx_homework_created_by',           'created_by',  '{created_by}',  'created_by IS NOT NULL');  -- FK profiles
SELECT pg_temp.svr_index('homework_submissions', 'idx_homework_submissions_graded_by', 'graded_by',   '{graded_by}',   'graded_by IS NOT NULL');   -- FK profiles
SELECT pg_temp.svr_index('messages',             'idx_messages_muted_by',             'muted_by',    '{muted_by}',    'muted_by IS NOT NULL');    -- FK profiles
SELECT pg_temp.svr_index('payments',             'idx_payments_paid_by',              'paid_by',     '{paid_by}',     'paid_by IS NOT NULL');     -- FK profiles; tutor fee entries (paid_by = uid)
SELECT pg_temp.svr_index('payments',             'idx_payments_verified_by',          'verified_by', '{verified_by}', 'verified_by IS NOT NULL'); -- FK profiles
SELECT pg_temp.svr_index('notifications',        'idx_notifications_sender',          'sender_id',   '{sender_id}',   'sender_id IS NOT NULL');   -- FK profiles ON DELETE SET NULL
SELECT pg_temp.svr_index('tuition_timings',      'idx_tuition_timings_created_by',    'created_by',  '{created_by}',  'created_by IS NOT NULL');  -- FK profiles ON DELETE SET NULL
SELECT pg_temp.svr_index('tuition_timings',      'idx_tuition_timings_updated_by',    'updated_by',  '{updated_by}',  'updated_by IS NOT NULL');  -- FK profiles ON DELETE SET NULL

-- production_migration.sql columns / tables
SELECT pg_temp.svr_index('profiles',             'idx_profiles_suspended_by',         'suspended_by','{suspended_by}','suspended_by IS NOT NULL');-- self FK
SELECT pg_temp.svr_index('test_papers',          'idx_test_papers_locked_by',         'locked_by',   '{locked_by}',   'locked_by IS NOT NULL');   -- FK profiles
SELECT pg_temp.svr_index('payments',             'idx_payments_waived_by',            'waived_by',   '{waived_by}',   'waived_by IS NOT NULL');   -- FK profiles
SELECT pg_temp.svr_index('attendance_history',   'idx_attendance_history_changed_by', 'changed_by',  '{changed_by}');                               -- FK profiles
SELECT pg_temp.svr_index('marks_history',        'idx_marks_history_changed_by',      'changed_by',  '{changed_by}');                               -- FK profiles
SELECT pg_temp.svr_index('payment_events',       'idx_payment_events_created_by',     'created_by',  '{created_by}',  'created_by IS NOT NULL');  -- FK profiles
SELECT pg_temp.svr_index('file_uploads',         'idx_file_uploads_deleted_by',       'deleted_by',  '{deleted_by}',  'deleted_by IS NOT NULL');  -- FK profiles
SELECT pg_temp.svr_index('chat_windows',         'idx_chat_windows_batch',            'batch_id',    '{batch_id}',    'batch_id IS NOT NULL');    -- FK batches ON DELETE CASCADE
SELECT pg_temp.svr_index('chat_settings',        'idx_chat_settings_updated_by',      'updated_by',  '{updated_by}',  'updated_by IS NOT NULL');  -- FK profiles

-- 20260327_new_features.sql
SELECT pg_temp.svr_index('fee_status',           'idx_fee_status_payment',            'payment_id',  '{payment_id}',  'payment_id IS NOT NULL');  -- FK payments

-- 20260909 chat
SELECT pg_temp.svr_index('chat_timers',          'idx_chat_timers_student',           'student_id',  '{student_id}');                               -- FK CASCADE + RLS "Student reads own chat timers"

-- 20260911 / 20260912 / 20260914
SELECT pg_temp.svr_index('batch_materials',      'idx_batch_materials_uploaded_by',   'uploaded_by', '{uploaded_by}');                              -- FK profiles ON DELETE CASCADE
SELECT pg_temp.svr_index('doubts',               'idx_doubts_resolved_by',            'resolved_by', '{resolved_by}', 'resolved_by IS NOT NULL'); -- FK profiles ON DELETE SET NULL
SELECT pg_temp.svr_index('doubt_replies',        'idx_doubt_replies_sender',          'sender_id',   '{sender_id}',   'sender_id IS NOT NULL');   -- FK profiles ON DELETE CASCADE (NULL for AI rows)
SELECT pg_temp.svr_index('quizzes',              'idx_quizzes_exam',                  'exam_id',     '{exam_id}');                                  -- FK exams ON DELETE SET NULL; same name as 20260929_leaderboards (no-op if present)

-- 20260920 question papers (existing unique indexes are partial, so a plain folder_id lookup cannot use them)
SELECT pg_temp.svr_index('question_paper_assignments', 'idx_qpa_folder',  'folder_id',  '{folder_id}');                              -- FK CASCADE + "View assigned question paper folders" EXISTS
SELECT pg_temp.svr_index('question_paper_assignments', 'idx_qpa_batch',   'batch_id',   '{batch_id}',   'batch_id IS NOT NULL');     -- FK batches CASCADE
SELECT pg_temp.svr_index('question_paper_assignments', 'idx_qpa_student', 'student_id', '{student_id}', 'student_id IS NOT NULL');   -- FK CASCADE + RLS student_id = uid

-- 20260929 feature migrations
SELECT pg_temp.svr_index('expenses',                'idx_expenses_batch',                   'batch_id',     '{batch_id}',     'batch_id IS NOT NULL');     -- FK batches ON DELETE SET NULL
SELECT pg_temp.svr_index('expenses',                'idx_expenses_created_by',              'created_by',   '{created_by}',   'created_by IS NOT NULL');   -- FK profiles ON DELETE SET NULL
SELECT pg_temp.svr_index('other_income',            'idx_other_income_created_by',          'created_by',   '{created_by}',   'created_by IS NOT NULL');   -- FK profiles ON DELETE SET NULL
SELECT pg_temp.svr_index('leave_requests',          'idx_leave_requests_requested_by',      'requested_by', '{requested_by}');                             -- FK profiles ON DELETE CASCADE
SELECT pg_temp.svr_index('leave_requests',          'idx_leave_requests_reviewed_by',       'reviewed_by',  '{reviewed_by}',  'reviewed_by IS NOT NULL');  -- FK profiles ON DELETE SET NULL
SELECT pg_temp.svr_index('report_card_sends',       'idx_report_card_sends_sent_by',        'sent_by',      '{sent_by}',      'sent_by IS NOT NULL');      -- FK profiles ON DELETE SET NULL
SELECT pg_temp.svr_index('revision_quiz_schedules', 'idx_revision_quiz_schedules_updated_by','updated_by',  '{updated_by}',   'updated_by IS NOT NULL');   -- FK profiles ON DELETE SET NULL

-- ============================================================================================================
-- 4. Fresh planner statistics for everything touched above
-- ============================================================================================================
DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY[
        'messages', 'notifications', 'attendance', 'marks', 'payments', 'doubts', 'doubt_replies', 'files',
        'test_papers', 'test_submissions', 'profiles', 'exams', 'homework', 'homework_submissions',
        'tuition_timings', 'attendance_history', 'marks_history', 'payment_events', 'file_uploads',
        'chat_windows', 'chat_settings', 'fee_status', 'chat_timers', 'batch_materials', 'quizzes',
        'question_paper_assignments', 'expenses', 'other_income', 'leave_requests', 'report_card_sends',
        'revision_quiz_schedules'
    ] LOOP
        IF to_regclass(format('public.%I', t)) IS NOT NULL THEN
            EXECUTE format('ANALYZE public.%I', t);
        END IF;
    END LOOP;
END
$$;

DROP FUNCTION IF EXISTS pg_temp.svr_index(text, text, text, text[], text, text);

NOTIFY pgrst, 'reload schema';
