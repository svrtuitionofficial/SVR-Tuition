import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/learning/insights_model.dart';
import 'package:svr_tuition/screens/learning/learning_logic.dart';
import 'package:svr_tuition/screens/learning/mock_models.dart';

SyllabusChapter _ch({String? start, String? end, String? covered}) =>
    SyllabusChapter(id: 'c', batchId: 'b', title: 'T', plannedStart: start, plannedEnd: end, coveredAt: covered);

void main() {
  final today = DateTime.utc(2026, 10, 6);

  group('chapterState / behind schedule', () {
    test('covered on time vs late', () {
      expect(chapterState(_ch(end: '2026-10-01', covered: '2026-09-30'), today), ChapterState.covered);
      expect(chapterState(_ch(end: '2026-10-01', covered: '2026-10-03'), today), ChapterState.coveredLate);
      expect(chapterState(_ch(covered: '2026-10-03'), today), ChapterState.covered);
    });
    test('planned end passed: amber up to 7 days, red after', () {
      expect(chapterState(_ch(end: '2026-10-05'), today), ChapterState.behind);
      expect(chapterState(_ch(end: '2026-09-29'), today), ChapterState.behind); // 7 days
      expect(chapterState(_ch(end: '2026-09-28'), today), ChapterState.overdue); // 8 days
      expect(daysLate(_ch(end: '2026-09-28'), today), 8);
    });
    test('end today is not behind', () {
      expect(chapterState(_ch(start: '2026-10-01', end: '2026-10-06'), today), ChapterState.inProgress);
    });
    test('upcoming and unplanned', () {
      expect(chapterState(_ch(start: '2026-10-10', end: '2026-10-20'), today), ChapterState.upcoming);
      expect(chapterState(_ch(), today), ChapterState.unplanned);
    });
    test('summary', () {
      final s = summarizeSyllabus([
        _ch(end: '2026-09-01', covered: '2026-09-01'),
        _ch(end: '2026-10-04'),
        _ch(end: '2026-09-01'),
        _ch(start: '2026-11-01', end: '2026-11-10'),
      ], today);
      expect(s.total, 4);
      expect(s.covered, 1);
      expect(s.behind, 2);
      expect(s.overdue, 1);
      expect(s.expectedByToday, 3);
      expect(s.percent, 25);
      expect(SyllabusSummary.empty.percent, 0);
    });
  });

  group('parseChapterLines', () {
    test('numbers, prefixes, bullets, dedupe, blanks', () {
      final r = parseChapterLines('1. Kinematics\nCh 2: Laws of Motion\n\n• Work & Energy\nChapter 4 - Gravitation\nkinematics\nChemistry basics\nUnits and Measurement');
      expect([for (final x in r) x.title], ['Kinematics', 'Laws of Motion', 'Work & Energy', 'Gravitation', 'Chemistry basics', 'Units and Measurement']);
      expect([for (final x in r) x.no], [1, 2, null, 4, null, null]);
    });
    test('caps at 100', () {
      expect(parseChapterLines(List.generate(150, (i) => 'Topic $i').join('\n')).length, 100);
    });
  });

  test('planWindows back to back', () {
    final w = planWindows(2, DateTime.utc(2026, 10, 1), 7);
    expect(w[0], (start: '2026-10-01', end: '2026-10-07'));
    expect(w[1], (start: '2026-10-08', end: '2026-10-14'));
  });

  group('predictScore', () {
    test('null without data, wide range for one score', () {
      expect(predictScore([]), isNull);
      final p = predictScore([60])!;
      expect(p.next.mid, 60);
      expect(p.next.high - p.next.low, greaterThanOrEqualTo(20));
      expect(p.confidence, contains('Low confidence'));
    });
    test('rising trend predicts higher, clamps to 100', () {
      final p = predictScore([50, 60, 70, 80, 90])!;
      expect(p.slope, closeTo(10, 0.001));
      expect(p.next.mid, 100); // 100 clamped
      expect(p.next.high, 100);
      expect(p.confidence, 'High confidence');
    });
    test('flat noisy series is moderate/low confidence and stays in range', () {
      final p = predictScore([40, 80, 35, 85, 45, 90])!;
      expect(p.next.low, greaterThanOrEqualTo(0));
      expect(p.next.high, lessThanOrEqualTo(100));
      expect(p.confidence, contains('Low confidence'));
    });
    test('falling trend clamps to 0 and caps slope', () {
      final p = predictScore([90, 10])!;
      expect(p.slope, -15);
      expect(p.next.low, 0);
    });
    test('uses only the last window', () {
      final p = predictScore([0, 0, 0, 70, 70, 70, 70, 70, 70, 70, 70], window: 8)!;
      expect(p.next.mid, closeTo(70, 0.001));
    });
  });

  group('mock scoring', () {
    final qs = [const MockQ(0, 4), const MockQ(1, 4), const MockQ(2, 4), const MockQ(3, 4)];
    final sections = [const MockSection('Physics', 2), const MockSection('Chemistry', 2)];
    test('positive, negative, skipped, sections', () {
      final s = scoreMock(qs, {
        0: const MockAnswer(choice: 0, time: 30),
        1: const MockAnswer(choice: 3, time: 20),
        2: const MockAnswer(time: 5, review: true),
        3: const MockAnswer(choice: 3, time: 40),
      }, 1, sections);
      expect(s.score, 7); // 4 - 1 + 0 + 4
      expect(s.max, 16);
      expect((s.correct, s.wrong, s.skipped), (2, 1, 1));
      expect(s.accuracy, closeTo(66.67, 0.01));
      expect(s.verdicts, [Verdict.correct, Verdict.wrong, Verdict.skipped, Verdict.correct]);
      expect(s.sections[0].score, 3);
      expect(s.sections[0].time, 50);
      expect(s.sections[1].score, 4);
      expect(s.sections[1].skipped, 1);
    });
    test('score can go negative; nothing attempted has null accuracy', () {
      expect(scoreMock(qs, {0: const MockAnswer(choice: 1), 1: const MockAnswer(choice: 0)}, 1, const []).score, -2);
      expect(scoreMock(qs, const {}, 1, const []).accuracy, isNull);
    });
    test('points below 1 count as 1 (server rule)', () {
      expect(scoreMock([const MockQ(0, 0)], {0: const MockAnswer(choice: 0)}, 0, const []).score, 1);
    });
    test('sections parse + sectionOf', () {
      final s = parseSections([
        {'name': 'A', 'count': 2},
        {'name': '', 'count': 1},
      ], 5);
      expect([for (final x in s) x.name], ['A', 'Section 2', 'Other']);
      expect([for (final x in s) x.count], [2, 1, 2]);
      expect(sectionOf(0, s), 0);
      expect(sectionOf(2, s), 1);
      expect(sectionOf(4, s), 2);
      expect(parseSections(null, 3).single.name, 'All questions');
    });
    test('answers round trip', () {
      final a = parseMockAnswers({'0': {'choice': 2, 'time': 12, 'review': true}, 'x': {}, '3': 'bad'});
      expect(a[0]!.choice, 2);
      expect(a[0]!.review, isTrue);
      expect(a[3]!.choice, isNull);
      expect(encodeMockAnswers(a)['0'], {'choice': 2, 'time': 12, 'review': true});
    });
    test('palette states', () {
      expect(paletteState(null, false), PaletteState.notVisited);
      expect(paletteState(null, true), PaletteState.notAnswered);
      expect(paletteState(const MockAnswer(choice: 1), true), PaletteState.answered);
      expect(paletteState(const MockAnswer(review: true), true), PaletteState.review);
      expect(paletteState(const MockAnswer(choice: 1, review: true), true), PaletteState.answeredReview);
    });
  });

  group('standing', () {
    test('rank, percentile, ties, stats', () {
      final s = standingOf(70, [90, 70, 70, 50])!;
      expect(s.rank, 2);
      expect(s.percentile, 75);
      expect(s.top, 90);
      expect(s.average, 70);
      expect(standingOf(90, [90, 70])!.percentile, 100);
      expect(standingOf(40, [])!.rank, 1);
    });
  });

  test('formatting', () {
    expect(formatCountdown(3725), '1:02:05');
    expect(formatCountdown(65), '1:05');
    expect(formatCountdown(-3), '0:00');
    expect(formatSpent(65), '1m 05s');
    expect(fmtNum(2), '2');
    expect(fmtNum(2.5), '2.5');
    expect(fmtNum(0.25), '0.25');
  });

  test('mock window', () {
    final now = DateTime.utc(2026, 10, 6, 10);
    expect(mockWindow(now, DateTime.utc(2026, 10, 6, 11), null), MockWindow.upcoming);
    expect(mockWindow(now, null, DateTime.utc(2026, 10, 6, 10)), MockWindow.closed);
    expect(mockWindow(now, DateTime.utc(2026, 10, 6, 9), DateTime.utc(2026, 10, 6, 12)), MockWindow.live);
  });

  group('mastery grid', () {
    final g = parseMasteryGrid({
      'chapters': [
        {'id': 'c1', 'title': 'One', 'chapter_no': 1},
        {'id': 'c2', 'title': 'Two'},
        {'id': 'c3', 'title': 'Three'},
      ],
      'students': [
        {'id': 's1', 'name': 'Asha'},
        {'id': 's2', 'name': 'Bala'},
        {'id': 's3', 'name': 'Chitra'},
      ],
      'cells': [
        {'s': 's1', 'c': 'c1', 'e': 9, 'p': 10},
        {'s': 's1', 'c': 'c2', 'e': 8, 'p': 10},
        {'s': 's2', 'c': 'c1', 'e': 2, 'p': 10},
        {'s': 's2', 'c': 'c2', 'e': 2, 'p': 10},
        {'s': 's3', 'c': 'c3', 'e': 1, 'p': 0}, // ignored
      ],
    });
    test('cells and averages', () {
      expect(g.cell('s1', 'c1')!.pct, 90);
      expect(g.cell('s3', 'c3'), isNull);
      expect(g.chapterAverage('c1'), 55);
      expect(g.chapterAverage('c3'), isNull);
      expect(g.studentOverall('s2'), 20);
      expect(g.studentOverall('s3'), isNull);
      expect(g.chapters.first.label, 'Ch 1 · One');
    });
    test('weakest first, no-data last', () {
      final w = g.sortedWeakestFirst();
      expect([for (final s in w.students) s.id], ['s2', 's1', 's3']);
      expect([for (final c in w.chapters) c.id], ['c2', 'c1', 'c3']); // c2 avg 50 < c1 55, c3 no data
    });
    test('colour bands', () {
      expect(masteryColor(null), isNull);
      expect(masteryColor(39), isNot(masteryColor(41)));
      expect(masteryColor(80), masteryColor(100));
    });
  });

  group('tips', () {
    test('weak chapter + low attendance first, max 3', () {
      final t = insightTips(TipInput(
        weak: const [ChapterMastery('a', 'Optics', 30, 10), ChapterMastery('b', 'Waves', 55, 10)],
        attendanceLastMonth: 60,
        homeworkOnTime: 40,
        homeworkMissed: 2,
        syllabusBehind: 2,
      ));
      expect(t.length, 3);
      expect(t[0], contains('Optics'));
      expect(t[1], contains('Attendance'));
    });
    test('fallback tip when everything is fine', () {
      expect(insightTips(const TipInput()), hasLength(1));
    });
  });

  group('insights payload', () {
    test('buildInsights joins mastery, coverage, homework and exams', () {
      final d = buildInsights({
        'student_id': 's',
        'batches': [
          {'id': 'b1', 'name': 'Physics'},
        ],
        'exams': [
          {'id': 'e1', 'name': 'T1', 'exam_date': '2026-09-01', 'total_marks': 50, 'score': 25, 'rank': 3, 'class_size': 10, 'class_avg': 30, 'top_score': 45},
          {'id': 'e2', 'name': 'T2', 'exam_date': '2026-09-10', 'total_marks': 0, 'score': 5},
        ],
        'attendance': [
          {'month': '2026-09', 'attended': 9, 'total': 10},
          {'month': '2026-10', 'attended': 0, 'total': 0},
        ],
        'homework': {'due': 10, 'on_time': 6, 'late': 1},
        'chapters': [
          {'id': 'c1', 'batch_id': 'b1', 'title': 'Optics', 'planned_end': '2026-09-01'},
          {'id': 'c2', 'batch_id': 'b1', 'title': 'Waves', 'covered_at': '2026-09-01'},
        ],
        'mastery': [
          {'c': 'c1', 'e': 3, 'p': 10},
          {'c': 'c2', 'e': 9, 'p': 10},
          {'c': 'gone', 'e': 1, 'p': 1},
        ],
      }, today);
      expect(d.exams.single.pct, 50);
      expect(d.exams.single.avgPct, 60);
      expect(d.attendance.single.pct, 90);
      expect(d.hwMissed, 3);
      expect(d.hwOnTimeRate, 60);
      expect([for (final m in d.mastery) m.title], ['Optics', 'Waves']);
      expect(d.weak.single.title, 'Optics');
      expect(d.strong.single.title, 'Waves');
      expect(d.coverage.single.summary.overdue, 1);
      expect(d.coverage.single.next, ['Optics']);
      expect(d.tips.first, contains('Optics'));
      expect(d.isEmpty, isFalse);
    });
  });

  group('mock payloads', () {
    test('order falls back to natural order when invalid', () {
      expect(parseOrder([2, 0, 1], 3), [2, 0, 1]);
      expect(parseOrder([0, 0, 1], 3), [0, 1, 2]);
      expect(parseOrder([0, 5, 1], 3), [0, 1, 2]);
      expect(parseOrder(null, 2), [0, 1]);
    });
    test('student status from window + attempt', () {
      final now = DateTime.utc(2026, 10, 6, 10);
      StudentMock m(Map<String, dynamic> j) => StudentMock.fromJson({'id': 'x', ...j});
      expect(m({'opens_at': '2026-10-06T11:00:00Z'}).statusAt(now), StudentMockStatus.upcoming);
      expect(m({}).statusAt(now), StudentMockStatus.live);
      expect(m({'closes_at': '2026-10-06T09:00:00Z'}).statusAt(now), StudentMockStatus.missed);
      expect(m({'started_at': '2026-10-06T09:00:00Z', 'deadline_at': '2026-10-06T11:00:00Z'}).statusAt(now), StudentMockStatus.inProgress);
      expect(m({'started_at': '2026-10-06T08:00:00Z', 'deadline_at': '2026-10-06T09:00:00Z'}).statusAt(now), StudentMockStatus.timeUp);
      expect(m({'started_at': '2026-10-06T08:00:00Z', 'submitted_at': '2026-10-06T08:30:00Z'}).statusAt(now), StudentMockStatus.submitted);
    });
    test('IST display', () {
      expect(mockWhen(DateTime.utc(2026, 10, 6, 4, 30)), '6 Oct, 10:00 am');
      expect(mockWhen(DateTime.utc(2026, 10, 6, 12, 5)), '6 Oct, 5:35 pm');
    });
  });
}
