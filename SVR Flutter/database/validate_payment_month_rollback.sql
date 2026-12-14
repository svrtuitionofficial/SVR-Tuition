begin;
set local lock_timeout = '3s';
alter table public.payments
    drop constraint payments_month_range,
    add constraint payments_month_range check (month >= 1 and month <= 12) not valid;
commit;
