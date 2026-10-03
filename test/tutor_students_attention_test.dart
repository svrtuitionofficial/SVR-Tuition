import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/churn_risk.dart';
import 'package:svr_tuition/screens/tutor/students_attention.dart';

AttentionStudent _s(String id, {String? name, int risk = 0, List<String> batches = const [], String? phone}) =>
    AttentionStudent(id: id, fullName: name ?? id, email: '$id@x.in', risk: risk, batchIds: batches, parentPhone: phone);

void main() {
  test('absentStreakOf counts leading absences only', () {
    expect(absentStreakOf(['absent', 'absent', 'present', 'absent']), 2);
    expect(absentStreakOf(['present', 'absent']), 0);
    expect(absentStreakOf(const []), 0);
  });

  test('marksTrendOf compares latest vs previous window (max 3)', () {
    expect(marksTrendOf([80]), isNull);
    expect(marksTrendOf([60, 80]), -20);
    expect(marksTrendOf([50, 50, 50, 90, 90, 90, 10]), -40);
  });

  test('assessAttention weights signals and reuses churn reasons', () {
    final calm = assessAttention(attendancePct: 92);
    expect(calm.score, 0);
    expect(calm.reasons, isEmpty);

    final hot = assessAttention(attendancePct: 40, absentStreak: 3, marksDelta: -18, feeDue: true, churn: {RiskFlag.homework: '2 homework missed in a row'});
    expect(hot.reasons, ['3 absences in a row', 'Attendance 40%', 'Marks ↓ 18%', '2 homework missed in a row', 'Fee due']);
    expect(hot.score, 3 + 3 + 2 + 2 + 1);

    // Churn's richer attendance / overdue copy replaces the plain rate and "Fee due".
    final churned = assessAttention(attendancePct: 60, feeDue: true, churn: {RiskFlag.attendance: 'Attendance 40% (was 90%)', RiskFlag.fees: 'Fee overdue 20 days'});
    expect(churned.reasons, ['Attendance 40% (was 90%)', 'Fee overdue 20 days']);
  });

  test('rankNeedsAttention drops zero-risk and sorts by risk then name', () {
    final ranked = rankNeedsAttention([_s('a', name: 'Zed', risk: 2), _s('b', risk: 0), _s('c', name: 'Amy', risk: 2), _s('d', risk: 7)]);
    expect(ranked.map((s) => s.id), ['d', 'c', 'a']);
  });

  test('filterAttentionStudents matches name, phone digits and batch', () {
    final list = [_s('a', name: 'Ravi', batches: ['b1'], phone: '+91 98765 43210'), _s('b', name: 'Meena', batches: ['b2'])];
    expect(filterAttentionStudents(list, query: 'mee').map((s) => s.id), ['b']);
    expect(filterAttentionStudents(list, query: '4321').map((s) => s.id), ['a']);
    expect(filterAttentionStudents(list, batchId: 'b2').map((s) => s.id), ['b']);
    expect(filterAttentionStudents(list, query: '43'), isEmpty);
  });
}
