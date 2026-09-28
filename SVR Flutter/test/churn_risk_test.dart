import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/churn_risk.dart';

void main() {
  const today = '2026-09-28', d21 = '2026-09-07';
  Map<String, dynamic> att(String s, String date, String status) => {'student_id': s, 'date': date, 'status': status};

  test('scores attendance, homework, scores and fees; most flags first', () {
    final risks = scoreChurnRisk(ChurnInputs(
      ids: const ['a', 'b', 'c'],
      enrollments: const [
        {'student_id': 'a', 'batch_id': 'B'},
        {'student_id': 'b', 'batch_id': 'B'},
        {'student_id': 'c', 'batch_id': 'B'},
      ],
      attendance: [
        // a: 100% before, 0% in the last 3 weeks → dropped.
        att('a', '2026-08-20', 'present'), att('a', '2026-08-25', 'present'),
        att('a', '2026-09-10', 'absent'), att('a', '2026-09-20', 'absent'),
        // c: steady.
        att('c', '2026-08-20', 'present'), att('c', '2026-09-20', 'present'),
      ],
      homework: const [
        {'id': 'h1', 'batch_id': 'B', 'student_id': null, 'due_date': '2026-09-20T18:29:59Z'},
        {'id': 'h2', 'batch_id': 'B', 'student_id': null, 'due_date': '2026-09-25T18:29:59Z'},
      ],
      submitted: const {'h1:c', 'h2:c', 'h2:b'},
      marks: const [
        {'student_id': 'a', 'score': 10, 'exam': {'total_marks': 50}},
        {'student_id': 'b', 'score': 45, 'exam': {'total_marks': 50}},
      ],
      payments: const [
        {'student_id': 'a', 'due_date': '2026-09-01', 'month': 9, 'year': 2026},
        {'student_id': 'b', 'due_date': null, 'month': 9, 'year': 2026}, // due the 10th: 18 days
      ],
      today: today,
      d21: d21,
    ));
    final byId = {for (final r in risks) r.studentId: r};
    expect(byId.keys.first, 'a'); // four flags beats one
    expect(byId['a']!.flags, [RiskFlag.attendance, RiskFlag.homework, RiskFlag.scores, RiskFlag.fees]);
    expect(byId['a']!.reasons.first, 'Attendance 0% (was 100%)');
    expect(byId['b']!.flags, [RiskFlag.fees]); // submitted the latest homework, so no streak
    expect(byId.containsKey('c'), isFalse);
  });
}
