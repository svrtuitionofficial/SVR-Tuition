-- Restore the captured execute grants without grant option.
begin;
grant execute on function
public.finance_touch_updated_at(),
public.guard_leave_request_update(),
public.guard_tutor_payment_update(),
public.log_payment_audit(),
public.revision_quiz_schedules_touch()
to public, anon, authenticated;
commit;
