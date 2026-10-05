import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/quiz_parse.dart';
import 'package:svr_tuition/models/enums.dart';
import 'package:svr_tuition/screens/tutor/attendance_screen.dart';
import 'package:svr_tuition/screens/tutor/chat_list_screen.dart';
import 'package:svr_tuition/screens/tutor/homework_followup.dart';
import 'package:svr_tuition/screens/tutor/marks_tools.dart';

void main() {
  group('quiz option cap', () {
    test('parser keeps at most kMaxQuizOptions options and drops an answer beyond them', () {
      final r = parseQuizText('''1. Pick H
A) a
B) b
C) c
D) d
E) e
F) f
G) g
H) h
Ans: H
2. Pick B
A) x
B) y
Ans: B''');
      expect(r.questions, hasLength(2));
      expect(r.questions[0].options, hasLength(kMaxQuizOptions));
      expect(r.questions[0].correctIndex, -1); // answer was the dropped 8th option
      expect(r.questions[1].correctIndex, 1);
      expect(r.trimmed, 1);
    });

    test('capQuizOptions trims long lists and pads short ones', () {
      expect(capQuizOptions(List.generate(8, (i) => '$i')), hasLength(kMaxQuizOptions));
      expect(capQuizOptions(const []), ['', '']);
      expect(capQuizOptions(const ['a', 'b', 'c']), ['a', 'b', 'c']);
    });

    test('optionLetter never throws', () {
      expect(optionLetter(0), 'A');
      expect(optionLetter(7), 'H');
      expect(optionLetter(-1), '?');
      expect(optionLetter(99), '?');
    });
  });

  test('marksStats: avg / high / low / pass % / buckets, null when nothing entered', () {
    expect(marksStats([null, null], 50), isNull);
    final s = marksStats([10, null, 25, 50, 40], 50)!; // 20%, 50%, 100%, 80%
    expect(s.count, 4);
    expect(s.avg, 31.25);
    expect(s.highest, 50);
    expect(s.lowest, 10);
    expect(s.passPct, 75);
    expect(s.buckets, [1, 1, 0, 1, 1]);
    expect(marksStats([30], 0)!.buckets, [1, 0, 0, 0, 0]); // total 0 falls back to 100
  });

  group('attendance helpers', () {
    AttendanceStudent st(String id, AttendanceStatus s, [int? late]) => AttendanceStudent(id: id, fullName: id, email: '$id@x', status: s, lateMinutes: late);

    test('entry echoes late minutes only for a late row (never wipes them on resave)', () {
      expect(attendanceEntry(st('a', AttendanceStatus.late, 12)), {'studentId': 'a', 'status': 'late', 'lateMinutes': 12});
      expect(attendanceEntry(st('b', AttendanceStatus.present, 12)), {'studentId': 'b', 'status': 'present'});
      expect(attendanceEntry(st('c', AttendanceStatus.late)), {'studentId': 'c', 'status': 'late'});
    });

    test('remaining = not saved, not tapped, not already present', () {
      final list = [st('a', AttendanceStatus.absent), st('b', AttendanceStatus.absent), st('c', AttendanceStatus.present), st('d', AttendanceStatus.absent)];
      expect(remainingUnmarked(list, {'b'}, {'d'}), ['a']);
    });

    test('monthly % counts late as present', () {
      final pct = monthlyAttendancePct([
        {'student_id': 'a', 'status': 'present'},
        {'student_id': 'a', 'status': 'late'},
        {'student_id': 'a', 'status': 'absent'},
        {'student_id': 'b', 'status': 'absent'},
      ]);
      expect(pct, {'a': 67, 'b': 0});
    });
  });

  test('notSubmitted keeps roster order and drops submitters', () {
    final roster = [(id: '1', name: 'A'), (id: '2', name: 'B'), (id: '3', name: 'C')];
    expect(notSubmitted(roster, ['2', 'x']).map((e) => e.id), ['1', '3']);
  });

  test('chat order: unread, then newest, then never-messaged A–Z', () {
    final rows = [
      (unread: 0, lastAt: null, name: 'zed'),
      (unread: 0, lastAt: '2026-10-01T10:00:00Z', name: 'old'),
      (unread: 2, lastAt: '2026-09-01T10:00:00Z', name: 'unread'),
      (unread: 0, lastAt: '2026-10-05T10:00:00Z', name: 'new'),
      (unread: 0, lastAt: null, name: 'amy'),
    ]..sort(compareChats);
    expect(rows.map((r) => r.name), ['unread', 'new', 'old', 'amy', 'zed']);
  });
}
