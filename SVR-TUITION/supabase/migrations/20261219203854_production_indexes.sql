set local lock_timeout = '2s';
set local statement_timeout = '25s';
set local search_path = public, pg_catalog;
-- Small production tables (under 400 KiB at review). Abort on drift or contention.
do $$
begin
  if pg_get_indexdef('public.idx_enrollments_student_id'::regclass) <> 'CREATE INDEX idx_enrollments_student_id ON public.enrollments USING btree (student_id)' or
     pg_get_indexdef('public.idx_enrollments_student'::regclass) <> 'CREATE INDEX idx_enrollments_student ON public.enrollments USING btree (student_id)' then
    raise exception 'Unexpected index definition on public.enrollments';
  end if;
  if pg_get_indexdef('public.idx_enrollments_batch'::regclass) <> 'CREATE INDEX idx_enrollments_batch ON public.enrollments USING btree (batch_id)' or
     pg_get_indexdef('public.idx_enrollments_batch_id'::regclass) <> 'CREATE INDEX idx_enrollments_batch_id ON public.enrollments USING btree (batch_id)' then
    raise exception 'Unexpected index definition on public.enrollments';
  end if;
  if pg_get_indexdef('public.idx_batch_tutors_batch'::regclass) <> 'CREATE INDEX idx_batch_tutors_batch ON public.batch_tutors USING btree (batch_id)' or
     pg_get_indexdef('public.idx_batch_tutors_batch_id'::regclass) <> 'CREATE INDEX idx_batch_tutors_batch_id ON public.batch_tutors USING btree (batch_id)' then
    raise exception 'Unexpected index definition on public.batch_tutors';
  end if;
  if pg_get_indexdef('public.idx_batch_tutors_tutor'::regclass) <> 'CREATE INDEX idx_batch_tutors_tutor ON public.batch_tutors USING btree (tutor_id)' or
     pg_get_indexdef('public.idx_batch_tutors_tutor_id'::regclass) <> 'CREATE INDEX idx_batch_tutors_tutor_id ON public.batch_tutors USING btree (tutor_id)' then
    raise exception 'Unexpected index definition on public.batch_tutors';
  end if;
  if pg_get_indexdef('public.idx_attendance_student_id'::regclass) <> 'CREATE INDEX idx_attendance_student_id ON public.attendance USING btree (student_id)' or
     pg_get_indexdef('public.idx_attendance_student'::regclass) <> 'CREATE INDEX idx_attendance_student ON public.attendance USING btree (student_id)' then
    raise exception 'Unexpected index definition on public.attendance';
  end if;
  if pg_get_indexdef('public.idx_attendance_batch'::regclass) <> 'CREATE INDEX idx_attendance_batch ON public.attendance USING btree (batch_id)' or
     pg_get_indexdef('public.idx_attendance_batch_id'::regclass) <> 'CREATE INDEX idx_attendance_batch_id ON public.attendance USING btree (batch_id)' then
    raise exception 'Unexpected index definition on public.attendance';
  end if;
  if pg_get_indexdef('public.idx_test_papers_test_type'::regclass) <> 'CREATE INDEX idx_test_papers_test_type ON public.test_papers USING btree (test_type)' or
     pg_get_indexdef('public.idx_test_papers_type'::regclass) <> 'CREATE INDEX idx_test_papers_type ON public.test_papers USING btree (test_type)' then
    raise exception 'Unexpected index definition on public.test_papers';
  end if;
  if pg_get_indexdef('public.idx_marks_exam_id'::regclass) <> 'CREATE INDEX idx_marks_exam_id ON public.marks USING btree (exam_id)' or
     pg_get_indexdef('public.idx_marks_exam'::regclass) <> 'CREATE INDEX idx_marks_exam ON public.marks USING btree (exam_id)' then
    raise exception 'Unexpected index definition on public.marks';
  end if;
  if pg_get_indexdef('public.idx_marks_student_id'::regclass) <> 'CREATE INDEX idx_marks_student_id ON public.marks USING btree (student_id)' or
     pg_get_indexdef('public.idx_marks_student'::regclass) <> 'CREATE INDEX idx_marks_student ON public.marks USING btree (student_id)' then
    raise exception 'Unexpected index definition on public.marks';
  end if;
  if pg_get_indexdef('public.idx_messages_sender_id'::regclass) <> 'CREATE INDEX idx_messages_sender_id ON public.messages USING btree (sender_id)' or
     pg_get_indexdef('public.idx_messages_sender'::regclass) <> 'CREATE INDEX idx_messages_sender ON public.messages USING btree (sender_id)' then
    raise exception 'Unexpected index definition on public.messages';
  end if;
  if pg_get_indexdef('public.idx_messages_receiver_id'::regclass) <> 'CREATE INDEX idx_messages_receiver_id ON public.messages USING btree (receiver_id)' or
     pg_get_indexdef('public.idx_messages_receiver'::regclass) <> 'CREATE INDEX idx_messages_receiver ON public.messages USING btree (receiver_id)' then
    raise exception 'Unexpected index definition on public.messages';
  end if;
  if pg_get_indexdef('public.idx_payments_student_id'::regclass) <> 'CREATE INDEX idx_payments_student_id ON public.payments USING btree (student_id)' or
     pg_get_indexdef('public.idx_payments_student'::regclass) <> 'CREATE INDEX idx_payments_student ON public.payments USING btree (student_id)' then
    raise exception 'Unexpected index definition on public.payments';
  end if;
  if pg_get_indexdef('public.idx_notifications_user_id'::regclass) <> 'CREATE INDEX idx_notifications_user_id ON public.notifications USING btree (user_id)' or
     pg_get_indexdef('public.idx_notifications_user'::regclass) <> 'CREATE INDEX idx_notifications_user ON public.notifications USING btree (user_id)' then
    raise exception 'Unexpected index definition on public.notifications';
  end if;
  if pg_get_indexdef('public.idx_quizzes_exam_id'::regclass) <> 'CREATE INDEX idx_quizzes_exam_id ON public.quizzes USING btree (exam_id)' or
     pg_get_indexdef('public.idx_quizzes_exam'::regclass) <> 'CREATE INDEX idx_quizzes_exam ON public.quizzes USING btree (exam_id)' then
    raise exception 'Unexpected index definition on public.quizzes';
  end if;
  if pg_get_indexdef('public.idx_quiz_submissions_quiz_id'::regclass) <> 'CREATE INDEX idx_quiz_submissions_quiz_id ON public.quiz_submissions USING btree (quiz_id)' or
     pg_get_indexdef('public.idx_quiz_submissions_quiz'::regclass) <> 'CREATE INDEX idx_quiz_submissions_quiz ON public.quiz_submissions USING btree (quiz_id)' then
    raise exception 'Unexpected index definition on public.quiz_submissions';
  end if;
  if pg_get_indexdef('public.idx_doubts_created_at'::regclass) <> 'CREATE INDEX idx_doubts_created_at ON public.doubts USING btree (created_at DESC)' or
     pg_get_indexdef('public.idx_doubts_created'::regclass) <> 'CREATE INDEX idx_doubts_created ON public.doubts USING btree (created_at DESC)' then
    raise exception 'Unexpected index definition on public.doubts';
  end if;
end $$;
drop index public.idx_enrollments_student;
drop index public.idx_enrollments_batch_id;
drop index public.idx_batch_tutors_batch_id;
drop index public.idx_batch_tutors_tutor_id;
drop index public.idx_attendance_student;
drop index public.idx_attendance_batch_id;
drop index public.idx_test_papers_type;
drop index public.idx_marks_exam;
drop index public.idx_marks_student;
drop index public.idx_messages_sender;
drop index public.idx_messages_receiver;
drop index public.idx_payments_student;
drop index public.idx_notifications_user;
drop index public.idx_quizzes_exam;
drop index public.idx_quiz_submissions_quiz;
drop index public.idx_doubts_created;

-- Cover missing FK lookups and the three previously unindexed analytics windows.
create index svr_ai_generated_papers_batch_id_idx on public.ai_generated_papers (batch_id);
create index svr_app_error_reports_resolved_by_idx on public.app_error_reports (resolved_by);
create index svr_app_settings_updated_by_idx on public.app_settings (updated_by);
create index svr_approval_requests_decided_by_idx on public.approval_requests (decided_by);
create index svr_assignment_push_queue_user_id_idx on public.assignment_push_queue (user_id);
create index svr_attendance_updated_by_idx on public.attendance (updated_by);
create index svr_attendance_checkins_batch_id_idx on public.attendance_checkins (batch_id);
create index svr_attendance_checkins_qr_id_idx on public.attendance_checkins (qr_id);
create index svr_backup_runs_triggered_by_idx on public.backup_runs (triggered_by);
create index svr_bank_statement_imports_created_by_idx on public.bank_statement_imports (created_by);
create index svr_batch_live_settings_updated_by_idx on public.batch_live_settings (updated_by);
create index svr_certificates_issued_by_idx on public.certificates (issued_by);
create index svr_class_qr_codes_created_by_idx on public.class_qr_codes (created_by);
create index svr_fee_plans_created_by_idx on public.fee_plans (created_by);
create index svr_fee_rules_updated_by_idx on public.fee_rules (updated_by);
create index svr_holidays_created_by_idx on public.holidays (created_by);
create index svr_lead_activities_created_by_idx on public.lead_activities (created_by);
create index svr_leads_assigned_to_idx on public.leads (assigned_to);
create index svr_leads_converted_student_id_idx on public.leads (converted_student_id);
create index svr_leads_created_by_idx on public.leads (created_by);
create index svr_leads_demo_batch_id_idx on public.leads (demo_batch_id);
create index svr_marketing_consents_updated_by_idx on public.marketing_consents (updated_by);
create index svr_message_deliveries_student_id_idx on public.message_deliveries (student_id);
create index svr_message_deliveries_user_id_idx on public.message_deliveries (user_id);
create index svr_message_deliveries_wa_sent_by_idx on public.message_deliveries (wa_sent_by);
create index svr_message_templates_created_by_idx on public.message_templates (created_by);
create index svr_message_triggers_template_id_idx on public.message_triggers (template_id);
create index svr_message_triggers_updated_by_idx on public.message_triggers (updated_by);
create index svr_owner_settings_updated_by_idx on public.owner_settings (updated_by);
create index svr_payroll_lines_paid_by_idx on public.payroll_lines (paid_by);
create index svr_payroll_runs_approved_by_idx on public.payroll_runs (approved_by);
create index svr_payroll_runs_created_by_idx on public.payroll_runs (created_by);
create index svr_points_ledger_created_by_idx on public.points_ledger (created_by);
create index svr_referral_uses_code_idx on public.referral_uses (code);
create index svr_referral_uses_created_by_idx on public.referral_uses (created_by);
create index svr_referral_uses_rewarded_student_id_idx on public.referral_uses (rewarded_student_id);
create index svr_report_card_remarks_author_id_idx on public.report_card_remarks (author_id);
create index svr_review_requests_created_by_idx on public.review_requests (created_by);
create index svr_reward_redemptions_decided_by_idx on public.reward_redemptions (decided_by);
create index svr_reward_redemptions_item_id_idx on public.reward_redemptions (item_id);
create index svr_scheduled_messages_template_id_idx on public.scheduled_messages (template_id);
create index svr_statement_lines_resolved_by_idx on public.statement_lines (resolved_by);
create index svr_student_fee_overrides_created_by_idx on public.student_fee_overrides (created_by);
create index svr_syllabus_chapters_covered_by_idx on public.syllabus_chapters (covered_by);
create index svr_syllabus_chapters_created_by_idx on public.syllabus_chapters (created_by);
create index svr_tutor_pay_rules_batch_id_idx on public.tutor_pay_rules (batch_id);
create index svr_tutor_pay_rules_created_by_idx on public.tutor_pay_rules (created_by);
create index svr_weekly_challenges_batch_id_idx on public.weekly_challenges (batch_id);
create index svr_weekly_challenges_created_by_idx on public.weekly_challenges (created_by);
create index svr_enrollments_enrolled_at_idx on public.enrollments (enrolled_at);
create index svr_homework_submissions_submitted_at_idx on public.homework_submissions (submitted_at);
create index svr_test_submissions_submitted_at_idx on public.test_submissions (submitted_at);
