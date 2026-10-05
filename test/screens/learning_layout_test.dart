// v4.0 Learning screens (syllabus, topic mastery, insights, mock tests) at phone 1.6x text, landscape and tablet.
// Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/learning/batch_syllabus_screen.dart';
import 'package:svr_tuition/screens/learning/insights_model.dart';
import 'package:svr_tuition/screens/learning/learning_data.dart';
import 'package:svr_tuition/screens/learning/learning_logic.dart';
import 'package:svr_tuition/screens/learning/mock_attempt_screen.dart';
import 'package:svr_tuition/screens/learning/mock_models.dart';
import 'package:svr_tuition/screens/learning/mock_result_screen.dart';
import 'package:svr_tuition/screens/shared/insights_screen.dart';
import 'package:svr_tuition/screens/shared/mock_tests_screen.dart';
import 'package:svr_tuition/screens/shared/syllabus_screen.dart';
import 'package:svr_tuition/screens/tutor/topic_mastery_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(780, 360), 1.0), (Size(800, 1280), 1.0)];
const _long = 'Electrostatic Potential and Capacitance with a very long chapter title indeed';
final _today = DateTime.utc(2026, 10, 6);

Future<void> _loadRoboto() async {
  final dir = Directory('${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

final _chapters = [
  for (var i = 0; i < 6; i++)
    SyllabusChapter(
      id: 'c$i',
      batchId: 'b1',
      title: i == 1 ? _long : 'Chapter title $i',
      chapterNo: i + 1,
      subject: 'Physics',
      plannedStart: '2026-09-${(i * 4 + 1).toString().padLeft(2, '0')}',
      plannedEnd: '2026-09-${(i * 4 + 4).toString().padLeft(2, '0')}',
      coveredAt: i < 2 ? '2026-09-0${i * 4 + 3}' : null,
      sort: i,
    ),
];

final _questions = [
  for (var i = 0; i < 12; i++)
    {
      'prompt': i == 0 ? 'A very long question prompt that goes on and on about a block sliding down an inclined plane with friction $_long' : 'Question $i?',
      'options': ['Option A text', i == 0 ? 'A long option that wraps onto several lines at large text sizes for sure' : 'Option B', 'Option C', 'Option D'],
      'correctIndex': i % 4,
      'points': 4,
      'explanation': 'Because physics.',
    },
];

final _sections = [
  {'name': 'Physics', 'count': 6},
  {'name': 'Chemistry with a long name', 'count': 6},
];

final _answers = {
  '0': {'choice': 0, 'time': 65, 'review': false},
  '1': {'choice': 2, 'time': 30, 'review': true},
  '2': {'choice': null, 'time': 12, 'review': true},
  '7': {'choice': 3, 'time': 140, 'review': false},
};

Map<String, dynamic> _insightsJson() => {
      'student_id': 's1',
      'batches': [
        {'id': 'b1', 'name': 'Class 12 Physics Morning Batch with long name', 'subject': 'Physics'},
      ],
      'exams': [
        for (var i = 0; i < 7; i++)
          {
            'id': 'e$i',
            'name': i == 6 ? 'Unit test on $_long' : 'Unit test $i',
            'exam_date': '2026-0${(i % 9) + 1}-10',
            'total_marks': 50,
            'score': 20 + i * 4,
            'rank': 7 - i,
            'class_size': 28,
            'class_avg': 30,
            'top_score': 48,
          },
      ],
      'attendance': [
        for (var m = 5; m <= 10; m++) {'month': '2026-${m.toString().padLeft(2, '0')}', 'attended': 10 + m, 'total': 22},
      ],
      'homework': {'due': 12, 'on_time': 7, 'late': 2},
      'chapters': [for (final c in _chapters) c.toJson()],
      'mastery': [
        {'c': 'c0', 'e': 18, 'p': 20},
        {'c': 'c1', 'e': 5, 'p': 20},
        {'c': 'c2', 'e': 11, 'p': 20},
      ],
    };

Future<void> _pump(WidgetTester tester, Size size, double scale, Widget child, {bool scroll = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
      home: Scaffold(body: scroll ? SingleChildScrollView(padding: const EdgeInsets.all(Spacing.lg), child: child) : child),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void _expectClean(WidgetTester tester, Size size, double scale) {
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void main() {
  setUpAll(_loadRoboto);

  for (final (size, scale) in _sizes) {
    final tag = '${size.width.toInt()}×${size.height.toInt()} @${scale}x';

    testWidgets('syllabus overview fits $tag', (tester) async {
      final overview = SyllabusOverview(
        [const BatchLite('b1', 'Class 12 Physics Morning Batch with long name', 'Physics'), const BatchLite('b2', 'Empty batch', '')],
        {'b1': _chapters},
      );
      await _pump(tester, size, scale, SyllabusOverviewView(overview: overview, today: _today, onOpen: (_) {}));
      _expectClean(tester, size, scale);
      expect(find.textContaining('Avg coverage'), findsOneWidget);
    });

    testWidgets('batch syllabus fits $tag', (tester) async {
      await _pump(
        tester,
        size,
        scale,
        BatchSyllabusView(chapters: _chapters, today: _today, busy: const {'c3'}, onToggle: (_) {}, onEdit: (_) {}, onReorder: (_, _) {}, onAdd: () {}),
        scroll: false,
      );
      _expectClean(tester, size, scale);
      await _pump(tester, size, scale, BatchSyllabusView(chapters: const [], today: _today, onToggle: (_) {}, onEdit: (_) {}, onReorder: (_, _) {}, onAdd: () {}), scroll: false);
      _expectClean(tester, size, scale);
      expect(find.text('No syllabus yet'), findsOneWidget);
    });

    testWidgets('topic mastery fits $tag', (tester) async {
      final grid = parseMasteryGrid({
        'chapters': [for (final c in _chapters) {'id': c.id, 'title': c.title, 'chapter_no': c.chapterNo, 'covered_at': c.coveredAt}],
        'students': [for (var i = 0; i < 8; i++) {'id': 's$i', 'name': i == 0 ? 'Subramanian Venkatakrishnan Ramaswamy' : 'Student $i'}],
        'cells': [
          for (var i = 0; i < 8; i++)
            for (var k = 0; k < 5; k++) {'s': 's$i', 'c': 'c$k', 'e': (i * 7 + k * 13) % 20, 'p': 20},
        ],
      }).sortedWeakestFirst();
      await _pump(
        tester,
        size,
        scale,
        TopicMasteryView(grid: grid, weakestFirst: true, onSort: (_) {}, selected: const {'s1|c1'}, onCellTap: (_, _) {}, onChapterTap: (_) {}, onTagTests: () {}, onAddSyllabus: () {}),
      );
      _expectClean(tester, size, scale);
    });

    testWidgets('insights fits $tag', (tester) async {
      await _pump(tester, size, scale, InsightsView(insights: buildInsights(_insightsJson(), _today)));
      _expectClean(tester, size, scale);
      expect(find.text('What to do next'), findsOneWidget);
      expect(find.text('Score trend'), findsOneWidget);
    });

    testWidgets('mock lists fit $tag', (tester) async {
      final now = DateTime.utc(2026, 10, 6, 10);
      StudentMock sm(int i) => StudentMock.fromJson({
            'id': 'm$i',
            'batch_name': 'Class 12 Physics Morning Batch with long name',
            'title': i == 0 ? 'JEE Main Full Mock Test 3 — Physics, Chemistry and Mathematics' : 'Mock $i',
            'duration_minutes': 180,
            'question_count': 90,
            'max_score': 300,
            'negative_marking': 1,
            'opens_at': i == 1 ? '2026-10-07T04:30:00Z' : null,
            'closes_at': i == 2 ? '2026-10-05T04:30:00Z' : null,
            'started_at': i == 3 ? '2026-10-06T09:30:00Z' : null,
            'deadline_at': i == 3 ? '2026-10-06T12:30:00Z' : null,
            'submitted_at': i == 4 ? '2026-10-06T09:00:00Z' : null,
            'score': i == 4 ? 187.75 : null,
          });
      await _pump(tester, size, scale, StudentMockListView(mocks: [for (var i = 0; i < 5; i++) sm(i)], now: now, onOpen: (_) {}));
      _expectClean(tester, size, scale);
      final tm = TutorMock.fromJson({
        'id': 't1',
        'batch_id': 'b1',
        'batch_name': 'Class 12 Physics Morning Batch with long name',
        'title': 'JEE Main Full Mock Test 3 — Physics, Chemistry and Mathematics',
        'duration_minutes': 180,
        'question_count': 90,
        'max_score': 300,
        'negative_marking': 1,
        'assigned': 40,
        'started': 30,
        'submitted': 25,
        'avg_score': 120.333,
        'top_score': 280,
        'opens_at': '2026-10-06T04:30:00Z',
        'closes_at': '2026-10-08T04:30:00Z',
      });
      await _pump(tester, size, scale, TutorMockListView(mocks: [tm], now: now, onOpen: (_) {}, onCreate: () {}));
      _expectClean(tester, size, scale);
    });

    testWidgets('mock attempt + palette fit $tag', (tester) async {
      final open = OpenMock.fromJson({
        'id': 'm1',
        'title': 'JEE Main Full Mock Test 3 — Physics, Chemistry and Mathematics',
        'duration_minutes': 180,
        'negative_marking': 1,
        'max_score': 48,
        'sections': _sections,
        'deadline_at': '2026-10-06T12:00:00Z',
        'server_now': '2026-10-06T10:00:00Z',
        'answers': _answers,
        'order': [for (var i = 0; i < 12; i++) i],
        'questions': [for (final q in _questions) Map.of(q)..remove('correctIndex')],
      });
      final remaining = ValueNotifier(4000);
      addTearDown(remaining.dispose);
      await _pump(
        tester,
        size,
        scale,
        MockAttemptView(
          open: open,
          answers: open.answers,
          visited: const {0, 1, 2, 3, 7},
          pos: 0,
          remaining: remaining,
          saveState: SaveState.offline,
          onChoose: (_) {},
          onClear: () {},
          onGoTo: (_) {},
          onReviewNext: () {},
          onPalette: () {},
          onSubmit: () {},
          onExit: () {},
        ),
        scroll: false,
      );
      _expectClean(tester, size, scale);
      expect(find.text('Save & next'), findsOneWidget);
      await _pump(tester, size, scale, MockPalette(open: open, answers: open.answers, visited: const {0, 1, 2, 3, 7}, current: 2));
      _expectClean(tester, size, scale);
    });

    testWidgets('mock result fits $tag', (tester) async {
      for (final keyVisible in [true, false]) {
        final r = MockResult.fromJson({
          'quiz_id': 'm1',
          'title': 'JEE Main Full Mock Test 3 — Physics, Chemistry and Mathematics',
          'student_name': 'Subramanian',
          'duration_minutes': 180,
          'negative_marking': 1,
          'sections': _sections,
          'started_at': '2026-10-06T09:00:00Z',
          'submitted_at': '2026-10-06T11:47:00Z',
          'closes_at': '2026-10-08T04:30:00Z',
          'auto_submitted': true,
          'key_visible': keyVisible,
          'score': -2.25,
          'max_score': 48,
          'correct': 1,
          'wrong': 2,
          'unattempted': 9,
          'answers': _answers,
          'order': [for (var i = 0; i < 12; i++) i],
          'questions': keyVisible ? _questions : [for (final q in _questions) Map.of(q)..remove('correctIndex')],
          'scores': [44, 30.5, 12, -2.25],
        });
        await _pump(tester, size, scale, MockResultView(result: r));
        _expectClean(tester, size, scale);
      }
    });
  }
}
