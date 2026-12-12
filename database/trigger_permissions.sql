-- Candidate. Verify the captured grants and owners against the target before rollout.
begin;
revoke execute on function
public.finance_touch_updated_at(),
public.guard_leave_request_update(),
public.guard_tutor_payment_update(),
public.log_payment_audit(),
public.revision_quiz_schedules_touch()
from public, anon, authenticated;
commit;
