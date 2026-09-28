// v3.6 "numbers vs rows" helpers for the parent + shared screens and the chat lists: the maths that used to run
// over one big pull now runs over count-only / narrow reads, so it is pinned here.
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/components/chat/chat_inbox.dart';
import 'package:svr_tuition/lib/leaderboard.dart';
import 'package:svr_tuition/models/doubt.dart';
import 'package:svr_tuition/screens/parent/dashboard_screen.dart';
import 'package:svr_tuition/screens/parent/results_screen.dart';
import 'package:svr_tuition/screens/shared/doubts_screen.dart';

Map<String, dynamic> _mark(String student, [num score = 50, num? total = 100]) => {
      'student_id': student,
      'score': score,
      'exam': {'total_marks': total},
    };

void main() {
  group('doubt desk', () {
    test('avgReplyHours averages asked → first reply and skips rows without both stamps', () {
      expect(avgReplyHours(const []), isNull);
      expect(
        avgReplyHours([
          {'created_at': '2026-09-27T10:00:00Z', 'first_response_at': '2026-09-27T12:00:00Z'}, // 2 h
          {'created_at': '2026-09-27T10:00:00Z', 'first_response_at': '2026-09-27T14:00:00Z'}, // 4 h
          {'created_at': '2026-09-27T10:00:00Z', 'first_response_at': null},
          {'created_at': 'not a date', 'first_response_at': '2026-09-27T14:00:00Z'},
        ]),
        3,
      );
      // Under an hour stays a fraction: the header prints "<1h".
      expect(avgReplyHours([{'created_at': '2026-09-27T10:00:00Z', 'first_response_at': '2026-09-27T10:30:00Z'}]), 0.5);
    });

    test('row labels come from the embeds, with the same fallbacks as the old lookups', () {
      Doubt d(Object? student) => Doubt.fromJson({'id': '1', 'student_id': 's1', 'batch_id': 'b1', 'question': 'q', 'student': student});
      expect(doubtStudentName(d({'full_name': 'Asha R', 'email': 'a@example.com'})), 'Asha R');
      expect(doubtStudentName(d({'full_name': '  ', 'email': 'a@example.com'})), 'a@example.com');
      expect(doubtStudentName(d(null)), 'Student'); // profile hidden by RLS
    });
  });

  group('parent dashboard marks', () {
    test('one child asks for exactly the five shown; more children widen the single read', () {
      expect(dashboardMarksWindow(1), kDashboardMarks);
      expect(dashboardMarksWindow(3), 30);
    });

    test('a read that came back short holds every mark: no follow-up', () {
      final rows = [_mark('a'), _mark('a'), _mark('b')];
      expect(childrenNeedingOwnMarks(rows, ['a', 'b', 'c'], 20), isEmpty);
    });

    test('a full window re-reads only the children it crowded out', () {
      // 20 newest rows: 17 of child a, 3 of child b, none of child c.
      final rows = [for (var i = 0; i < 17; i++) _mark('a'), for (var i = 0; i < 3; i++) _mark('b')];
      expect(childrenNeedingOwnMarks(rows, ['a', 'b', 'c'], 20), ['b', 'c']);
      final even = [for (var i = 0; i < 10; i++) _mark('a'), for (var i = 0; i < 10; i++) _mark('b')];
      expect(childrenNeedingOwnMarks(even, ['a', 'b'], 20), isEmpty);
    });
  });

  group('parent results', () {
    test('stats cover every row: count, average, best and worst percentage', () {
      final s = resultStats('s1', [_mark('s1', 45, 50), _mark('s1', 30, 60), _mark('s1', 80)]);
      expect(s.studentId, 's1');
      expect(s.total, 3);
      expect(s.highest, 90);
      expect(s.lowest, 50);
      expect(s.average, closeTo(73.33, 0.01));
    });

    test('a missing or zero total counts as out of 100; no exams reads as zeros', () {
      final s = resultStats('s1', [_mark('s1', 40, 0), _mark('s1', 60, null), {'score': '75.5', 'exam': null}]);
      expect([s.lowest, s.highest], [40, 75.5]);
      final none = resultStats('s1', const []);
      expect([none.total, none.average, none.highest, none.lowest], [0, 0, 0, 0]);
    });

    test('stats survive the cache round trip', () {
      final back = ResultStats.fromJson(resultStats('s1', [_mark('s1', 45, 50)]).toJson());
      expect([back.studentId, back.total, back.average], ['s1', 1, 90]);
    });
  });

  group('chat lists', () {
    test('unreadBySender counts per sender and can keep known peers only', () {
      final rows = [
        {'sender_id': 'a'},
        {'sender_id': 'b'},
        {'sender_id': 'a'},
        {'sender_id': null},
        {'sender_id': ''},
      ];
      expect(unreadBySender(rows), {'a': 2, 'b': 1});
      expect(unreadBySender(rows, only: {'b'}), {'b': 1});
    });

    test('most unread first, stable on ties, capped', () {
      expect(sendersByUnread({'b': 1, 'c': 4, 'a': 1}), ['c', 'a', 'b']);
      expect(sendersByUnread({'b': 1, 'c': 4, 'a': 1}, limit: 2), ['c', 'a']);
      expect(sendersByUnread(const {}), isEmpty);
    });

    test('pinUnreadFirst leads with the pinned rows and never lists a student twice', () {
      String id(String s) => s;
      expect(pinUnreadFirst(['c', 'a'], ['a', 'b', 'c', 'd'], id), ['c', 'a', 'b', 'd']);
      final page = ['a', 'b'];
      expect(identical(pinUnreadFirst(const <String>[], page, id), page), isTrue); // nothing pinned: the page itself
    });

    test('the badge stops at 99+', () {
      expect(unreadLabel(7), '7');
      expect(unreadLabel(99), '99');
      expect(unreadLabel(100), '99+');
    });
  });

  test('leaderboard batches from the embedded enrollments read', () {
    final list = boardBatchesFromEnrollments([
      {'batch_id': 'b2', 'student_id': 'kid1', 'batch': {'name': 'science'}},
      {'batch_id': 'b1', 'student_id': 'kid1', 'batch': {'name': 'Maths'}},
      {'batch_id': 'b1', 'student_id': 'kid2', 'batch': {'name': 'Maths'}}, // sibling in the same batch: listed once
      {'batch_id': 'b3', 'student_id': 'kid2', 'batch': null}, // batch the parent may not read
      {'batch_id': 'b4', 'student_id': 'kid2', 'batch': {'name': ' '}},
    ]);
    expect([for (final b in list) (b.id, b.name, b.studentId)], [('b4', 'Batch', 'kid2'), ('b1', 'Maths', 'kid1'), ('b2', 'science', 'kid1')]);
  });
}
