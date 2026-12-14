begin;
set local lock_timeout = '3s';
alter table public.payments validate constraint payments_month_range;
commit;
