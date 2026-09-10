-- Ensure public views use security invoker (respect RLS)
CREATE OR REPLACE VIEW public.active_students WITH (security_invoker=on) AS
SELECT * FROM profiles WHERE role = 'student' AND is_active = true;

CREATE OR REPLACE VIEW public.active_tutors WITH (security_invoker=on) AS
SELECT * FROM profiles WHERE role = 'tutor' AND is_active = true;

CREATE OR REPLACE VIEW public.batches_with_counts WITH (security_invoker=on) AS
SELECT 
  b.*,
  COUNT(DISTINCT e.student_id) as student_count,
  COUNT(DISTINCT bt.tutor_id) as tutor_count
FROM batches b
LEFT JOIN enrollments e ON b.id = e.batch_id AND e.is_active = true
LEFT JOIN batch_tutors bt ON b.id = bt.batch_id
WHERE b.is_active = true
GROUP BY b.id;
