begin;
set local lock_timeout='2s';
set local search_path=public, pg_catalog;
drop policy "svr_public_select" on public.access_logs;
create policy "Admins can view all access logs" on public.access_logs for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Users can view own access logs" on public.access_logs for SELECT to public
  using ((user_id = auth.uid()));

drop policy "svr_public_select" on public.analytics_daily;
drop policy "svr_public_insert" on public.analytics_daily;
drop policy "svr_public_update" on public.analytics_daily;
drop policy "svr_public_delete" on public.analytics_daily;
create policy "Admins can manage analytics" on public.analytics_daily for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Admins can view analytics" on public.analytics_daily for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));

drop policy "svr_public_select" on public.app_release;
drop policy "svr_public_insert" on public.app_release;
drop policy "svr_public_update" on public.app_release;
drop policy "svr_public_delete" on public.app_release;
create policy "Admins manage app release" on public.app_release for ALL to public
  using ((get_auth_role() = 'admin'::user_role))
  with check ((get_auth_role() = 'admin'::user_role));
create policy "Anyone reads app release" on public.app_release for SELECT to public
  using (true);

drop policy "svr_authenticated_select" on public.approval_requests;
drop policy "svr_authenticated_insert" on public.approval_requests;
drop policy "svr_authenticated_update" on public.approval_requests;
create policy "Owner decides approval requests" on public.approval_requests for UPDATE to authenticated
  using (( SELECT is_full_admin() AS is_full_admin))
  with check (( SELECT is_full_admin() AS is_full_admin));
create policy "Read approval requests" on public.approval_requests for SELECT to authenticated
  using ((( SELECT is_full_admin() AS is_full_admin) OR (requested_by = ( SELECT auth.uid() AS uid))));
create policy "Requester cancels approval requests" on public.approval_requests for UPDATE to authenticated
  using (((requested_by = ( SELECT auth.uid() AS uid)) AND (status = 'pending'::text)))
  with check (((requested_by = ( SELECT auth.uid() AS uid)) AND (status = ANY (ARRAY['pending'::text, 'cancelled'::text]))));
create policy "Staff file approval requests" on public.approval_requests for INSERT to authenticated
  with check (((( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])) AND (requested_by = ( SELECT auth.uid() AS uid)) AND (status = 'pending'::text) AND (decided_by IS NULL) AND (decided_at IS NULL) AND (result IS NULL)));

drop policy "svr_public_select" on public.attendance;
drop policy "svr_public_insert" on public.attendance;
drop policy "svr_public_update" on public.attendance;
drop policy "svr_public_delete" on public.attendance;
create policy "Admins manage attendance" on public.attendance for ALL to public
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Parents can view linked student attendance" on public.attendance for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM parent_student ps
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (ps.student_id = attendance.student_id)))));
create policy "Students can view own attendance" on public.attendance for SELECT to public
  using ((student_id = ( SELECT auth.uid() AS uid)));
create policy "Users can view relevant attendance" on public.attendance for SELECT to public
  using (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));

drop policy "svr_public_select" on public.attendance_history;
create policy "Admins can view all attendance history" on public.attendance_history for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Tutors can view attendance history" on public.attendance_history for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'tutor'::user_role)))));

drop policy "svr_public_select" on public.batch_live_settings;
drop policy "svr_public_insert" on public.batch_live_settings;
drop policy "svr_public_update" on public.batch_live_settings;
drop policy "svr_public_delete" on public.batch_live_settings;
create policy "Admins manage live settings" on public.batch_live_settings for ALL to public
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Members view live settings" on public.batch_live_settings for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = batch_live_settings.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true)))) OR is_parent_of_batch(batch_id)));
create policy "Tutors manage own batch live settings" on public.batch_live_settings for ALL to public
  using (is_tutor_of_batch(batch_id))
  with check (is_tutor_of_batch(batch_id));

drop policy "svr_public_select" on public.batch_materials;
drop policy "svr_public_insert" on public.batch_materials;
drop policy "svr_public_update" on public.batch_materials;
drop policy "svr_public_delete" on public.batch_materials;
create policy "Admins manage batch materials" on public.batch_materials for ALL to public
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Students view batch materials" on public.batch_materials for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = batch_materials.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true)))) OR (EXISTS ( SELECT 1
   FROM (parent_student ps
     JOIN enrollments e ON (((e.student_id = ps.student_id) AND (e.is_active = true))))
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (e.batch_id = batch_materials.batch_id))))));
create policy "Tutors manage own batch materials" on public.batch_materials for ALL to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = batch_materials.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (uploaded_by = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = batch_materials.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))));

drop policy "svr_public_select" on public.batch_tutors;
drop policy "svr_public_insert" on public.batch_tutors;
drop policy "svr_public_update" on public.batch_tutors;
drop policy "svr_public_delete" on public.batch_tutors;
create policy "Admins can manage batch tutors" on public.batch_tutors for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Users can view batch tutors" on public.batch_tutors for SELECT to public
  using (true);

drop policy "svr_public_select" on public.batches;
drop policy "svr_public_insert" on public.batches;
drop policy "svr_public_update" on public.batches;
drop policy "svr_public_delete" on public.batches;
create policy "Admins can manage batches" on public.batches for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Anyone can view active batches" on public.batches for SELECT to public
  using (((is_active = true) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "svr_authenticated_select" on public.certificates;
drop policy "svr_authenticated_insert" on public.certificates;
drop policy "svr_authenticated_update" on public.certificates;
drop policy "svr_authenticated_delete" on public.certificates;
create policy "Admins manage certificates" on public.certificates for ALL to authenticated
  using (engagement_is_admin())
  with check (engagement_is_admin());
create policy "View certificates" on public.certificates for SELECT to authenticated
  using (engagement_can_view(student_id));

drop policy "svr_public_select" on public.chat_settings;
drop policy "svr_public_insert" on public.chat_settings;
drop policy "svr_public_update" on public.chat_settings;
drop policy "svr_public_delete" on public.chat_settings;
create policy "Admins can manage chat settings" on public.chat_settings for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Anyone can view chat settings" on public.chat_settings for SELECT to public
  using (true);

drop policy "svr_authenticated_select" on public.chat_timers;
drop policy "svr_authenticated_insert" on public.chat_timers;
drop policy "svr_authenticated_update" on public.chat_timers;
drop policy "svr_authenticated_delete" on public.chat_timers;
create policy "Student reads own chat timers" on public.chat_timers for SELECT to authenticated
  using ((student_id = ( SELECT auth.uid() AS uid)));
create policy "Tutor manages own chat timers" on public.chat_timers for ALL to authenticated
  using ((tutor_id = ( SELECT auth.uid() AS uid)))
  with check ((tutor_id = ( SELECT auth.uid() AS uid)));

drop policy "svr_public_select" on public.chat_windows;
drop policy "svr_public_insert" on public.chat_windows;
drop policy "svr_public_update" on public.chat_windows;
drop policy "svr_public_delete" on public.chat_windows;
create policy "Admins can manage chat windows" on public.chat_windows for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Anyone can view chat windows" on public.chat_windows for SELECT to public
  using (true);

drop policy "svr_public_select" on public.doubt_faqs;
drop policy "svr_public_insert" on public.doubt_faqs;
drop policy "svr_public_update" on public.doubt_faqs;
drop policy "svr_public_delete" on public.doubt_faqs;
create policy "Tutors manage batch FAQs" on public.doubt_faqs for ALL to public
  using (((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))
  with check (((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))));
create policy "View batch FAQs" on public.doubt_faqs for SELECT to public
  using (((get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = doubt_faqs.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = doubt_faqs.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND e.is_active))) OR (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN parent_student ps ON ((ps.student_id = e.student_id)))
  WHERE ((e.batch_id = doubt_faqs.batch_id) AND e.is_active AND (ps.parent_id = ( SELECT auth.uid() AS uid)))))));

drop policy "svr_public_select" on public.enrollments;
drop policy "svr_public_insert" on public.enrollments;
drop policy "svr_public_update" on public.enrollments;
drop policy "svr_public_delete" on public.enrollments;
create policy "Admins can manage enrollments" on public.enrollments for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Users can view relevant enrollments" on public.enrollments for SELECT to public
  using (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));

drop policy "svr_authenticated_select" on public.exams;
drop policy "svr_authenticated_insert" on public.exams;
drop policy "svr_authenticated_update" on public.exams;
drop policy "svr_authenticated_delete" on public.exams;
create policy "Admins manage exams" on public.exams for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Tutors manage own batch exams" on public.exams for ALL to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)));

drop policy "svr_public_select" on public.export_jobs;
drop policy "svr_public_insert" on public.export_jobs;
create policy "Admins can create export jobs" on public.export_jobs for INSERT to public
  with check ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Admins can view all export jobs" on public.export_jobs for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Users can view own export jobs" on public.export_jobs for SELECT to public
  using ((requested_by = auth.uid()));

drop policy "svr_authenticated_select" on public.fee_plans;
drop policy "svr_authenticated_insert" on public.fee_plans;
drop policy "svr_authenticated_update" on public.fee_plans;
drop policy "svr_authenticated_delete" on public.fee_plans;
create policy "Admins manage fee plans" on public.fee_plans for ALL to authenticated
  using ((get_auth_role() = 'admin'::user_role))
  with check ((get_auth_role() = 'admin'::user_role));
create policy "Batch members read fee plans" on public.fee_plans for SELECT to authenticated
  using ((is_tutor_of_batch(batch_id) OR is_parent_of_batch(batch_id) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = fee_plans.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)))))));

drop policy "svr_authenticated_select" on public.fee_rules;
drop policy "svr_authenticated_insert" on public.fee_rules;
drop policy "svr_authenticated_update" on public.fee_rules;
drop policy "svr_authenticated_delete" on public.fee_rules;
create policy "Admins manage fee rules" on public.fee_rules for ALL to authenticated
  using ((get_auth_role() = 'admin'::user_role))
  with check ((get_auth_role() = 'admin'::user_role));
create policy "Signed-in users read fee rules" on public.fee_rules for SELECT to authenticated
  using (true);

drop policy "svr_public_select" on public.file_limits;
drop policy "svr_public_insert" on public.file_limits;
drop policy "svr_public_update" on public.file_limits;
drop policy "svr_public_delete" on public.file_limits;
create policy "Admins can manage file limits" on public.file_limits for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Anyone can view file limits" on public.file_limits for SELECT to public
  using (true);

drop policy "svr_public_select" on public.file_uploads;
drop policy "svr_public_insert" on public.file_uploads;
create policy "Admins can view all uploads" on public.file_uploads for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Users can insert own uploads" on public.file_uploads for INSERT to public
  with check ((uploaded_by = auth.uid()));
create policy "Users can view own uploads" on public.file_uploads for SELECT to public
  using ((uploaded_by = auth.uid()));

drop policy "svr_authenticated_select" on public.holidays;
drop policy "svr_authenticated_insert" on public.holidays;
drop policy "svr_authenticated_update" on public.holidays;
drop policy "svr_authenticated_delete" on public.holidays;
create policy "Admins manage holidays" on public.holidays for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Signed-in users read holidays" on public.holidays for SELECT to authenticated
  using (true);

drop policy "svr_authenticated_select" on public.homework;
drop policy "svr_authenticated_insert" on public.homework;
drop policy "svr_authenticated_update" on public.homework;
drop policy "svr_authenticated_delete" on public.homework;
create policy "Admins manage homework" on public.homework for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Parents view linked student homework" on public.homework for SELECT to authenticated
  using (
CASE
    WHEN (student_id IS NULL) THEN is_parent_of_batch(batch_id)
    ELSE is_parent_of(student_id)
END);
create policy "Tutors manage own batch homework" on public.homework for ALL to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)));

drop policy "svr_public_select" on public.homework_submissions;
drop policy "svr_public_insert" on public.homework_submissions;
drop policy "svr_public_update" on public.homework_submissions;
drop policy "svr_public_delete" on public.homework_submissions;
create policy "Students can submit homework" on public.homework_submissions for INSERT to public
  with check ((student_id = ( SELECT auth.uid() AS uid)));
create policy "Students can update own submissions" on public.homework_submissions for UPDATE to public
  using ((student_id = ( SELECT auth.uid() AS uid)));
create policy "Tutors and admins can manage submissions" on public.homework_submissions for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))));
create policy "Users can view relevant submissions" on public.homework_submissions for SELECT to public
  using (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));

drop policy "svr_public_select" on public.live_class_attendance;
drop policy "svr_public_insert" on public.live_class_attendance;
drop policy "svr_public_update" on public.live_class_attendance;
create policy "Students can update their own attendance" on public.live_class_attendance for UPDATE to public
  using ((student_id = auth.uid()))
  with check ((student_id = auth.uid()));
create policy "Students can update their own attendance (left_at)" on public.live_class_attendance for UPDATE to public
  using ((student_id = auth.uid()))
  with check ((student_id = auth.uid()));
create policy "Students record own live join" on public.live_class_attendance for INSERT to public
  with check (((student_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM (live_classes lc
     JOIN enrollments e ON (((e.batch_id = lc.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true))))
  WHERE ((lc.id = live_class_attendance.live_class_id) AND (lc.status = ANY (ARRAY['live'::text, 'active'::text])))))));
create policy "View live joins" on public.live_class_attendance for SELECT to public
  using (((student_id = ( SELECT auth.uid() AS uid)) OR (( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR is_parent_of(student_id) OR (EXISTS ( SELECT 1
   FROM live_classes lc
  WHERE ((lc.id = live_class_attendance.live_class_id) AND is_tutor_of_batch(lc.batch_id))))));

drop policy "svr_public_select" on public.live_classes;
drop policy "svr_public_insert" on public.live_classes;
drop policy "svr_public_update" on public.live_classes;
drop policy "svr_public_delete" on public.live_classes;
create policy "Admins manage live classes" on public.live_classes for ALL to public
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Members view batch live classes" on public.live_classes for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = live_classes.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true)))) OR is_parent_of_batch(batch_id)));
create policy "Tutors manage batch live classes" on public.live_classes for ALL to public
  using (is_tutor_of_batch(batch_id))
  with check (is_tutor_of_batch(batch_id));

drop policy "svr_authenticated_select" on public.marketing_consents;
drop policy "svr_authenticated_insert" on public.marketing_consents;
drop policy "svr_authenticated_update" on public.marketing_consents;
drop policy "svr_authenticated_delete" on public.marketing_consents;
create policy "Admins manage marketing consent" on public.marketing_consents for ALL to authenticated
  using (engagement_is_admin())
  with check (engagement_is_admin());
create policy "View marketing consent" on public.marketing_consents for SELECT to authenticated
  using (engagement_can_view(student_id));

drop policy "svr_public_select" on public.marks;
drop policy "svr_public_insert" on public.marks;
drop policy "svr_public_update" on public.marks;
drop policy "svr_public_delete" on public.marks;
create policy "Parents can view linked student marks" on public.marks for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM parent_student ps
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (ps.student_id = marks.student_id)))));
create policy "Tutors and admins can manage marks" on public.marks for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))));
create policy "Users can view relevant marks" on public.marks for SELECT to public
  using (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))))));

drop policy "svr_public_select" on public.marks_history;
create policy "Admins can view all marks history" on public.marks_history for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Students can view own marks history" on public.marks_history for SELECT to public
  using ((student_id = auth.uid()));
create policy "Tutors can view marks history" on public.marks_history for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'tutor'::user_role)))));

drop policy "svr_public_select" on public.message_templates;
drop policy "svr_public_insert" on public.message_templates;
drop policy "svr_public_update" on public.message_templates;
drop policy "svr_public_delete" on public.message_templates;
create policy "Admins manage templates" on public.message_templates for ALL to public
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Staff read templates" on public.message_templates for SELECT to public
  using ((( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])));

drop policy "svr_public_select" on public.messages;
drop policy "svr_public_insert" on public.messages;
drop policy "svr_public_update" on public.messages;
create policy "Users can send messages" on public.messages for INSERT to public
  with check ((sender_id = ( SELECT auth.uid() AS uid)));
create policy "Users can update own messages" on public.messages for UPDATE to public
  using (((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid))));
create policy "Users can view own messages" on public.messages for SELECT to public
  using (((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid))));
create policy "Users can view their own messages" on public.messages for SELECT to public
  using (((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid))));

drop policy "svr_public_select" on public.notification_dispatch_log;
create policy "Admins can read notification dispatch logs" on public.notification_dispatch_log for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));

drop policy "svr_public_select" on public.offline_queue_sync_logs;
drop policy "svr_public_insert" on public.offline_queue_sync_logs;
drop policy "svr_public_update" on public.offline_queue_sync_logs;
drop policy "svr_public_delete" on public.offline_queue_sync_logs;
create policy "Admins can manage sync logs" on public.offline_queue_sync_logs for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Users can view own sync logs" on public.offline_queue_sync_logs for SELECT to public
  using (((user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "svr_public_select" on public.parent_student;
drop policy "svr_public_insert" on public.parent_student;
drop policy "svr_public_update" on public.parent_student;
drop policy "svr_public_delete" on public.parent_student;
create policy "Admins can manage parent-student links" on public.parent_student for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Parents can view their linked students" on public.parent_student for SELECT to public
  using (((parent_id = ( SELECT auth.uid() AS uid)) OR (student_id = ( SELECT auth.uid() AS uid))));

drop policy "svr_public_select" on public.payment_events;
create policy "Admins can view all payment events" on public.payment_events for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::user_role)))));
create policy "Students can view own payment events" on public.payment_events for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM payments p
  WHERE ((p.id = payment_events.payment_id) AND (p.student_id = auth.uid())))));

drop policy "svr_public_select" on public.payments;
drop policy "svr_public_insert" on public.payments;
drop policy "svr_public_update" on public.payments;
drop policy "svr_public_delete" on public.payments;
create policy "Admins can manage payments" on public.payments for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Parents can view linked student payments" on public.payments for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM parent_student ps
  WHERE ((ps.parent_id = ( SELECT auth.uid() AS uid)) AND (ps.student_id = payments.student_id)))));
create policy "Tutors can record batch student payments" on public.payments for INSERT to public
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (paid_by = ( SELECT auth.uid() AS uid)) AND (verified_by IS NULL) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))));
create policy "Tutors can update batch student payments" on public.payments for UPDATE to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (status = ANY (ARRAY['paid'::payment_status, 'pending'::payment_status, 'failed'::payment_status])) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))));
create policy "Tutors can view batch student payments" on public.payments for SELECT to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = payments.student_id) AND (e.is_active = true) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))));
create policy "Users can view relevant payments" on public.payments for SELECT to public
  using (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role))))));

drop policy "svr_authenticated_select" on public.payroll_lines;
drop policy "svr_authenticated_insert" on public.payroll_lines;
drop policy "svr_authenticated_update" on public.payroll_lines;
drop policy "svr_authenticated_delete" on public.payroll_lines;
create policy "Admins manage payroll lines" on public.payroll_lines for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Tutors read own payslips" on public.payroll_lines for SELECT to authenticated
  using (((tutor_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM payroll_runs r
  WHERE ((r.id = payroll_lines.run_id) AND (r.status <> 'draft'::text))))));

drop policy "svr_authenticated_select" on public.payroll_runs;
drop policy "svr_authenticated_insert" on public.payroll_runs;
drop policy "svr_authenticated_update" on public.payroll_runs;
drop policy "svr_authenticated_delete" on public.payroll_runs;
create policy "Admins manage payroll runs" on public.payroll_runs for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Tutors read released payroll runs" on public.payroll_runs for SELECT to authenticated
  using (((status <> 'draft'::text) AND (( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role)));

drop policy "svr_authenticated_select" on public.profiles;
drop policy "svr_authenticated_insert" on public.profiles;
drop policy "svr_authenticated_update" on public.profiles;
drop policy "svr_authenticated_delete" on public.profiles;
create policy "Profiles delete admin only" on public.profiles for DELETE to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Profiles insert self or admin" on public.profiles for INSERT to authenticated
  with check (((( SELECT auth.uid() AS uid) = id) OR (( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role)));
create policy "Profiles select all for admin" on public.profiles for SELECT to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Profiles select chat peers" on public.profiles for SELECT to authenticated
  using (has_message_with(id));
create policy "Profiles select linked children for parent" on public.profiles for SELECT to authenticated
  using (is_parent_of(id));
create policy "Profiles select my tutors for student" on public.profiles for SELECT to authenticated
  using (teaches_my_batch(id));
create policy "Profiles select own" on public.profiles for SELECT to authenticated
  using ((id = ( SELECT auth.uid() AS uid)));
create policy "Profiles select students for staff" on public.profiles for SELECT to authenticated
  using (((role = 'student'::user_role) AND (( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))));
create policy "Profiles update all for admin" on public.profiles for UPDATE to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Profiles update own" on public.profiles for UPDATE to authenticated
  using ((id = ( SELECT auth.uid() AS uid)))
  with check ((id = ( SELECT auth.uid() AS uid)));

drop policy "svr_public_select" on public.push_subscriptions;
drop policy "svr_public_insert" on public.push_subscriptions;
drop policy "svr_public_update" on public.push_subscriptions;
drop policy "svr_public_delete" on public.push_subscriptions;
create policy "Service role can manage push subscriptions" on public.push_subscriptions for ALL to public
  using ((( SELECT auth.role() AS role) = 'service_role'::text));
create policy "Users can delete own push subscription" on public.push_subscriptions for DELETE to public
  using ((auth.uid() = user_id));
create policy "Users can insert own push subscription" on public.push_subscriptions for INSERT to public
  with check ((auth.uid() = user_id));
create policy "Users can manage own push subscriptions" on public.push_subscriptions for ALL to public
  using ((user_id = ( SELECT auth.uid() AS uid)))
  with check ((user_id = ( SELECT auth.uid() AS uid)));
create policy "Users can read own push subscription" on public.push_subscriptions for SELECT to public
  using ((auth.uid() = user_id));
create policy "Users can update own push subscription" on public.push_subscriptions for UPDATE to public
  using ((auth.uid() = user_id));

drop policy "svr_authenticated_select" on public.question_paper_assignments;
drop policy "svr_authenticated_insert" on public.question_paper_assignments;
drop policy "svr_authenticated_update" on public.question_paper_assignments;
drop policy "svr_authenticated_delete" on public.question_paper_assignments;
create policy "Admins manage question paper assignments" on public.question_paper_assignments for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Students view own question paper assignments" on public.question_paper_assignments for SELECT to authenticated
  using (((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = question_paper_assignments.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND (e.is_active = true))))));
create policy "Tutors view batch question paper assignments" on public.question_paper_assignments for SELECT to authenticated
  using (is_tutor_of_batch(batch_id));

drop policy "svr_authenticated_select" on public.question_paper_folders;
drop policy "svr_authenticated_insert" on public.question_paper_folders;
drop policy "svr_authenticated_update" on public.question_paper_folders;
drop policy "svr_authenticated_delete" on public.question_paper_folders;
create policy "Admins manage question paper folders" on public.question_paper_folders for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "View assigned question paper folders" on public.question_paper_folders for SELECT to authenticated
  using ((EXISTS ( SELECT 1
   FROM question_paper_assignments a
  WHERE (a.folder_id = question_paper_folders.id))));

drop policy "svr_public_select" on public.revision_quiz_schedules;
drop policy "svr_public_insert" on public.revision_quiz_schedules;
drop policy "svr_public_update" on public.revision_quiz_schedules;
drop policy "svr_public_delete" on public.revision_quiz_schedules;
create policy "Staff manage revision schedules" on public.revision_quiz_schedules for ALL to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))));
create policy "View revision schedules" on public.revision_quiz_schedules for SELECT to public
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (EXISTS ( SELECT 1
   FROM batch_tutors bt
  WHERE ((bt.batch_id = revision_quiz_schedules.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = revision_quiz_schedules.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND e.is_active)))));

drop policy "svr_authenticated_select" on public.reward_items;
drop policy "svr_authenticated_insert" on public.reward_items;
drop policy "svr_authenticated_update" on public.reward_items;
drop policy "svr_authenticated_delete" on public.reward_items;
create policy "Admins manage reward items" on public.reward_items for ALL to authenticated
  using (engagement_is_admin())
  with check (engagement_is_admin());
create policy "View reward items" on public.reward_items for SELECT to authenticated
  using (true);

drop policy "svr_authenticated_select" on public.rooms;
drop policy "svr_authenticated_insert" on public.rooms;
drop policy "svr_authenticated_update" on public.rooms;
drop policy "svr_authenticated_delete" on public.rooms;
create policy "Admins manage rooms" on public.rooms for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Signed-in users read rooms" on public.rooms for SELECT to authenticated
  using (true);

drop policy "svr_authenticated_select" on public.student_fee_overrides;
drop policy "svr_authenticated_insert" on public.student_fee_overrides;
drop policy "svr_authenticated_update" on public.student_fee_overrides;
drop policy "svr_authenticated_delete" on public.student_fee_overrides;
create policy "Admins manage fee overrides" on public.student_fee_overrides for ALL to authenticated
  using ((get_auth_role() = 'admin'::user_role))
  with check ((get_auth_role() = 'admin'::user_role));
create policy "Families read own fee overrides" on public.student_fee_overrides for SELECT to authenticated
  using (((student_id = ( SELECT auth.uid() AS uid)) OR is_parent_of(student_id)));

drop policy "svr_authenticated_select" on public.syllabus_chapters;
drop policy "svr_authenticated_insert" on public.syllabus_chapters;
drop policy "svr_authenticated_update" on public.syllabus_chapters;
drop policy "svr_authenticated_delete" on public.syllabus_chapters;
create policy "Staff write syllabus chapters" on public.syllabus_chapters for ALL to authenticated
  using (((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id)))
  with check (((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id)));
create policy "View syllabus chapters" on public.syllabus_chapters for SELECT to authenticated
  using (((get_auth_role() = 'admin'::user_role) OR is_tutor_of_batch(batch_id) OR (EXISTS ( SELECT 1
   FROM enrollments e
  WHERE ((e.batch_id = syllabus_chapters.batch_id) AND (e.student_id = ( SELECT auth.uid() AS uid)) AND e.is_active))) OR is_parent_of_batch(batch_id)));

drop policy "svr_authenticated_select" on public.test_papers;
drop policy "svr_authenticated_insert" on public.test_papers;
drop policy "svr_authenticated_update" on public.test_papers;
drop policy "svr_authenticated_delete" on public.test_papers;
create policy "Admins manage test papers" on public.test_papers for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Parents view linked student test papers" on public.test_papers for SELECT to authenticated
  using ((is_parent_of(student_id) OR is_parent_of_batch(batch_id)));
create policy "Tutors manage own batch test papers" on public.test_papers for ALL to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid))))))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid))))));

drop policy "svr_public_select" on public.test_submissions;
drop policy "svr_public_insert" on public.test_submissions;
drop policy "svr_public_update" on public.test_submissions;
drop policy "svr_public_delete" on public.test_submissions;
create policy "Admins can manage all test submissions" on public.test_submissions for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Students can insert own test submissions" on public.test_submissions for INSERT to public
  with check ((student_id = ( SELECT auth.uid() AS uid)));
create policy "Students can update own test submissions" on public.test_submissions for UPDATE to public
  using (((student_id = ( SELECT auth.uid() AS uid)) AND (grade IS NULL)));
create policy "Students can view own test submissions" on public.test_submissions for SELECT to public
  using ((student_id = ( SELECT auth.uid() AS uid)));
create policy "Tutors can grade test submissions" on public.test_submissions for UPDATE to public
  using ((EXISTS ( SELECT 1
   FROM (test_papers tp
     LEFT JOIN batch_tutors bt ON ((bt.batch_id = tp.batch_id)))
  WHERE ((tp.id = test_submissions.test_paper_id) AND ((bt.tutor_id = ( SELECT auth.uid() AS uid)) OR (tp.uploaded_by = ( SELECT auth.uid() AS uid)))))))
  with check ((EXISTS ( SELECT 1
   FROM (test_papers tp
     LEFT JOIN batch_tutors bt ON ((bt.batch_id = tp.batch_id)))
  WHERE ((tp.id = test_submissions.test_paper_id) AND ((bt.tutor_id = ( SELECT auth.uid() AS uid)) OR (tp.uploaded_by = ( SELECT auth.uid() AS uid)))))));
create policy "Tutors can view test submissions" on public.test_submissions for SELECT to public
  using ((EXISTS ( SELECT 1
   FROM (test_papers tp
     LEFT JOIN batch_tutors bt ON ((bt.batch_id = tp.batch_id)))
  WHERE ((tp.id = test_submissions.test_paper_id) AND ((bt.tutor_id = ( SELECT auth.uid() AS uid)) OR (tp.uploaded_by = ( SELECT auth.uid() AS uid)))))));

drop policy "svr_public_select" on public.tuition_timings;
drop policy "svr_public_insert" on public.tuition_timings;
drop policy "svr_public_update" on public.tuition_timings;
drop policy "svr_public_delete" on public.tuition_timings;
create policy "Admins can manage all tuition timings" on public.tuition_timings for ALL to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "Authenticated users can view tuition timings" on public.tuition_timings for SELECT to public
  using ((( SELECT auth.role() AS role) = 'authenticated'::text));

drop policy "svr_authenticated_select" on public.tutor_pay_rules;
drop policy "svr_authenticated_insert" on public.tutor_pay_rules;
drop policy "svr_authenticated_update" on public.tutor_pay_rules;
drop policy "svr_authenticated_delete" on public.tutor_pay_rules;
create policy "Admins manage pay rules" on public.tutor_pay_rules for ALL to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role))
  with check ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "Tutors read own pay rules" on public.tutor_pay_rules for SELECT to authenticated
  using ((tutor_id = ( SELECT auth.uid() AS uid)));

drop policy "svr_authenticated_select" on public.user_activity;
drop policy "svr_authenticated_insert" on public.user_activity;
drop policy "svr_authenticated_update" on public.user_activity;
drop policy "svr_authenticated_delete" on public.user_activity;
create policy "activity_owner" on public.user_activity for ALL to authenticated
  using ((user_id = ( SELECT auth.uid() AS uid)))
  with check ((user_id = ( SELECT auth.uid() AS uid)));
create policy "activity_staff" on public.user_activity for SELECT to authenticated
  using (((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = user_activity.user_id) AND (p.show_online_status IS DISTINCT FROM false)))) AND ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR ((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (EXISTS ( SELECT 1
   FROM (enrollments e
     JOIN batch_tutors bt ON ((bt.batch_id = e.batch_id)))
  WHERE ((e.student_id = user_activity.user_id) AND e.is_active AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))));
create policy "activity_student_peers" on public.user_activity for SELECT to authenticated
  using (((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = user_activity.user_id) AND (p.show_online_status IS DISTINCT FROM false)))) AND (teaches_my_batch(user_id) OR has_message_with(user_id))));

drop policy "svr_authenticated_select" on public.weekly_challenges;
drop policy "svr_authenticated_insert" on public.weekly_challenges;
drop policy "svr_authenticated_update" on public.weekly_challenges;
drop policy "svr_authenticated_delete" on public.weekly_challenges;
create policy "Admins manage challenges" on public.weekly_challenges for ALL to authenticated
  using (engagement_is_admin())
  with check (engagement_is_admin());
create policy "View challenges" on public.weekly_challenges for SELECT to authenticated
  using (true);

commit;
