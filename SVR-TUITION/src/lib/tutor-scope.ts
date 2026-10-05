import type { createClient } from '@/lib/supabase/server';

type ServerClient = NonNullable<Awaited<ReturnType<typeof createClient>>>;

/** True when [studentId] is actively enrolled in one of the tutor's batches. */
export async function tutorManagesStudent(
  supabase: ServerClient,
  tutorId: string,
  studentId: string | null | undefined
): Promise<boolean> {
  if (!studentId) return false;
  const { data: links } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', tutorId);
  const batchIds = (links || []).map((l: { batch_id: string }) => l.batch_id);
  if (!batchIds.length) return false;
  const { data: enrollment } = await supabase
    .from('enrollments')
    .select('id')
    .eq('student_id', studentId)
    .eq('is_active', true)
    .in('batch_id', batchIds)
    .limit(1)
    .maybeSingle();
  return !!enrollment;
}

/** True when [tutorId] has a batch_tutors row for [batchId]. */
export async function tutorTeachesBatch(
  db: ServerClient,
  tutorId: string,
  batchId: string | null | undefined
): Promise<boolean> {
  if (!batchId) return false;
  const { data } = await db
    .from('batch_tutors')
    .select('id')
    .eq('batch_id', batchId)
    .eq('tutor_id', tutorId)
    .limit(1)
    .maybeSingle();
  return !!data;
}
