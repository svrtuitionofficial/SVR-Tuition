import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:svr_tuition/models/attendance.dart';
import 'package:svr_tuition/screens/student/attendance/attendance_data.dart';

void main() {
  test('formatLateMinutes', () {
    expect(formatLateMinutes(10), '10 min');
    expect(formatLateMinutes(59), '59 min');
    expect(formatLateMinutes(60), '1 h');
    expect(formatLateMinutes(90), '1 h 30 min');
    expect(formatLateMinutes(125), '2 h 5 min');
  });

  test('missing late_minutes column is recognised', () {
    expect(isMissingLateMinutesColumn(const PostgrestException(message: 'column attendance.late_minutes does not exist', code: '42703')), isTrue);
    expect(isMissingLateMinutesColumn(const PostgrestException(message: "Could not find the 'late_minutes' column", code: 'PGRST204')), isTrue);
    expect(isMissingLateMinutesColumn(const PostgrestException(message: 'permission denied', code: '42501')), isFalse);
    expect(isMissingLateMinutesColumn(Exception('offline')), isFalse);
  });

  test('withLateMinutes retries once without the column, then stops asking for it', () async {
    final seen = <String>[];
    Future<String> query(String late) async {
      seen.add(late);
      if (late.isNotEmpty) throw const PostgrestException(message: 'column attendance.late_minutes does not exist', code: '42703');
      return 'rows';
    }

    expect(await withLateMinutes(query), 'rows');
    expect(seen, [', late_minutes', '']);
    // Remembered for the process: the next read goes straight to the fallback.
    expect(await withLateMinutes(query), 'rows');
    expect(seen, [', late_minutes', '', '']);
  });

  test('withLateMinutes rethrows unrelated errors', () async {
    // Uses a fresh isolate state only for errors that are not about the column, so ordering with the test
    // above does not matter: a non-column error is never swallowed.
    await expectLater(withLateMinutes<String>((_) async => throw Exception('offline')), throwsException);
  });
}
