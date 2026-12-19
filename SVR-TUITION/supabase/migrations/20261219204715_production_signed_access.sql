set local lock_timeout = '2s';
set local statement_timeout = '25s';
set local search_path = public, pg_catalog;
-- The overlapping PUBLIC predicates are account-only except the open exams read.
-- Require authentication for exams too. Keep schools' signed-in read behavior.
-- The service role bypasses RLS. Never expand authenticated predicates to PUBLIC.
do $check$
declare
  who record;
  fingerprint text := '';
  account_result text;
begin
  for who in select id from public.profiles order by id loop
    perform set_config('request.jwt.claims', json_build_object('sub',who.id,'role','authenticated')::text,true);
    set local role authenticated;
    select md5(concat_ws('|',(select md5(coalesce(string_agg(id::text,',' order by id),'')) from public.notifications),(select md5(coalesce(string_agg(id::text,',' order by id),'')) from public.doubt_replies),(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.access_logs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.analytics_daily),
(select md5(coalesce(string_agg(row(platform)::text,',' order by platform),'')) from public.app_release),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.approval_requests),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.attendance),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.attendance_history),
(select md5(coalesce(string_agg(row(batch_id)::text,',' order by batch_id),'')) from public.batch_live_settings),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.batch_materials),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.batch_tutors),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.batches),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.certificates),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.chat_settings),
(select md5(coalesce(string_agg(row(tutor_id,student_id)::text,',' order by tutor_id,student_id),'')) from public.chat_timers),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.chat_windows),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.doubt_faqs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.enrollments),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.exams),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.export_jobs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.fee_plans),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.fee_rules),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.file_limits),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.file_uploads),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.holidays),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.homework),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.homework_submissions),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.live_class_attendance),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.live_classes),
(select md5(coalesce(string_agg(row(student_id)::text,',' order by student_id),'')) from public.marketing_consents),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.marks),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.marks_history),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.message_templates),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.messages),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.notification_dispatch_log),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.offline_queue_sync_logs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.parent_student),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payment_events),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payments),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payroll_lines),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payroll_runs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.profiles),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.push_subscriptions),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.question_paper_assignments),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.question_paper_folders),
(select md5(coalesce(string_agg(row(batch_id)::text,',' order by batch_id),'')) from public.revision_quiz_schedules),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.reward_items),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.rooms),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.student_fee_overrides),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.syllabus_chapters),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.test_papers),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.test_submissions),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.tuition_timings),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.tutor_pay_rules),
(select md5(coalesce(string_agg(row(user_id)::text,',' order by user_id),'')) from public.user_activity),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.weekly_challenges))) into account_result;
    reset role;
    fingerprint := fingerprint || account_result;
  end loop;
  perform set_config('svr.visibility_before',md5(fingerprint),true);
end $check$;

drop policy "Post doubt replies" on public.doubt_replies;
drop policy "Users insert replies on accessible doubts" on public.doubt_replies;
drop policy "Parents view linked student enrollments" on public.enrollments;
drop policy "svr_public_select" on public.enrollments;
drop policy "Users can view exams" on public.exams;
drop policy "svr_authenticated_select" on public.exams;
drop policy "Users can view homework" on public.homework;
drop policy "svr_authenticated_select" on public.homework;
drop policy "Admins view all messages" on public.messages;
drop policy "svr_public_select" on public.messages;
drop policy "Staff insert notifications" on public.notifications;
drop policy "Tutors and admins can insert notifications" on public.notifications;
drop policy "Users can update own notifications" on public.notifications;
drop policy "Users can view own notifications" on public.notifications;
drop policy "Users update own notifications" on public.notifications;
drop policy "Users view own notifications" on public.notifications;
drop policy "Users can view own profile" on public.profiles;
drop policy "svr_authenticated_select" on public.profiles;
drop policy "Users can view test papers" on public.test_papers;
drop policy "svr_authenticated_select" on public.test_papers;
drop policy "Tutors manage own batch tuition timings" on public.tuition_timings;
drop policy "svr_public_delete" on public.tuition_timings;
drop policy "svr_public_insert" on public.tuition_timings;
drop policy "svr_public_select" on public.tuition_timings;
drop policy "svr_public_update" on public.tuition_timings;
create policy "svr_authenticated_insert" on public.doubt_replies for INSERT to authenticated
  with check ((((sender_id = ( SELECT auth.uid() AS uid)) AND (is_ai = false) AND (EXISTS ( SELECT 1
   FROM doubts d
  WHERE (d.id = doubt_replies.doubt_id)))))
    OR (((sender_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM doubts d
  WHERE ((d.id = doubt_replies.doubt_id) AND ((d.student_id = ( SELECT auth.uid() AS uid)) OR (get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
           FROM batch_tutors bt
          WHERE ((bt.batch_id = d.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))))))));
create policy "svr_authenticated_select" on public.enrollments for SELECT to authenticated
  using ((is_parent_of(student_id))
    OR (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))) OR ((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))))));
create policy "svr_authenticated_select" on public.exams for SELECT to authenticated
  using (true);
create policy "svr_authenticated_select" on public.homework for SELECT to authenticated
  using ((((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))) OR ((student_id IS NULL) AND (EXISTS ( SELECT 1
   FROM enrollments
  WHERE ((enrollments.student_id = ( SELECT auth.uid() AS uid)) AND (enrollments.batch_id = homework.batch_id) AND (enrollments.is_active = true))))) OR (student_id = ( SELECT auth.uid() AS uid))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR
CASE
    WHEN (student_id IS NULL) THEN is_parent_of_batch(batch_id)
    ELSE is_parent_of(student_id)
END OR ((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))));
create policy "svr_authenticated_select" on public.messages for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid)))));
create policy "svr_authenticated_select" on public.notifications for SELECT to authenticated
  using (((user_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_insert" on public.notifications for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))
    OR (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))) OR (( SELECT auth.role() AS role) = 'service_role'::text))));
create policy "svr_authenticated_update" on public.notifications for UPDATE to authenticated
  using (((user_id = ( SELECT auth.uid() AS uid))))
  with check (((user_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_select" on public.profiles for SELECT to authenticated
  using (((id = ( SELECT auth.uid() AS uid)))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR has_message_with(id) OR is_parent_of(id) OR teaches_my_batch(id) OR (id = ( SELECT auth.uid() AS uid)) OR ((role = 'student'::user_role) AND (( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))));
create policy "svr_authenticated_select" on public.test_papers for SELECT to authenticated
  using ((((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))) OR (EXISTS ( SELECT 1
   FROM enrollments
  WHERE ((enrollments.student_id = ( SELECT auth.uid() AS uid)) AND (enrollments.batch_id = test_papers.batch_id))))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (is_parent_of(student_id) OR is_parent_of_batch(batch_id)) OR ((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid))))))));
create policy "svr_authenticated_select" on public.tuition_timings for SELECT to authenticated
  using ((((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
    OR (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))) OR (( SELECT auth.role() AS role) = 'authenticated'::text))));
create policy "svr_authenticated_insert" on public.tuition_timings for INSERT to authenticated
  with check ((((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_authenticated_update" on public.tuition_timings for UPDATE to authenticated
  using ((((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check ((((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_authenticated_delete" on public.tuition_timings for DELETE to authenticated
  using ((((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
do $check$
declare
  who record;
  fingerprint text := '';
  account_result text;
begin
  for who in select id from public.profiles order by id loop
    perform set_config('request.jwt.claims', json_build_object('sub',who.id,'role','authenticated')::text,true);
    set local role authenticated;
    select md5(concat_ws('|',(select md5(coalesce(string_agg(id::text,',' order by id),'')) from public.notifications),(select md5(coalesce(string_agg(id::text,',' order by id),'')) from public.doubt_replies),(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.access_logs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.analytics_daily),
(select md5(coalesce(string_agg(row(platform)::text,',' order by platform),'')) from public.app_release),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.approval_requests),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.attendance),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.attendance_history),
(select md5(coalesce(string_agg(row(batch_id)::text,',' order by batch_id),'')) from public.batch_live_settings),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.batch_materials),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.batch_tutors),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.batches),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.certificates),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.chat_settings),
(select md5(coalesce(string_agg(row(tutor_id,student_id)::text,',' order by tutor_id,student_id),'')) from public.chat_timers),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.chat_windows),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.doubt_faqs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.enrollments),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.exams),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.export_jobs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.fee_plans),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.fee_rules),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.file_limits),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.file_uploads),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.holidays),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.homework),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.homework_submissions),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.live_class_attendance),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.live_classes),
(select md5(coalesce(string_agg(row(student_id)::text,',' order by student_id),'')) from public.marketing_consents),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.marks),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.marks_history),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.message_templates),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.messages),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.notification_dispatch_log),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.offline_queue_sync_logs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.parent_student),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payment_events),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payments),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payroll_lines),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.payroll_runs),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.profiles),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.push_subscriptions),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.question_paper_assignments),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.question_paper_folders),
(select md5(coalesce(string_agg(row(batch_id)::text,',' order by batch_id),'')) from public.revision_quiz_schedules),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.reward_items),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.rooms),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.student_fee_overrides),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.syllabus_chapters),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.test_papers),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.test_submissions),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.tuition_timings),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.tutor_pay_rules),
(select md5(coalesce(string_agg(row(user_id)::text,',' order by user_id),'')) from public.user_activity),
(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.weekly_challenges))) into account_result;
    reset role;
    fingerprint := fingerprint || account_result;
  end loop;
  perform set_config('svr.visibility',md5(fingerprint),true);
end $check$;

do $$ begin
  if current_setting('svr.visibility_before') is distinct from current_setting('svr.visibility') then
    raise exception 'Signed-in read visibility changed';
  end if;
end $$;
