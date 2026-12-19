begin;
set local lock_timeout='2s';
set local search_path=public, pg_catalog;
drop policy "svr_authenticated_insert" on public.doubt_replies;
drop policy "svr_authenticated_select" on public.enrollments;
drop policy "svr_authenticated_select" on public.exams;
drop policy "svr_authenticated_select" on public.homework;
drop policy "svr_authenticated_select" on public.messages;
drop policy "svr_authenticated_select" on public.notifications;
drop policy "svr_authenticated_insert" on public.notifications;
drop policy "svr_authenticated_update" on public.notifications;
drop policy "svr_authenticated_select" on public.profiles;
drop policy "svr_authenticated_select" on public.test_papers;
drop policy "svr_authenticated_select" on public.tuition_timings;
drop policy "svr_authenticated_insert" on public.tuition_timings;
drop policy "svr_authenticated_update" on public.tuition_timings;
drop policy "svr_authenticated_delete" on public.tuition_timings;
create policy "Post doubt replies" on public.doubt_replies for INSERT to public
  with check (((sender_id = ( SELECT auth.uid() AS uid)) AND (is_ai = false) AND (EXISTS ( SELECT 1
   FROM doubts d
  WHERE (d.id = doubt_replies.doubt_id)))));
create policy "Users insert replies on accessible doubts" on public.doubt_replies for INSERT to authenticated
  with check (((sender_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM doubts d
  WHERE ((d.id = doubt_replies.doubt_id) AND ((d.student_id = ( SELECT auth.uid() AS uid)) OR (get_auth_role() = 'admin'::user_role) OR (EXISTS ( SELECT 1
           FROM batch_tutors bt
          WHERE ((bt.batch_id = d.batch_id) AND (bt.tutor_id = ( SELECT auth.uid() AS uid)))))))))));
create policy "Parents view linked student enrollments" on public.enrollments for SELECT to authenticated
  using (is_parent_of(student_id));
create policy "svr_public_select" on public.enrollments for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))) OR ((student_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))))));
create policy "Users can view exams" on public.exams for SELECT to public
  using (true);
create policy "svr_authenticated_select" on public.exams for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR ((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "Users can view homework" on public.homework for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))) OR ((student_id IS NULL) AND (EXISTS ( SELECT 1
   FROM enrollments
  WHERE ((enrollments.student_id = ( SELECT auth.uid() AS uid)) AND (enrollments.batch_id = homework.batch_id) AND (enrollments.is_active = true))))) OR (student_id = ( SELECT auth.uid() AS uid))));
create policy "svr_authenticated_select" on public.homework for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR
CASE
    WHEN (student_id IS NULL) THEN is_parent_of_batch(batch_id)
    ELSE is_parent_of(student_id)
END OR ((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id))));
create policy "Admins view all messages" on public.messages for SELECT to authenticated
  using ((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role));
create policy "svr_public_select" on public.messages for SELECT to public
  using (((sender_id = ( SELECT auth.uid() AS uid)) OR (receiver_id = ( SELECT auth.uid() AS uid))));
create policy "Staff insert notifications" on public.notifications for INSERT to authenticated
  with check ((( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])));
create policy "Tutors and admins can insert notifications" on public.notifications for INSERT to public
  with check (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))) OR (( SELECT auth.role() AS role) = 'service_role'::text)));
create policy "Users can update own notifications" on public.notifications for UPDATE to public
  using ((user_id = ( SELECT auth.uid() AS uid)))
  with check ((user_id = ( SELECT auth.uid() AS uid)));
create policy "Users can view own notifications" on public.notifications for SELECT to public
  using ((user_id = ( SELECT auth.uid() AS uid)));
create policy "Users update own notifications" on public.notifications for UPDATE to authenticated
  using ((user_id = ( SELECT auth.uid() AS uid)));
create policy "Users view own notifications" on public.notifications for SELECT to authenticated
  using ((user_id = ( SELECT auth.uid() AS uid)));
create policy "Users can view own profile" on public.profiles for SELECT to public
  using ((id = ( SELECT auth.uid() AS uid)));
create policy "svr_authenticated_select" on public.profiles for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR has_message_with(id) OR is_parent_of(id) OR teaches_my_batch(id) OR (id = ( SELECT auth.uid() AS uid)) OR ((role = 'student'::user_role) AND (( SELECT get_auth_role() AS get_auth_role) = ANY (ARRAY['admin'::user_role, 'tutor'::user_role])))));
create policy "Users can view test papers" on public.test_papers for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = ANY (ARRAY['admin'::user_role, 'tutor'::user_role]))))) OR (EXISTS ( SELECT 1
   FROM enrollments
  WHERE ((enrollments.student_id = ( SELECT auth.uid() AS uid)) AND (enrollments.batch_id = test_papers.batch_id))))));
create policy "svr_authenticated_select" on public.test_papers for SELECT to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'admin'::user_role) OR (is_parent_of(student_id) OR is_parent_of_batch(batch_id)) OR ((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND (is_tutor_of_batch(batch_id) OR ((batch_id IS NULL) AND (uploaded_by = ( SELECT auth.uid() AS uid)))))));
create policy "Tutors manage own batch tuition timings" on public.tuition_timings for ALL to authenticated
  using (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)))
  with check (((( SELECT get_auth_role() AS get_auth_role) = 'tutor'::user_role) AND is_tutor_of_batch(batch_id)));
create policy "svr_public_delete" on public.tuition_timings for DELETE to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "svr_public_insert" on public.tuition_timings for INSERT to public
  with check ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
create policy "svr_public_select" on public.tuition_timings for SELECT to public
  using (((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))) OR (( SELECT auth.role() AS role) = 'authenticated'::text)));
create policy "svr_public_update" on public.tuition_timings for UPDATE to public
  using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))))
  with check ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = ( SELECT auth.uid() AS uid)) AND (profiles.role = 'admin'::user_role)))));
commit;
