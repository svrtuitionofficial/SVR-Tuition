// Student results-by-subject, attendance month grid and student search: the pure logic behind each.
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/student_search.dart';
import 'package:svr_tuition/models/attendance.dart';
import 'package:svr_tuition/models/enums.dart';
import 'package:svr_tuition/screens/student/attendance/month_grid.dart';
import 'package:svr_tuition/screens/student/results/results_data.dart';
import 'package:svr_tuition/screens/student/results/subject_trends.dart';

ResultItem _r(String id, double? pct, {String? subject, String? batch, ResultCategory cat = ResultCategory.tuition}) => ResultItem(
  id: id,
  category: cat,
  source: ResultSource.exam,
  title: 'T $id',
  date: null,
  batchName: batch,
  subject: subject,
  remarks: null,
  score: pct,
  totalMarks: 100,
  percentage: pct,
  rawGrade: null,
);

Attendance _a(String date, String status, {int? late}) => Attendance.fromJson({'id': '$date-$status', 'date': date, 'status': status, 'late_minutes': late});

void main() {
  group('subjectTrends', () {
    test('groups newest-first rows by subject, oldest → newest points, delta vs previous test', () {
      final t = subjectTrends([
        _r('1', 82, subject: 'Maths'),
        _r('2', 60, subject: 'Science'),
        _r('3', 74, subject: 'maths'), // same subject, other case
        _r('4', 90, subject: 'Science'),
        _r('5', 70, subject: 'Maths'),
      ]);
      expect([for (final s in t) s.subject], ['Maths', 'Science']);
      expect(t[0].points, [70, 74, 82]);
      expect(t[0].delta, 8);
      expect(t[0].latest, 82);
      expect(t[0].tests, 3);
      expect(t[1].delta, -30);
    });

    test('skips homework and ungraded rows; one test has no delta', () {
      final t = subjectTrends([
        _r('1', 50, subject: 'English', cat: ResultCategory.homework),
        _r('2', null, subject: 'English'),
        _r('3', 64, subject: 'English', cat: ResultCategory.test),
      ]);
      expect(t, hasLength(1));
      expect(t.single.delta, isNull);
      expect(t.single.points, [64]);
    });

    test('falls back to batch name, then General; caps the points', () {
      expect(subjectOf(_r('1', 1, batch: ' Class 10 A ')), 'Class 10 A');
      expect(subjectOf(_r('1', 1)), 'General');
      final t = subjectTrends([for (var i = 0; i < 12; i++) _r('$i', i.toDouble(), subject: 'X')], maxPoints: 8);
      expect(t.single.points, hasLength(8));
      expect(t.single.points.last, 0); // newest is the first row
      expect(t.single.tests, 12);
    });

    test('delta labels', () {
      expect(trendDeltaLabel(8), '↑ 8% since last test');
      expect(trendDeltaLabel(-3), '↓ 3% since last test');
      expect(trendDeltaLabel(0), 'No change');
      expect(trendDeltaLabel(null), 'First test');
    });
  });

  group('attendance month', () {
    test('last 12 months cross the year boundary, newest first', () {
      final m = lastMonths('2026-03-15');
      expect(m, hasLength(12));
      expect(m.first, (year: 2026, month: 3));
      expect(m[3], (year: 2025, month: 12));
      expect(m.last, (year: 2025, month: 4));
    });

    test('month bounds are calendar dates, leap Februaries included', () {
      expect(monthBounds((year: 2028, month: 2)), (start: '2028-02-01', end: '2028-02-29'));
      expect(monthBounds((year: 2026, month: 12)), (start: '2026-12-01', end: '2026-12-31'));
    });

    test('leave ranges are clipped to the month', () {
      final d = leaveDaysIn(
        [
          {'start_date': '2026-08-30', 'end_date': '2026-09-02'},
          {'start_date': '2026-09-10', 'end_date': '2026-09-10'},
          {'start_date': 'bad', 'end_date': '2026-09-10'},
        ],
        (year: 2026, month: 9),
      );
      expect(d, {'2026-09-01', '2026-09-02', '2026-09-10'});
    });

    test('totals, rate and the worst status of a day', () {
      final s = summariseMonth(
        [_a('2026-09-01', 'present'), _a('2026-09-02', 'late', late: 15), _a('2026-09-02', 'present'), _a('2026-09-03', 'absent')],
        {'2026-09-04'},
      );
      expect((s.present, s.late, s.absent, s.total), (2, 1, 1, 4));
      expect(s.rate, 75);
      expect(dayStatus(s.byDay['2026-09-02']!), AttendanceStatus.late);
      expect(dayStatus([_a('d', 'late'), _a('d', 'absent')]), AttendanceStatus.absent);
      expect(summariseMonth(const [], const {}).rate, isNull);
    });
  });

  group('student search', () {
    test('term cleaning strips ilike wildcards and filter syntax', () {
      expect(studentSearchTerm(' 50%_off, (ch.3)* \\"x" '), '50 off ch.3 x');
      expect(studentSearchTerm('%%'), '');
    });

    test('groups are capped, flagged for more, empty ones dropped, fixed order', () {
      final g = buildStudentSearchGroups(
        quizzes: [
          for (var i = 0; i < 7; i++) {'id': 'q$i', 'title': 'Quiz $i', 'submitted_at': i.isEven ? '2026-09-01' : null},
        ],
        homework: [
          {'id': 'h1', 'title': 'Algebra', 'due_date': '2026-09-10T00:00:00Z'},
        ],
        doubts: [
          {'id': 'd1', 'question': 'Why?', 'subject': 'Physics', 'status': 'open'},
        ],
        limit: 6,
      );
      expect([for (final x in g) x.kind], [StudentSearchKind.homework, StudentSearchKind.doubts, StudentSearchKind.quizzes]);
      expect(g[0].hits.single.subtitle, 'Due 2026-09-10');
      expect(g[1].hits.single.subtitle, 'Physics · open');
      expect(g[2].hits, hasLength(6));
      expect(g[2].hasMore, isTrue);
      expect(g[2].hits.first.subtitle, 'Completed');
      expect(g[0].hasMore, isFalse);
    });

    test('tap targets: item screens for homework / doubts / quizzes, sections otherwise', () {
      expect(const StudentSearchHit(kind: StudentSearchKind.homework, id: 'h1', title: 'x').path, '/student/homework/h1/view');
      expect(const StudentSearchHit(kind: StudentSearchKind.doubts, id: 'd1', title: 'x').path, '/student/doubts/d1');
      expect(const StudentSearchHit(kind: StudentSearchKind.quizzes, id: 'q1', title: 'x').path, '/student/quizzes/q1');
      expect(const StudentSearchHit(kind: StudentSearchKind.materials, id: 'm1', title: 'x').path, '/student/materials');
      expect(const StudentSearchHit(kind: StudentSearchKind.testPapers, id: 't1', title: 'x').path, '/student/test-papers');
      expect(const StudentSearchHit(kind: StudentSearchKind.questionPapers, id: 'f1', title: 'x').path, '/student/question-papers');
      expect(StudentSearchKind.homework.isTab, isTrue);
      expect(StudentSearchKind.doubts.isTab, isFalse);
    });

    test('question paper folders match on the device by name or description', () {
      final roots = [
        {'drive_folder_id': 'f1', 'name': 'Class 10 Maths', 'description': null},
        {'drive_folder_id': 'f2', 'name': 'Board papers', 'description': 'Maths and science'},
        {'drive_folder_id': 'f3', 'name': 'English'},
      ];
      expect([for (final r in matchRootFolders(roots, 'maths')) r['drive_folder_id']], ['f1', 'f2']);
      expect(matchRootFolders(roots, ''), isEmpty);
      final g = buildStudentSearchGroups(questionPapers: matchRootFolders(roots, 'maths'));
      expect(g.single.hits.first.id, 'f1');
    });
  });
}
