// Student home features: study streak + weekly goal, study plan, parent-visible achievements, the "Today" card and
// the exam countdown. Pure logic first, then layout at the sizes that break real phones (any RenderFlex overflow
// fails). Harness as in test/screens/v36_features_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/core/storage.dart';
import 'package:svr_tuition/lib/achievements.dart';
import 'package:svr_tuition/lib/badges.dart';
import 'package:svr_tuition/lib/student_streak.dart';
import 'package:svr_tuition/lib/study_plan.dart';
import 'package:svr_tuition/screens/student/home/streak_card.dart';
import 'package:svr_tuition/screens/student/home/study_plan_sheet.dart';
import 'package:svr_tuition/screens/student/home/today_card.dart';
import 'package:svr_tuition/screens/student/home/today_summary.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0)];
const _long = 'Class 12 CBSE Physics, Chemistry & Mathematics — Revision Test on Electrostatics and Magnetism';

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: app!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build());
    });
  }
}

Future<void> _loadRoboto() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
  final dir = Directory('$flutterRoot/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

// 2026-09-28 is a Monday (ISO week 40).
const _today = '2026-09-28';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Storage.init();
    await _loadRoboto();
  });

  group('study streak', () {
    test('IST days from timestamps and dates', () {
      expect(activeDaysFrom(['2026-09-27T20:00:00Z', '2026-09-27T10:00:00Z', '2026-09-26', null, '', 'junk']), {'2026-09-28', '2026-09-27', '2026-09-26'});
    });

    test('current run ends today, or yesterday while today is still empty', () {
      final s = computeStreak(['2026-09-26', '2026-09-27', _today], _today);
      expect((s.current, s.best, s.runStart, s.activeToday), (3, 3, '2026-09-26', true));
      final y = computeStreak(['2026-09-25', '2026-09-26', '2026-09-27'], _today);
      expect((y.current, y.activeToday), (3, false));
      expect(computeStreak(['2026-09-25', '2026-09-26'], _today).current, 0);
    });

    test('best streak and this week across a month boundary', () {
      final days = [for (var d = 1; d <= 10; d++) '2026-08-${d.toString().padLeft(2, '0')}', '2026-08-31', '2026-09-01', '2026-09-27', _today];
      final s = computeStreak(days, _today, weeklyGoal: 5);
      expect((s.current, s.best), (2, 10));
      // Week starts Monday 28 Sep: only today counts; Sunday the 27th was last week.
      expect((s.weekActive, s.goalMet), (1, false));
      expect(computeStreak(['2026-08-31', '2026-09-01'], '2026-09-01').current, 2);
    });

    test('future days are ignored; goal is clamped to 3..7', () {
      expect(computeStreak(['2026-09-29'], _today).current, 0);
      expect(clampWeeklyGoal(1), minWeeklyGoal);
      expect(clampWeeklyGoal(12), maxWeeklyGoal);
      expect(clampWeeklyGoal('x'), defaultWeeklyGoal);
      expect(computeStreak(const [], _today, weeklyGoal: 9).weeklyGoal, 7);
    });

    test('ISO week keys', () {
      expect(isoWeekKey(_today), '2026-W40');
      expect(isoWeekKey('2021-01-03'), '2020-W53');
      expect(isoWeekKey('2024-12-30'), '2025-W01');
    });
  });

  group('streak badges (additive)', () {
    test('7 / 30 day streak and weekly goal', () {
      Iterable<BadgeKind> kinds(int streak, ({int active, int goal})? week) =>
          computeBadges(studentId: 'me', studyStreak: streak, week: week).map((b) => b.kind);
      expect(kinds(6, (active: 2, goal: 5)), isEmpty);
      expect(kinds(7, null), [BadgeKind.studyStreak7]);
      expect(kinds(31, (active: 5, goal: 5)), [BadgeKind.studyStreak30, BadgeKind.weeklyGoal]);
      expect(computeBadges(studentId: 'me', homeworkStreak: 5, studyStreak: 7).map((b) => b.kind), [BadgeKind.homeworkStreak, BadgeKind.studyStreak7]);
    });
  });

  group('achievements', () {
    const streak = StudyStreak(current: 8, best: 8, weekActive: 5, weeklyGoal: 5, runStart: '2026-09-21', activeToday: true);

    test('milestones, goal and monthly badges with stable keys', () {
      final got = newAchievements(
        streak: streak,
        badges: const [EarnedBadge(BadgeKind.batchTopper, '#1 in tests'), EarnedBadge(BadgeKind.studyStreak7, '8 study days in a row')],
        todayIso: _today,
      );
      expect(got, const [
        Achievement('streak:7:2026-09-27', '7-day study streak'),
        Achievement('goal:2026-W40', 'Weekly study goal met (5/5 days)'),
        Achievement('badge:batchTopper:2026-09', 'Batch Topper badge: #1 in tests'),
      ]);
    });

    test('already reported keys and not-yet milestones are skipped; titles are capped', () {
      expect(newAchievements(streak: streak, todayIso: _today, reported: {'streak:7:2026-09-27', 'goal:2026-W40'}), isEmpty);
      expect(
        newAchievements(
          streak: const StudyStreak(current: 6, runStart: '2026-09-23', weekActive: 0),
          todayIso: _today,
        ),
        isEmpty,
      );
      final long = newAchievements(badges: [EarnedBadge(BadgeKind.top3, 'x' * 200)], todayIso: _today).single;
      expect(long.title.length, lessThanOrEqualTo(achievementTitleMax));
      expect(long.key, 'badge:top3:2026-09');
    });

    test('30-day run reports both milestones once each', () {
      final keys = newAchievements(
        streak: const StudyStreak(current: 30, runStart: '2026-08-30'),
        todayIso: _today,
      ).map((a) => a.key);
      expect(keys, ['streak:7:2026-09-05', 'streak:30:2026-09-28']);
    });
  });

  group('study plan', () {
    test('prefill splits lines, commas and semicolons, strips bullets, drops duplicates', () {
      final items = prefillTopics('1. Algebra, Trigonometry;\n- Calculus\n• algebra\n\n  ; Probability  ');
      expect(items.map((i) => i.text), ['Algebra', 'Trigonometry', 'Calculus', 'Probability']);
      expect(prefillTopics(null), isEmpty);
      expect(prefillTopics('   '), isEmpty);
    });

    test('saved plan wins over the prefill; progress counts ticks', () async {
      expect(loadStudyPlan('u1', 'e1', 'A, B').map((i) => i.text), ['A', 'B']);
      await saveStudyPlan('u1', 'e1', const [StudyItem('A', done: true), StudyItem('C')]);
      final plan = loadStudyPlan('u1', 'e1', 'A, B');
      expect(plan, const [StudyItem('A', done: true), StudyItem('C')]);
      expect(studyProgress(plan), (done: 1, total: 2));
    });
  });

  group('today summary', () {
    test('next exam: sooner of exams and test papers, exam wins a tie, past ignored', () {
      final n = nextExam(
        exams: [
          {
            'id': 'e1',
            'name': 'Maths test',
            'exam_date': '2026-10-04',
            'description': 'Algebra',
            'batch': {'subject': 'Maths'},
          },
          {'id': 'e0', 'name': 'Old', 'exam_date': '2026-09-20'},
        ],
        tests: [
          {'id': 't1', 'title': 'Physics paper', 'test_date': '2026-10-04'},
        ],
        todayIso: _today,
      )!;
      expect((n.planId, n.title, n.days, n.when, n.isExam, n.subject), ('e1', 'Maths test', 6, 'in 6 days', true, 'Maths'));
      final t = nextExam(
        exams: const [],
        tests: [
          {'id': 't2', 'title': 'Chem', 'test_date': '2026-09-29'},
        ],
        todayIso: _today,
      )!;
      expect((t.planId, t.when, t.isExam), ('paper-t2', 'tomorrow', false));
    });

    test('homework due today or tomorrow (IST), unsubmitted only', () {
      final rows = [
        {'id': 'a', 'title': 'A', 'due_date': '2026-09-29T10:00:00+00:00'},
        {'id': 'b', 'title': 'B', 'due_date': '2026-09-27T20:00:00Z'}, // 28 Sep in IST
        {'id': 'c', 'title': 'C', 'due_date': '2026-09-28'},
        {'id': 'd', 'title': 'D', 'due_date': '2026-09-30'},
        {'id': 'e', 'title': 'E', 'due_date': null},
      ];
      expect(homeworkDueSoon(rows, {'c'}, _today).map((r) => r['id']), ['b', 'a']);
    });

    test('fee due this month unless paid, verifying or exempt', () {
      final now = DateTime(2026, 9, 28);
      expect(feeDueThisMonth('2025-01-05T00:00:00Z', const [], now: now), {'month': 'September'});
      expect(
        feeDueThisMonth('2025-01-05T00:00:00Z', [
          {'month': 9, 'year': 2026, 'status': 'pending', 'amount': 150000},
        ], now: now),
        {'month': 'September', 'amount': 150000},
      );
      expect(
        feeDueThisMonth('2025-01-05T00:00:00Z', [
          {'month': 9, 'year': 2026, 'status': 'paid', 'amount': 150000},
        ], now: now),
        isNull,
      );
      expect(
        feeDueThisMonth('2025-01-05T00:00:00Z', [
          {'month': 9, 'year': 2026, 'status': 'pending', 'amount': 150000, 'transaction_id': 'UTR1'},
        ], now: now),
        isNull,
      );
    });

    test('empty only when every row is empty; a holiday hides the classes', () {
      expect(buildTodaySummary(classes: const [], dueSoon: const [], exams: const [], tests: const [], todayIso: _today).isEmpty, isTrue);
      final h = buildTodaySummary(
        classes: [
          {'name': 'Maths A', 'schedule_time': '5 PM'},
        ],
        holidayReason: 'Diwali',
        dueSoon: const [],
        exams: const [],
        tests: const [],
        todayIso: _today,
      );
      expect((h.isEmpty, h.classes.length, h.holiday), (false, 0, 'Diwali'));
    });
  });

  group('layout', () {
    final full = TodaySummary(
      classes: const [TodayClass(_long, '5:00 PM - 6:30 PM'), TodayClass('Maths A', 'Time TBD')],
      homeworkCount: 5,
      homeworkTitles: const [_long, 'Worksheet 4'],
      next: const NextExam(planId: 'e1', title: _long, date: '2026-10-04', days: 6, isExam: true, subject: 'Physics'),
      feeMonth: 'September',
      feeAmountPaise: 150000,
    );
    _forEachSize('Today card (every row)', () => TodayBody(summary: full));
    _forEachSize('Today card (nothing due)', () => const TodayBody(summary: TodaySummary()));
    _forEachSize('Today card (holiday)', () => const TodayBody(summary: TodaySummary(holiday: '')));
    _forEachSize('Streak (loading)', () => StudyStreakBody(streak: null, onGoalChanged: (_) {}));
    _forEachSize('Streak (none yet)', () => StudyStreakBody(streak: computeStreak(const [], _today), onGoalChanged: (_) {}));
    _forEachSize(
      'Streak (30 days, goal met)',
      () => StudyStreakBody(
        streak: const StudyStreak(current: 34, best: 41, weekActive: 7, weeklyGoal: 7, runStart: '2026-08-26', activeToday: true),
        onGoalChanged: (_) {},
      ),
    );
    _forEachSize('Exam countdown (none)', () => const ExamCountdownBody(next: null, uid: 'u'));
    _forEachSize(
      'Exam countdown (exam)',
      () => const ExamCountdownBody(
        next: NextExam(planId: 'e1', title: _long, date: '2026-10-04', days: 6, isExam: true, description: 'Algebra, Calculus', subject: 'Maths'),
        uid: 'u',
      ),
    );
    _forEachSize(
      'Exam countdown (tomorrow)',
      () => const ExamCountdownBody(
        next: NextExam(planId: 'p1', title: 'Chem', date: '2026-09-29', days: 1, isExam: false),
        uid: 'u',
      ),
    );
    _forEachSize('Study plan editor', () => const StudyPlanEditor(uid: 'u2', planId: 'x', description: '$_long; Optics, Waves'));
    _forEachSize('Study plan editor (empty)', () => const StudyPlanEditor(uid: 'u2', planId: 'empty', description: null));
    _forEachSize('Study plan button', () => const StudyPlanButton(uid: 'u2', planId: 'x', title: _long, description: 'A, B'));
  });
}
