-- 2026-09-10: close privilege-escalation paths found in the mobile release audit.
-- Idempotent. Apply to the shared Supabase project (vgdlqzytxbgphqfkqfyl).
--
-- 1. profiles: only service_role / admins may change role, is_active, suspension
--    and payment-lock columns. "Profiles update own" RLS policy has no column
--    restriction, so any signed-in user could set role='admin' on their own row.
-- 2. handle_new_user: stop reading role from raw_user_meta_data (user-editable at
--    sign-up: auth.signUp({ options: { data: { role: 'admin' } } })).
-- 3. test-submissions bucket: make private. Files are served through
--    /api/test-submissions/:id/view which signs URLs with the service role.
-- 4. get_auth_role(): drop the implicit PUBLIC execute grant (anon already revoked).

-- ---------------------------------------------------------------- 1. trigger
create or replace function public.protect_profile_privileged_columns()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  privileged boolean;
begin
  -- service_role / postgres (backend, SQL editor) or an admin JWT may do anything.
  privileged := current_user not in ('anon', 'authenticated')
             or public.get_auth_role() = 'admin';
  if privileged then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.role <> 'student' or coalesce(new.is_suspended, false) or coalesce(new.is_payment_locked, false) then
      raise exception 'profiles: privileged columns can only be set by an admin' using errcode = '42501';
    end if;
    return new;
  end if;

  -- UPDATE: privileged columns must be unchanged.
  if new.role               is distinct from old.role
  or new.is_active          is distinct from old.is_active
  or new.is_suspended       is distinct from old.is_suspended
  or new.suspended_at       is distinct from old.suspended_at
  or new.suspended_by       is distinct from old.suspended_by
  or new.suspension_reason  is distinct from old.suspension_reason
  or new.suspension_ends_at is distinct from old.suspension_ends_at
  or new.is_payment_locked  is distinct from old.is_payment_locked
  or new.payment_locked_at  is distinct from old.payment_locked_at
  or new.payment_lock_reason is distinct from old.payment_lock_reason
  then
    raise exception 'profiles: privileged columns can only be changed by an admin' using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke execute on function public.protect_profile_privileged_columns() from public, anon, authenticated;

drop trigger if exists protect_profile_privileged_columns on public.profiles;
create trigger protect_profile_privileged_columns
  before insert or update on public.profiles
  for each row execute function public.protect_profile_privileged_columns();

-- ---------------------------------------------------------------- 2. signup role
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = 'public'
as $$
begin
  insert into public.profiles (
    id, email, full_name, role, phone,
    father_name, father_phone, mother_name, mother_phone, address, date_of_birth
  )
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    'student',  -- roles are assigned by admins afterwards; never trust user metadata
    new.raw_user_meta_data->>'phone',
    new.raw_user_meta_data->>'father_name',
    new.raw_user_meta_data->>'father_phone',
    new.raw_user_meta_data->>'mother_name',
    new.raw_user_meta_data->>'mother_phone',
    new.raw_user_meta_data->>'address',
    (new.raw_user_meta_data->>'date_of_birth')::date
  )
  on conflict (id) do update set
    email = excluded.email,
    full_name = excluded.full_name,
    phone = excluded.phone,
    father_name = excluded.father_name,
    father_phone = excluded.father_phone,
    mother_name = excluded.mother_name,
    mother_phone = excluded.mother_phone,
    address = excluded.address,
    date_of_birth = excluded.date_of_birth,
    updated_at = now();
  return new;
end;
$$;

-- ---------------------------------------------------------------- 3. storage
update storage.buckets set public = false where id = 'test-submissions';

-- ---------------------------------------------------------------- 4. function grant
revoke execute on function public.get_auth_role() from public;
