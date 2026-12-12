-- Run outside a transaction. Check that idx_payments_student_id is valid,
-- has the same key and options, and that the retired index has no dependencies.
drop index concurrently public.idx_payments_student;
