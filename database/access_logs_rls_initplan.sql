begin;
alter policy "Users can view own access logs" on public.access_logs
    using (user_id = (select auth.uid()));
commit;
