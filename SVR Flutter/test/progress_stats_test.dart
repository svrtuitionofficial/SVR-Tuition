import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/progress_stats.dart';

void main() {
  group('homeworkStreak', () {
    const today = '2026-03-20';
    Map<String, dynamic> hw(String id, String? due, [String? student]) => {'id': id, 'due_date': due, 'student_id': student};
    Map<String, dynamic> sub(String id, String at) => {'homework_id': id, 'submitted_at': at};

    test('counts the newest on-time run, best run and on-time rate', () {
      final homework = [
        hw('h1', '2026-03-01T19:00:00+00:00'), // 00:30 IST on 2 Mar: submitted that day, on time
        hw('h2', '2026-03-05T10:00:00+00:00'), // late
        hw('h3', '2026-03-08T10:00:00+00:00'), // on time
        hw('h4', '2026-03-10T10:00:00+00:00'), // on time
        hw('h5', '2026-03-12T10:00:00+00:00'), // on time
        hw('h6', '2026-03-15T10:00:00+00:00'), // missing
        hw('h7', '2026-03-18T10:00:00+00:00'), // on time
        hw('h8', '2026-03-19T10:00:00+00:00'), // on time
      ];
      final subs = [
        sub('h1', '2026-03-02T10:00:00+00:00'),
        sub('h2', '2026-03-07T10:00:00+00:00'),
        sub('h3', '2026-03-08T09:00:00+00:00'),
        sub('h4', '2026-03-09T09:00:00+00:00'),
        // 23:59 IST on the due day is still on time.
        sub('h5', '2026-03-12T18:29:00+00:00'),
        sub('h7', '2026-03-18T01:00:00+00:00'),
        sub('h8', '2026-03-19T01:00:00+00:00'),
      ];
      final s = homeworkStreak(homework, subs, studentId: 's1', todayIso: today);
      expect(s.current, 2);
      expect(s.best, 3);
      expect(s.onTime, 6);
      expect(s.total, 8);
      expect(s.onTimeRate, 75);
    });

    test('submission after midnight IST of the due day is late', () {
      final s = homeworkStreak([hw('h1', '2026-03-12T10:00:00+00:00')], [sub('h1', '2026-03-12T18:31:00+00:00')], studentId: 's1', todayIso: today);
      expect((s.current, s.onTime, s.total), (0, 0, 1));
    });

    test('future, undated, other-student and still-open-today homework are ignored', () {
      final s = homeworkStreak(
        [
          hw('future', '2026-03-25T10:00:00+00:00'),
          hw('undated', null),
          hw('other', '2026-03-10T10:00:00+00:00', 's2'),
          hw('today-open', '2026-03-20T10:00:00+00:00'),
          hw('mine', '2026-03-10T10:00:00+00:00', 's1'),
        ],
        [sub('mine', '2026-03-10T08:00:00+00:00')],
        studentId: 's1',
        todayIso: today,
      );
      expect((s.current, s.best, s.total), (1, 1, 1));
    });

    test('due today and already submitted extends the streak', () {
      final s = homeworkStreak([hw('h1', '2026-03-20')], [sub('h1', '2026-03-20T05:00:00+00:00')], studentId: 's1', todayIso: today);
      expect(s.current, 1);
    });

    test('empty input', () {
      final s = homeworkStreak(const [], const [], studentId: 's1', todayIso: today);
      expect((s.current, s.best, s.total, s.onTimeRate), (0, 0, 0, 0));
    });
  });

  group('marks series', () {
    test('joins exam, orders by date, defaults total to 100, skips unusable rows', () {
      final pts = marksSeries([
        {'score': 45, 'exam': {'name': 'Unit 2', 'total_marks': 50, 'exam_date': '2026-02-10'}},
        {'score': 70, 'exam': [{'name': 'Unit 1', 'total_marks': 0, 'exam_date': '2026-01-10'}]},
        {'score': 30, 'exam': {'name': 'Undated', 'total_marks': 40}},
        {'score': null, 'exam': {'name': 'No score', 'exam_date': '2026-01-01'}},
        {'score': 10, 'exam': null},
      ]);
      expect(pts.map((p) => p.name), ['Unit 1', 'Unit 2', 'Undated']);
      expect(pts.map((p) => p.percentage), [70, 90, 75]);
      expect(pts.first.total, 100);
      expect(seriesSummary(pts), (average: 78, latest: 75));
    });

    test('summary handles 0 and 1 points', () {
      expect(seriesSummary(const []), isNull);
      final one = marksSeries([
        {'score': 85, 'exam': {'name': 'Only', 'total_marks': 100, 'exam_date': '2026-01-10'}},
      ]);
      expect(seriesSummary(one), (average: 85, latest: 85));
    });

    test('chart geometry', () {
      expect(chartX(0, 1), 0.5);
      expect(chartX(0, 3), 0);
      expect(chartX(1, 3), 0.5);
      expect(chartX(2, 3), 1);
      expect(chartY(100), 0);
      expect(chartY(0), 1);
      expect(chartY(120), 0);
      expect(chartY(-5), 1);
      expect(nearestIndex(0.4, 1), 0);
      expect(nearestIndex(0.4, 3), 1);
      expect(nearestIndex(0.9, 3), 2);
      expect(nearestIndex(-1, 3), 0);
    });
  });

  test('attendanceProgress windows and counts', () {
    final rows = [
      {'date': '2026-03-20', 'status': 'present'},
      {'date': '2026-03-10', 'status': 'late'},
      {'date': '2026-03-01', 'status': 'absent'},
      {'date': '2026-02-18', 'status': 'absent'}, // exactly 30 days back: inside the window
      {'date': '2026-01-10', 'status': 'present'},
      {'date': '2025-06-01', 'status': 'absent'}, // outside both windows, still in the totals
      {'date': '2026-03-25', 'status': 'absent'}, // future row never counts towards a window
    ];
    final a = attendanceProgress(rows, todayIso: '2026-03-20');
    expect(a.rate30, 50);
    expect(a.rate90, 60);
    expect((a.present, a.late, a.absent, a.total), (2, 1, 4, 7));

    final empty = attendanceProgress(const [], todayIso: '2026-03-20');
    expect((empty.rate30, empty.rate90, empty.total), (null, null, 0));

    // Whole-history HEAD counts replace the row tallies; the windows still come from the (90-day) rows.
    final counted = attendanceProgress(rows.take(4).toList(), todayIso: '2026-03-20', totals: (present: 40, late: 5, absent: 12));
    expect((counted.rate30, counted.rate90), (50, 50));
    expect((counted.present, counted.late, counted.absent, counted.total), (40, 5, 12, 57));
  });
}
