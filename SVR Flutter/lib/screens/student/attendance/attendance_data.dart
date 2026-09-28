import 'package:supabase_flutter/supabase_flutter.dart' show CountOption, PostgrestException;

import '../../../core/supabase.dart';

/// `attendance.late_minutes` arrives with a migration; until it is applied PostgREST rejects the column
/// (42703, or PGRST204 from its schema cache). Remembered per process so each query retries at most once.
bool _lateColumnMissing = false;

bool isMissingLateMinutesColumn(Object e) =>
    e is PostgrestException &&
    (e.code == '42703' ||
        e.code == 'PGRST204' ||
        (e.message.contains('late_minutes') && (e.message.contains('does not exist') || e.message.contains('schema cache'))));

/// Runs [query] with `', late_minutes'` to append to its column list, or `''` once the column is known to be
/// missing — so attendance screens work both before and after the migration.
Future<T> withLateMinutes<T>(Future<T> Function(String lateCol) query) async {
  if (_lateColumnMissing) return query('');
  try {
    return await query(', late_minutes');
  } catch (e) {
    if (!isMissingLateMinutesColumn(e)) rethrow;
    _lateColumnMissing = true;
    return query('');
  }
}

/// Whole-history attendance counts for one student. The dashboard tile and the Attendance screen share this,
/// so both always show the same rate. `status` is the `attendance_status` enum (present / absent / late), so
/// present = total − absent − late.
typedef AttendanceCounts = ({int total, int present, int absent, int late});

/// Rows of one narrow column a single response may carry (PostgREST's own cap).
const _rowCap = 1000;

AttendanceCounts attendanceCounts(int total, Iterable<Object?> notPresent) {
  var absent = 0, late = 0;
  for (final s in notPresent) {
    if (s == 'absent') absent++;
    if (s == 'late') late++;
  }
  return (total: total, present: total - absent - late, absent: absent, late: late);
}

/// Two requests (it used to be three HEAD counts): the total as a HEAD count, and the sessions that were not
/// "present" — a small minority — as one narrow column counted here. A student with a thousand or more of
/// those goes back to exact HEAD counts.
Future<AttendanceCounts> loadAttendanceCounts(String studentId) async {
  Future<int> n([String? status]) {
    final q = supabase.from('attendance').count(CountOption.exact).eq('student_id', studentId);
    return status == null ? q : q.eq('status', status);
  }

  final r = await Future.wait<Object>([n(), supabase.from('attendance').select('status').eq('student_id', studentId).neq('status', 'present').limit(_rowCap)]);
  final total = r[0] as int;
  final rows = r[1] as List<Map<String, dynamic>>;
  if (rows.length < _rowCap) return attendanceCounts(total, rows.map((e) => e['status']));
  final exact = await Future.wait([n('absent'), n('late')]);
  return (total: total, present: total - exact[0] - exact[1], absent: exact[0], late: exact[1]);
}
