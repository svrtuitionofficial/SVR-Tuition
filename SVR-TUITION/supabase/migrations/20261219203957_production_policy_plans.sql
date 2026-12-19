set local lock_timeout = '2s';
set local statement_timeout = '25s';
set local search_path = public, pg_catalog;
do $check$
declare
  who record;
  fingerprint text := '';
  account_result text;
begin
  for who in select id from public.profiles order by id loop
    perform set_config('request.jwt.claims', json_build_object('sub',who.id,'role','authenticated')::text,true);
    set local role authenticated;
    select md5(concat_ws('|',(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.access_logs),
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

-- Combine only permissive policies with identical role lists. Expand ALL per command.
-- For UPDATE, old-row and new-row predicates are disjoined separately.
-- Omitted WITH CHECK inherits USING. Restrictive policies remain intact.
drop policy "Admins can view all access logs" on public.access_logs;
drop policy "Users can view own access logs" on public.access_logs;
create policy "svr_public_select" on public.access_logs for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((user_id = ( SELECT auth.uid() AS uid))));

drop policy "Admins can manage analytics" on public.analytics_daily;
drop policy "Admins can view analytics" on public.analytics_daily;
create policy "svr_public_select" on public.analytics_daily for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_insert" on public.analytics_daily for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.analytics_daily for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.analytics_daily for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins manage app release" on public.app_release;
drop policy "Anyone reads app release" on public.app_release;
create policy "svr_public_select" on public.app_release for SELECT to public
  using (((get_auth_role() = 'admin'::user_role))
    OR (true));
create policy "svr_public_insert" on public.app_release for INSERT to public
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_public_update" on public.app_release for UPDATE to public
  using (((get_auth_role() = 'admin'::user_role)))
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_public_delete" on public.app_release for DELETE to public
  using (((get_auth_role() = 'admin'::user_role)));

drop policy "Owner decides approval requests" on public.approval_requests;
drop policy "Read approval requests" on public.approval_requests;
drop policy "Requester cancels approval requests" on public.approval_requests;
drop policy "Staff file approval requests" on public.approval_requests;
create policy "svr_authenticated_select" on public.approval_requests for SELECT to authenticated
  using (((( SELECT is_full_admin() AS is_full_admin) OR (requested_by = ( SELECT auth.uid() AS uid)))));
create policy "svr_authenticated_insert" on public.approval_requests for INSERT to authenticated
  with check ((((( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])) AND (requested_by = ( SELECT auth.uid() AS uid)) AND (status = 'pending'::text) AND (decided_by IS NULL) AND (decided_at IS NULL) AND (result IS NULL))));
create policy "svr_authenticated_update" on public.approval_requests for UPDATE to authenticated
  using ((( SELECT is_full_admin() AS is_full_admin))
    OR (((requested_by = ( SELECT auth.uid() AS uid)) AND (status = 'pending'::text))))
  with check ((( SELECT is_full_admin() AS is_full_admin))
    OR (((requested_by = ( SELECT auth.uid() AS uid)) AND (status = ANY (ARRAY['pending'::text, 'cancelled'::text])))));

drop policy "Admins manage attendance" on public.attendance;
drop policy "Parents can view linked student attendance" on public.attendance;
drop policy "Students can view own attendance" on public.attendance;
drop policy "Users can view relevant attendance" on public.attendance;
create policy "svr_public_select" on public.attendance for SELECT to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR ((EXISTS ( SELECT 1
   FROM parent_student ps
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (ps.student_id = attendance.student_id)))))
    OR ((student_id = ( SELECT auth.uid() AS uid)))
    OR (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))))));
create policy "svr_public_insert" on public.attendance for INSERT to public
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_public_update" on public.attendance for UPDATE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_public_delete" on public.attendance for DELETE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Admins can view all attendance history" on public.attendance_history;
drop policy "Tutors can view attendance history" on public.attendance_history;
create policy "svr_public_select" on public.attendance_history for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'tutor'::user_role))))));

drop policy "Admins manage live settings" on public.batch_live_settings;
drop policy "Members view live settings" on public.batch_live_settings;
drop policy "Tutors manage own batch live settings" on public.batch_live_settings;
create policy "svr_public_select" on public.batch_live_settings for SELECT to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = batch_live_settings.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true)))) OR is_parent_of_batch(batch_id)))
    OR (is_tutor_of_batch(batch_id)));
create policy "svr_public_insert" on public.batch_live_settings for INSERT to public
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)));
create policy "svr_public_update" on public.batch_live_settings for UPDATE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)));
create policy "svr_public_delete" on public.batch_live_settings for DELETE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)));

drop policy "Admins manage batch materials" on public.batch_materials;
drop policy "Students view batch materials" on public.batch_materials;
drop policy "Tutors manage own batch materials" on public.batch_materials;
create policy "svr_public_select" on public.batch_materials for SELECT to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = batch_materials.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true)))) OR (EXISTS ( SELECT 1
   FROM (parent_student ps
     JOIN enrollments e ON (((e.student_id = ps.student_id) AND (e.is_active = true))))
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (e.batch_id = batch_materials.batch_id))))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = batch_materials.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_insert" on public.batch_materials for INSERT to public
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (uploaded_by = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = batch_materials.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_update" on public.batch_materials for UPDATE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = batch_materials.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (uploaded_by = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = batch_materials.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_delete" on public.batch_materials for DELETE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = batch_materials.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));

drop policy "Admins can manage batch tutors" on public.batch_tutors;
drop policy "Users can view batch tutors" on public.batch_tutors;
create policy "svr_public_select" on public.batch_tutors for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (true));
create policy "svr_public_insert" on public.batch_tutors for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.batch_tutors for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.batch_tutors for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins can manage batches" on public.batches;
drop policy "Anyone can view active batches" on public.batches;
create policy "svr_public_select" on public.batches for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((is_active = true) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))));
create policy "svr_public_insert" on public.batches for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.batches for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.batches for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins manage certificates" on public.certificates;
drop policy "View certificates" on public.certificates;
create policy "svr_authenticated_select" on public.certificates for SELECT to authenticated
  using ((engagement_is_admin())
    OR (engagement_can_view(student_id)));
create policy "svr_authenticated_insert" on public.certificates for INSERT to authenticated
  with check ((engagement_is_admin()));
create policy "svr_authenticated_update" on public.certificates for UPDATE to authenticated
  using ((engagement_is_admin()))
  with check ((engagement_is_admin()));
create policy "svr_authenticated_delete" on public.certificates for DELETE to authenticated
  using ((engagement_is_admin()));

drop policy "Admins can manage chat settings" on public.chat_settings;
drop policy "Anyone can view chat settings" on public.chat_settings;
create policy "svr_public_select" on public.chat_settings for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (true));
create policy "svr_public_insert" on public.chat_settings for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.chat_settings for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.chat_settings for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Student reads own chat timers" on public.chat_timers;
drop policy "Tutor manages own chat timers" on public.chat_timers;
create policy "svr_authenticated_select" on public.chat_timers for SELECT to authenticated
  using (((student_id = ( SELECT auth.uid() AS uid)))
    OR ((tutor_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_insert" on public.chat_timers for INSERT to authenticated
  with check (((tutor_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_update" on public.chat_timers for UPDATE to authenticated
  using (((tutor_id = ( SELECT auth.uid() AS uid))))
  with check (((tutor_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_delete" on public.chat_timers for DELETE to authenticated
  using (((tutor_id = ( SELECT auth.uid() AS uid))));

drop policy "Admins can manage chat windows" on public.chat_windows;
drop policy "Anyone can view chat windows" on public.chat_windows;
create policy "svr_public_select" on public.chat_windows for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (true));
create policy "svr_public_insert" on public.chat_windows for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.chat_windows for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.chat_windows for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Tutors manage batch FAQs" on public.doubt_faqs;
drop policy "View batch FAQs" on public.doubt_faqs;
create policy "svr_public_select" on public.doubt_faqs for SELECT to public
  using ((((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))
    OR (((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = doubt_faqs.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND e.is_active))) OR (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN parent_student ps ON ((ps.student_id = e.student_id)))
  WHERE ((e.batch_id = doubt_faqs.batch_id) AND e.is_active AND (ps.parent_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_insert" on public.doubt_faqs for INSERT to public
  with check ((((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_update" on public.doubt_faqs for UPDATE to public
  using ((((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))))
  with check ((((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_delete" on public.doubt_faqs for DELETE to public
  using ((((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));

drop policy "Admins can manage enrollments" on public.enrollments;
drop policy "Users can view relevant enrollments" on public.enrollments;
create policy "svr_public_select" on public.enrollments for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))))));
create policy "svr_public_insert" on public.enrollments for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.enrollments for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.enrollments for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins manage exams" on public.exams;
drop policy "Tutors manage own batch exams" on public.exams;
create policy "svr_authenticated_select" on public.exams for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_insert" on public.exams for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_update" on public.exams for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_delete" on public.exams for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));

drop policy "Admins can create export jobs" on public.export_jobs;
drop policy "Admins can view all export jobs" on public.export_jobs;
drop policy "Users can view own export jobs" on public.export_jobs;
create policy "svr_public_select" on public.export_jobs for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((requested_by = ( SELECT auth.uid() AS uid))));
create policy "svr_public_insert" on public.export_jobs for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins manage fee plans" on public.fee_plans;
drop policy "Batch members read fee plans" on public.fee_plans;
create policy "svr_authenticated_select" on public.fee_plans for SELECT to authenticated
  using (((get_auth_role() = 'admin'::user_role))
    OR ((is_tutor_of_batch(batch_id) OR is_parent_of_batch(batch_id) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = fee_plans.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_authenticated_insert" on public.fee_plans for INSERT to authenticated
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.fee_plans for UPDATE to authenticated
  using (((get_auth_role() = 'admin'::user_role)))
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.fee_plans for DELETE to authenticated
  using (((get_auth_role() = 'admin'::user_role)));

drop policy "Admins manage fee rules" on public.fee_rules;
drop policy "Signed-in users read fee rules" on public.fee_rules;
create policy "svr_authenticated_select" on public.fee_rules for SELECT to authenticated
  using (((get_auth_role() = 'admin'::user_role))
    OR (true));
create policy "svr_authenticated_insert" on public.fee_rules for INSERT to authenticated
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.fee_rules for UPDATE to authenticated
  using (((get_auth_role() = 'admin'::user_role)))
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.fee_rules for DELETE to authenticated
  using (((get_auth_role() = 'admin'::user_role)));

drop policy "Admins can manage file limits" on public.file_limits;
drop policy "Anyone can view file limits" on public.file_limits;
create policy "svr_public_select" on public.file_limits for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (true));
create policy "svr_public_insert" on public.file_limits for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.file_limits for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.file_limits for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins can view all uploads" on public.file_uploads;
drop policy "Users can insert own uploads" on public.file_uploads;
drop policy "Users can view own uploads" on public.file_uploads;
create policy "svr_public_select" on public.file_uploads for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((uploaded_by = ( SELECT auth.uid() AS uid))));
create policy "svr_public_insert" on public.file_uploads for INSERT to public
  with check (((uploaded_by = ( SELECT auth.uid() AS uid))));

drop policy "Admins manage holidays" on public.holidays;
drop policy "Signed-in users read holidays" on public.holidays;
create policy "svr_authenticated_select" on public.holidays for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (true));
create policy "svr_authenticated_insert" on public.holidays for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.holidays for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.holidays for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Admins manage homework" on public.homework;
drop policy "Parents view linked student homework" on public.homework;
drop policy "Tutors manage own batch homework" on public.homework;
create policy "svr_authenticated_select" on public.homework for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (
CASE
    WHEN (student_id IS NULL) THEN is_parent_of_batch(batch_id)
    ELSE is_parent_of(student_id)
END)
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_insert" on public.homework for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_update" on public.homework for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_delete" on public.homework for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));

drop policy "Students can submit homework" on public.homework_submissions;
drop policy "Students can update own submissions" on public.homework_submissions;
drop policy "Tutors and admins can manage submissions" on public.homework_submissions;
drop policy "Users can view relevant submissions" on public.homework_submissions;
create policy "svr_public_select" on public.homework_submissions for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))))
    OR (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))))));
create policy "svr_public_insert" on public.homework_submissions for INSERT to public
  with check (((student_id = ( SELECT auth.uid() AS uid)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));
create policy "svr_public_update" on public.homework_submissions for UPDATE to public
  using (((student_id = ( SELECT auth.uid() AS uid)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))))
  with check (((student_id = ( SELECT auth.uid() AS uid)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));
create policy "svr_public_delete" on public.homework_submissions for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));

drop policy "Students can update their own attendance" on public.live_class_attendance;
drop policy "Students can update their own attendance (left_at)" on public.live_class_attendance;
drop policy "Students record own live join" on public.live_class_attendance;
drop policy "View live joins" on public.live_class_attendance;
create policy "svr_public_select" on public.live_class_attendance for SELECT to public
  using ((((student_id = ( SELECT auth.uid() AS uid)) OR (( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR is_parent_of(student_id) OR (EXISTS ( SELECT 1
   FROM live_classes lc
  WHERE ((lc.id = live_class_attendance.live_class_id) AND is_tutor_of_batch(lc.batch_id)))))));
create policy "svr_public_insert" on public.live_class_attendance for INSERT to public
  with check ((((student_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM (live_classes lc
     JOIN enrollments e ON (((e.batch_id = lc.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true))))
  WHERE ((lc.id = live_class_attendance.live_class_id) AND (lc.status = ANY (ARRAY['live'::text, 'active'::text]))))))));
create policy "svr_public_update" on public.live_class_attendance for UPDATE to public
  using (((student_id = ( SELECT auth.uid() AS uid))))
  with check (((student_id = ( SELECT auth.uid() AS uid))));

drop policy "Admins manage live classes" on public.live_classes;
drop policy "Members view batch live classes" on public.live_classes;
drop policy "Tutors manage batch live classes" on public.live_classes;
create policy "svr_public_select" on public.live_classes for SELECT to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = live_classes.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true)))) OR is_parent_of_batch(batch_id)))
    OR (is_tutor_of_batch(batch_id)));
create policy "svr_public_insert" on public.live_classes for INSERT to public
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)));
create policy "svr_public_update" on public.live_classes for UPDATE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)));
create policy "svr_public_delete" on public.live_classes for DELETE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (is_tutor_of_batch(batch_id)));

drop policy "Admins manage marketing consent" on public.marketing_consents;
drop policy "View marketing consent" on public.marketing_consents;
create policy "svr_authenticated_select" on public.marketing_consents for SELECT to authenticated
  using ((engagement_is_admin())
    OR (engagement_can_view(student_id)));
create policy "svr_authenticated_insert" on public.marketing_consents for INSERT to authenticated
  with check ((engagement_is_admin()));
create policy "svr_authenticated_update" on public.marketing_consents for UPDATE to authenticated
  using ((engagement_is_admin()))
  with check ((engagement_is_admin()));
create policy "svr_authenticated_delete" on public.marketing_consents for DELETE to authenticated
  using ((engagement_is_admin()));

drop policy "Parents can view linked student marks" on public.marks;
drop policy "Tutors and admins can manage marks" on public.marks;
drop policy "Users can view relevant marks" on public.marks;
create policy "svr_public_select" on public.marks for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM parent_student ps
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (ps.student_id = marks.student_id)))))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))))
    OR (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))))));
create policy "svr_public_insert" on public.marks for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));
create policy "svr_public_update" on public.marks for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));
create policy "svr_public_delete" on public.marks for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));

drop policy "Admins can view all marks history" on public.marks_history;
drop policy "Students can view own marks history" on public.marks_history;
drop policy "Tutors can view marks history" on public.marks_history;
create policy "svr_public_select" on public.marks_history for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((student_id = ( SELECT auth.uid() AS uid)))
    OR ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'tutor'::user_role))))));

drop policy "Admins manage templates" on public.message_templates;
drop policy "Staff read templates" on public.message_templates;
create policy "svr_public_select" on public.message_templates for SELECT to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR ((( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))));
create policy "svr_public_insert" on public.message_templates for INSERT to public
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_public_update" on public.message_templates for UPDATE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_public_delete" on public.message_templates for DELETE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Users can send messages" on public.messages;
drop policy "Users can update own messages" on public.messages;
drop policy "Users can view own messages" on public.messages;
drop policy "Users can view their own messages" on public.messages;
create policy "svr_public_select" on public.messages for SELECT to public
  using ((((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid)))));
create policy "svr_public_insert" on public.messages for INSERT to public
  with check (((sender_id = ( SELECT auth.uid() AS uid))));
create policy "svr_public_update" on public.messages for UPDATE to public
  using ((((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid)))))
  with check ((((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid)))));

drop policy "Admins can read notification dispatch logs" on public.notification_dispatch_log;
create policy "svr_public_select" on public.notification_dispatch_log for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins can manage sync logs" on public.offline_queue_sync_logs;
drop policy "Users can view own sync logs" on public.offline_queue_sync_logs;
create policy "svr_public_select" on public.offline_queue_sync_logs for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))));
create policy "svr_public_insert" on public.offline_queue_sync_logs for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.offline_queue_sync_logs for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.offline_queue_sync_logs for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins can manage parent-student links" on public.parent_student;
drop policy "Parents can view their linked students" on public.parent_student;
create policy "svr_public_select" on public.parent_student for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((parent_id = ( SELECT auth.uid() AS uid)) OR (student_id = ( SELECT auth.uid() AS uid)))));
create policy "svr_public_insert" on public.parent_student for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.parent_student for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.parent_student for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins can view all payment events" on public.payment_events;
drop policy "Students can view own payment events" on public.payment_events;
create policy "svr_public_select" on public.payment_events for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((EXISTS ( SELECT 1
   FROM payments p
  WHERE ((p.id = payment_events.payment_id) AND (p.student_id = ( SELECT auth.uid() AS uid)))))));

drop policy "Admins can manage payments" on public.payments;
drop policy "Parents can view linked student payments" on public.payments;
drop policy "Tutors can record batch student payments" on public.payments;
drop policy "Tutors can update batch student payments" on public.payments;
drop policy "Tutors can view batch student payments" on public.payments;
drop policy "Users can view relevant payments" on public.payments;
create policy "svr_public_select" on public.payments for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((EXISTS ( SELECT 1
   FROM parent_student ps
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (ps.student_id = payments.student_id)))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))
    OR (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))));
create policy "svr_public_insert" on public.payments for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (paid_by = ( SELECT auth.uid() AS uid)) AND (verified_by IS NULL) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_update" on public.payments for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (status = ANY (ARRAY['paid'::payment_status, 'pending'::payment_status, 'failed'::payment_status])) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_delete" on public.payments for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins manage payroll lines" on public.payroll_lines;
drop policy "Tutors read own payslips" on public.payroll_lines;
create policy "svr_authenticated_select" on public.payroll_lines for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((tutor_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM payroll_runs r
  WHERE ((r.id = payroll_lines.run_id) AND (r.status <> 'draft'::text)))))));
create policy "svr_authenticated_insert" on public.payroll_lines for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.payroll_lines for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.payroll_lines for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Admins manage payroll runs" on public.payroll_runs;
drop policy "Tutors read released payroll runs" on public.payroll_runs;
create policy "svr_authenticated_select" on public.payroll_runs for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((status <> 'draft'::text) AND (( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role))));
create policy "svr_authenticated_insert" on public.payroll_runs for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.payroll_runs for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.payroll_runs for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Profiles delete admin only" on public.profiles;
drop policy "Profiles insert self or admin" on public.profiles;
drop policy "Profiles select all for admin" on public.profiles;
drop policy "Profiles select chat peers" on public.profiles;
drop policy "Profiles select linked children for parent" on public.profiles;
drop policy "Profiles select my tutors for student" on public.profiles;
drop policy "Profiles select own" on public.profiles;
drop policy "Profiles select students for staff" on public.profiles;
drop policy "Profiles update all for admin" on public.profiles;
drop policy "Profiles update own" on public.profiles;
create policy "svr_authenticated_select" on public.profiles for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (has_message_with(id))
    OR (is_parent_of(id))
    OR (teaches_my_batch(id))
    OR ((id = ( SELECT auth.uid() AS uid)))
    OR (((role = 'student'::user_role) AND (( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))));
create policy "svr_authenticated_insert" on public.profiles for INSERT to authenticated
  with check ((((( SELECT auth.uid() AS uid) = id) OR (( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))));
create policy "svr_authenticated_update" on public.profiles for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR ((id = ( SELECT auth.uid() AS uid))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR ((id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_delete" on public.profiles for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Service role can manage push subscriptions" on public.push_subscriptions;
drop policy "Users can delete own push subscription" on public.push_subscriptions;
drop policy "Users can insert own push subscription" on public.push_subscriptions;
drop policy "Users can manage own push subscriptions" on public.push_subscriptions;
drop policy "Users can read own push subscription" on public.push_subscriptions;
drop policy "Users can update own push subscription" on public.push_subscriptions;
create policy "svr_public_select" on public.push_subscriptions for SELECT to public
  using (((( SELECT auth.role() AS role) = 'service_role'::text))
    OR ((user_id = ( SELECT auth.uid() AS uid)))
    OR ((( SELECT auth.uid() AS uid) = user_id)));
create policy "svr_public_insert" on public.push_subscriptions for INSERT to public
  with check (((( SELECT auth.role() AS role) = 'service_role'::text))
    OR ((( SELECT auth.uid() AS uid) = user_id))
    OR ((user_id = ( SELECT auth.uid() AS uid))));
create policy "svr_public_update" on public.push_subscriptions for UPDATE to public
  using (((( SELECT auth.role() AS role) = 'service_role'::text))
    OR ((user_id = ( SELECT auth.uid() AS uid)))
    OR ((( SELECT auth.uid() AS uid) = user_id)))
  with check (((( SELECT auth.role() AS role) = 'service_role'::text))
    OR ((user_id = ( SELECT auth.uid() AS uid)))
    OR ((( SELECT auth.uid() AS uid) = user_id)));
create policy "svr_public_delete" on public.push_subscriptions for DELETE to public
  using (((( SELECT auth.role() AS role) = 'service_role'::text))
    OR ((( SELECT auth.uid() AS uid) = user_id))
    OR ((user_id = ( SELECT auth.uid() AS uid))));

drop policy "Admins manage question paper assignments" on public.question_paper_assignments;
drop policy "Students view own question paper assignments" on public.question_paper_assignments;
drop policy "Tutors view batch question paper assignments" on public.question_paper_assignments;
create policy "svr_authenticated_select" on public.question_paper_assignments for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = question_paper_assignments.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true))))))
    OR (is_tutor_of_batch(batch_id)));
create policy "svr_authenticated_insert" on public.question_paper_assignments for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.question_paper_assignments for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.question_paper_assignments for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Admins manage question paper folders" on public.question_paper_folders;
drop policy "View assigned question paper folders" on public.question_paper_folders;
create policy "svr_authenticated_select" on public.question_paper_folders for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR ((EXISTS ( SELECT 1
   FROM question_paper_assignments a
  WHERE (a.folder_id = question_paper_folders.id)))));
create policy "svr_authenticated_insert" on public.question_paper_folders for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.question_paper_folders for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.question_paper_folders for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Staff manage revision schedules" on public.revision_quiz_schedules;
drop policy "View revision schedules" on public.revision_quiz_schedules;
create policy "svr_public_select" on public.revision_quiz_schedules for SELECT to public
  using ((((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = revision_quiz_schedules.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND e.is_active))))));
create policy "svr_public_insert" on public.revision_quiz_schedules for INSERT to public
  with check ((((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_update" on public.revision_quiz_schedules for UPDATE to public
  using ((((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))))
  with check ((((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_delete" on public.revision_quiz_schedules for DELETE to public
  using ((((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))))));

drop policy "Admins manage reward items" on public.reward_items;
drop policy "View reward items" on public.reward_items;
create policy "svr_authenticated_select" on public.reward_items for SELECT to authenticated
  using ((engagement_is_admin())
    OR (true));
create policy "svr_authenticated_insert" on public.reward_items for INSERT to authenticated
  with check ((engagement_is_admin()));
create policy "svr_authenticated_update" on public.reward_items for UPDATE to authenticated
  using ((engagement_is_admin()))
  with check ((engagement_is_admin()));
create policy "svr_authenticated_delete" on public.reward_items for DELETE to authenticated
  using ((engagement_is_admin()));

drop policy "Admins manage rooms" on public.rooms;
drop policy "Signed-in users read rooms" on public.rooms;
create policy "svr_authenticated_select" on public.rooms for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (true));
create policy "svr_authenticated_insert" on public.rooms for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.rooms for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.rooms for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "Admins manage fee overrides" on public.student_fee_overrides;
drop policy "Families read own fee overrides" on public.student_fee_overrides;
create policy "svr_authenticated_select" on public.student_fee_overrides for SELECT to authenticated
  using (((get_auth_role() = 'admin'::user_role))
    OR (((student_id = ( SELECT auth.uid() AS uid)) OR is_parent_of(student_id))));
create policy "svr_authenticated_insert" on public.student_fee_overrides for INSERT to authenticated
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.student_fee_overrides for UPDATE to authenticated
  using (((get_auth_role() = 'admin'::user_role)))
  with check (((get_auth_role() = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.student_fee_overrides for DELETE to authenticated
  using (((get_auth_role() = 'admin'::user_role)));

drop policy "Staff write syllabus chapters" on public.syllabus_chapters;
drop policy "View syllabus chapters" on public.syllabus_chapters;
create policy "svr_authenticated_select" on public.syllabus_chapters for SELECT to authenticated
  using ((((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id)))
    OR (((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = syllabus_chapters.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND e.is_active))) OR is_parent_of_batch(batch_id))));
create policy "svr_authenticated_insert" on public.syllabus_chapters for INSERT to authenticated
  with check ((((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_update" on public.syllabus_chapters for UPDATE to authenticated
  using ((((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id))))
  with check ((((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id))));
create policy "svr_authenticated_delete" on public.syllabus_chapters for DELETE to authenticated
  using ((((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id))));

drop policy "Admins manage test papers" on public.test_papers;
drop policy "Parents view linked student test papers" on public.test_papers;
drop policy "Tutors manage own batch test papers" on public.test_papers;
create policy "svr_authenticated_select" on public.test_papers for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR ((is_parent_of(student_id) OR is_parent_of_batch(batch_id)))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid)))))));
create policy "svr_authenticated_insert" on public.test_papers for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid)))))));
create policy "svr_authenticated_update" on public.test_papers for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid)))))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid)))))));
create policy "svr_authenticated_delete" on public.test_papers for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid)))))));

drop policy "Admins can manage all test submissions" on public.test_submissions;
drop policy "Students can insert own test submissions" on public.test_submissions;
drop policy "Students can update own test submissions" on public.test_submissions;
drop policy "Students can view own test submissions" on public.test_submissions;
drop policy "Tutors can grade test submissions" on public.test_submissions;
drop policy "Tutors can view test submissions" on public.test_submissions;
create policy "svr_public_select" on public.test_submissions for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((student_id = ( SELECT auth.uid() AS uid)))
    OR ((EXISTS ( SELECT 1
   FROM (test_papers tp
     LEFT JOIN batch_tutors bt ON ((bt.batch_id = tp.batch_id)))
  WHERE ((tp.id = test_submissions.test_paper_id) AND ((bt.tutor_id = ( SELECT auth.uid() AS uid)) OR (tp.uploaded_by = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_insert" on public.test_submissions for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((student_id = ( SELECT auth.uid() AS uid))));
create policy "svr_public_update" on public.test_submissions for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((student_id = ( SELECT auth.uid() AS uid)) AND (grade IS NULL)))
    OR ((EXISTS ( SELECT 1
   FROM (test_papers tp
     LEFT JOIN batch_tutors bt ON ((bt.batch_id = tp.batch_id)))
  WHERE ((tp.id = test_submissions.test_paper_id) AND ((bt.tutor_id = ( SELECT auth.uid() AS uid)) OR (tp.uploaded_by = ( SELECT auth.uid() AS uid))))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR (((student_id = ( SELECT auth.uid() AS uid)) AND (grade IS NULL)))
    OR ((EXISTS ( SELECT 1
   FROM (test_papers tp
     LEFT JOIN batch_tutors bt ON ((bt.batch_id = tp.batch_id)))
  WHERE ((tp.id = test_submissions.test_paper_id) AND ((bt.tutor_id = ( SELECT auth.uid() AS uid)) OR (tp.uploaded_by = ( SELECT auth.uid() AS uid))))))));
create policy "svr_public_delete" on public.test_submissions for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins can manage all tuition timings" on public.tuition_timings;
drop policy "Authenticated users can view tuition timings" on public.tuition_timings;
create policy "svr_public_select" on public.tuition_timings for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
    OR ((( SELECT auth.role() AS role) = 'authenticated'::text)));
create policy "svr_public_insert" on public.tuition_timings for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_update" on public.tuition_timings for UPDATE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))))
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));
create policy "svr_public_delete" on public.tuition_timings for DELETE to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "Admins manage pay rules" on public.tutor_pay_rules;
drop policy "Tutors read own pay rules" on public.tutor_pay_rules;
create policy "svr_authenticated_select" on public.tutor_pay_rules for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
    OR ((tutor_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_insert" on public.tutor_pay_rules for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_update" on public.tutor_pay_rules for UPDATE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "svr_authenticated_delete" on public.tutor_pay_rules for DELETE to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));

drop policy "activity_owner" on public.user_activity;
drop policy "activity_staff" on public.user_activity;
drop policy "activity_student_peers" on public.user_activity;
create policy "svr_authenticated_select" on public.user_activity for SELECT to authenticated
  using (((user_id = ( SELECT auth.uid() AS uid)))
    OR (((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = user_activity.user_id) AND (p.show_online_status IS DISTINCT FROM false)))) AND ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR ((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = user_activity.user_id) AND e.is_active AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))))
    OR (((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = user_activity.user_id) AND (p.show_online_status IS DISTINCT FROM false)))) AND (teaches_my_batch(user_id) OR has_message_with(user_id)))));
create policy "svr_authenticated_insert" on public.user_activity for INSERT to authenticated
  with check (((user_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_update" on public.user_activity for UPDATE to authenticated
  using (((user_id = ( SELECT auth.uid() AS uid))))
  with check (((user_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_delete" on public.user_activity for DELETE to authenticated
  using (((user_id = ( SELECT auth.uid() AS uid))));

drop policy "Admins manage challenges" on public.weekly_challenges;
drop policy "View challenges" on public.weekly_challenges;
create policy "svr_authenticated_select" on public.weekly_challenges for SELECT to authenticated
  using ((engagement_is_admin())
    OR (true));
create policy "svr_authenticated_insert" on public.weekly_challenges for INSERT to authenticated
  with check ((engagement_is_admin()));
create policy "svr_authenticated_update" on public.weekly_challenges for UPDATE to authenticated
  using ((engagement_is_admin()))
  with check ((engagement_is_admin()));
create policy "svr_authenticated_delete" on public.weekly_challenges for DELETE to authenticated
  using ((engagement_is_admin()));

do $check$
declare
  who record;
  fingerprint text := '';
  account_result text;
begin
  for who in select id from public.profiles order by id loop
    perform set_config('request.jwt.claims', json_build_object('sub',who.id,'role','authenticated')::text,true);
    set local role authenticated;
    select md5(concat_ws('|',(select md5(coalesce(string_agg(row(id)::text,',' order by id),'')) from public.access_logs),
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
    raise exception 'Read visibility changed. Roll back.';
  end if;
end $$;
