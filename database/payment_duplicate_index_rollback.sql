-- Run outside a transaction.
create index concurrently idx_payments_student on public.payments using btree (student_id);
