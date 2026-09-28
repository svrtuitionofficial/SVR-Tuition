import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/revision_quiz_api.dart';

void main() {
  group('nextRevisionRun (IST)', () {
    // Sunday 27 Sep 2026 10:00 IST = 04:30 UTC
    final sunday10 = DateTime.utc(2026, 9, 27, 4, 30);

    test('same day, before the slot', () {
      expect(nextRevisionRun(0, '10:00', DateTime.utc(2026, 9, 27, 4, 0)), sunday10);
    });

    test('at or after the slot rolls to next week', () {
      expect(nextRevisionRun(0, '10:00', sunday10), sunday10.add(const Duration(days: 7)));
      expect(nextRevisionRun(0, '10:00', DateTime.utc(2026, 9, 27, 12)), sunday10.add(const Duration(days: 7)));
    });

    test('uses the IST calendar day, not UTC', () {
      // Sat 26 Sep 23:30 UTC is already Sun 05:00 IST: the Sunday 04:00 slot has passed, next is Oct 4.
      expect(nextRevisionRun(0, '04:00', DateTime.utc(2026, 9, 26, 23, 30)), DateTime.utc(2026, 10, 3, 22, 30));
      // Wednesday 18:30 IST from Monday.
      expect(nextRevisionRun(3, '18:30', DateTime.utc(2026, 9, 28, 6)), DateTime.utc(2026, 9, 30, 13));
    });

    test('rejects bad input', () {
      expect(nextRevisionRun(0, '25:00', sunday10), isNull);
      expect(nextRevisionRun(0, '9:00', sunday10), isNull);
      expect(nextRevisionRun(7, '10:00', sunday10), isNull);
    });
  });

  test('revision quizzes are recognised by the backend title prefix', () {
    expect(isRevisionQuiz('Weekly Revision · 27 Sep'), isTrue);
    expect(isRevisionQuiz('Unit test: Weekly Revision'), isFalse);
  });

  test('schedule json round-trips with defaults', () {
    final d = RevisionSchedule.fromJson({'batch_id': 'b1'});
    expect((d.weekday, d.timeIst, d.durationMinutes, d.questionCount, d.enabled), (0, '10:00', 20, 10, true));
    final s = RevisionSchedule.fromJson({'batch_id': 'b1', 'weekday': 3, 'time_ist': '18:30', 'duration_minutes': 15, 'question_count': 5, 'enabled': false});
    expect(s.toJson(), {'batch_id': 'b1', 'weekday': 3, 'time_ist': '18:30', 'duration_minutes': 15, 'question_count': 5, 'enabled': false});
  });
}
