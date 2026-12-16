import '../core/supabase.dart';
import '../hooks/use_async_data.dart' show sharedInflight;

/// Every student/tutor screen starts from "which batches am I in". One query per user, shared: concurrent
/// callers (tabs mounting together, a resume storm) join the in-flight request, and a result stays good for
/// [_ttl] so hopping between screens does not repeat the round trip before its real query can start.
const _ttl = Duration(seconds: 30);
final _memo = <String, ({DateTime at, List<Map<String, dynamic>> rows})>{};

Future<List<Map<String, dynamic>>> _cached(String key, Future<List<Map<String, dynamic>>> Function() fetch) async {
  final hit = _memo[key];
  if (hit != null && DateTime.now().difference(hit.at) < _ttl) return List.of(hit.rows);
  final rows = await sharedInflight(key, fetch);
  _memo[key] = (at: DateTime.now(), rows: rows);
  // Callers get their own list: none of them can mutate the shared copy.
  return List.of(rows);
}

/// `enrollments.select('batch_id')` for an active student — same rows the screens queried themselves.
Future<List<Map<String, dynamic>>> studentEnrollmentRows(String uid) =>
    _cached('my-batches:student:$uid', () => supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true));

/// `batch_tutors.select('batch_id')` for a tutor.
Future<List<Map<String, dynamic>>> tutorBatchLinkRows(String uid) => _cached('my-batches:tutor:$uid', () async {
  final profile = await supabase.from('profiles').select('role').eq('id', uid).single();
  return profile['role'] == 'admin' ? await supabase.from('batches').select('batch_id:id').eq('is_active', true) : await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid);
});

/// Enrollment / assignment edits: the next read goes to the network.
void invalidateMyBatches() => _memo.clear();
