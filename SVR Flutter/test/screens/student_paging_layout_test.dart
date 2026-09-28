// Layout of the student widgets added or reshaped for paging and the quiz attempt, at the sizes that break
// real phones (see student_layout_test.dart), plus the rebuild isolation of the quiz navigator.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/hooks/use_paged_query.dart';
import 'package:svr_tuition/models/functions.dart';
import 'package:svr_tuition/screens/student/paging/paged_show_more.dart';
import 'package:svr_tuition/screens/student/question_papers/folder_contents.dart';
import 'package:svr_tuition/screens/student/question_papers/qp_data.dart';
import 'package:svr_tuition/screens/student/quiz_attempt_screen.dart';
import 'package:svr_tuition/screens/student/quizzes_screen.dart';
import 'package:svr_tuition/ui/ui.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(412, 915), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _longTitle = 'Weekly Revision · Trigonometric Identities & Heights and Distances — Chapter 9';

StudentQuiz _quiz({String? startedAt, String? submittedAt, double? score, bool timedOut = false}) => StudentQuiz(
  id: 'q1',
  batchId: 'b1',
  batchName: 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B',
  title: _longTitle,
  durationMinutes: 120,
  maxScore: 100,
  questionCount: 100,
  startedAt: startedAt,
  submittedAt: submittedAt,
  score: score,
  timedOut: timedOut,
);

final _questions = [
  for (var i = 0; i < 100; i++)
    QuizQuestion(
      prompt: 'Question ${i + 1}: a projectile is launched at 45° with an initial speed of 30 m/s. Ignoring air resistance, what is its horizontal range?',
      options: const [
        'About 92 metres, because the range formula gives v² sin(2θ) / g',
        'About 46 metres',
        'About 30 metres',
        'It cannot be determined without the mass',
      ],
      points: 4,
    ),
];

PagedData<int> _paged({int loaded = 20, bool hasMore = true, bool loadingMore = false, Object? moreError}) => PagedData<int>(
  items: List.generate(loaded, (i) => i),
  loading: false,
  refreshing: false,
  loadingMore: loadingMore,
  hasMore: hasMore,
  error: null,
  moreError: moreError,
  fromCache: false,
  loadMore: () async {},
  refresh: () async {},
  refetch: () async {},
  update: (_) {},
);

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
  await tester.pump();
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build());
      // Entrance animations and their delayed timers run out before the test ends.
      await tester.pump(const Duration(seconds: 1));
    });
  }
}

/// The test font renders every glyph 1 em wide; load the SDK's Roboto so widths match the device.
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

Widget _attempt(ValueNotifier<int> index, ValueNotifier<List<int?>> answers, ValueNotifier<List<int>> flagged, {bool submitting = false}) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  spacing: 12,
  children: [
    QuizAnsweredCount(answers: answers, total: _questions.length),
    QuizNavigator(total: _questions.length, index: index, answers: answers, flagged: flagged),
    QuizCurrentQuestion(
      questions: _questions,
      index: index,
      answers: answers,
      flagged: flagged,
      onChoose: (q, o) => answers.value = [...answers.value]..[q] = o,
      onToggleFlag: (_) {},
      onClear: (_) {},
    ),
    QuizAttemptActions(index: index, total: _questions.length, submitting: submitting, onSubmit: () {}),
  ],
);

void main() {
  setUpAll(_loadRoboto);

  _forEachSize(
    'quiz attempt (100 questions, some answered and flagged)',
    () => _attempt(ValueNotifier(41), ValueNotifier([for (var i = 0; i < 100; i++) i.isEven ? i % 4 : null]), ValueNotifier([3, 41, 99])),
  );
  _forEachSize(
    'quiz attempt (last question, submitting)',
    () => _attempt(ValueNotifier(99), ValueNotifier(List<int?>.filled(100, null)), ValueNotifier(const []), submitting: true),
  );

  _forEachSize('quiz card (to attempt)', () => StudentQuizCard(quiz: _quiz()));
  _forEachSize('quiz card (resume)', () => StudentQuizCard(quiz: _quiz(startedAt: '2026-09-28T09:00:00Z')));
  _forEachSize(
    'quiz card (completed, time ended)',
    () => StudentQuizCard(
      quiz: _quiz(startedAt: '2026-09-28T09:00:00Z', submittedAt: '2026-09-28T11:00:00Z', score: 87.5, timedOut: true),
    ),
  );

  _forEachSize(
    'subfolders (45, a page at a time)',
    () => SubfoldersSection(
      subfolders: [for (var i = 0; i < 45; i++) DriveFolder(id: 'f$i', name: 'Chapter ${i + 1} — Previous Year Board Question Papers With Solutions')],
      onOpen: (_) {},
    ),
  );

  _forEachSize('paged show more', () => PagedShowMore(data: _paged(), total: 1234));
  _forEachSize(
    'paged show more (failed page)',
    () => PagedShowMore(data: _paged(moreError: Exception('Connection closed before full header was received')), total: 1234),
  );

  testWidgets('paged show more keeps the counted wording and disappears at the end', (tester) async {
    await _pumpAt(tester, const Size(360, 780), 1, PagedShowMore(data: _paged(loaded: 20), total: 55));
    expect(find.textContaining('(35 left)'), findsOneWidget);
    await _pumpAt(tester, const Size(360, 780), 1, PagedShowMore(data: _paged(loaded: 55, hasMore: false), total: 55));
    expect(find.byType(AppButton), findsNothing);
  });

  testWidgets('answering or moving repaints chips and the question, never the navigator', (tester) async {
    final semantics = tester.ensureSemantics();
    final index = ValueNotifier(0);
    final answers = ValueNotifier(List<int?>.filled(100, null));
    final flagged = ValueNotifier(const <int>[]);
    await _pumpAt(tester, const Size(360, 780), 1, _attempt(index, answers, flagged));
    await tester.pump(const Duration(seconds: 1));

    Wrap grid() => tester.widget<Wrap>(find.descendant(of: find.byType(QuizNavigator), matching: find.byType(Wrap)));
    final before = grid();
    expect(find.text('0/100 answered'), findsOneWidget);
    expect(find.bySemanticsLabel('Question 1'), findsOneWidget);

    // Choose the first option of question 1.
    await tester.ensureVisible(find.textContaining('About 92 metres'));
    await tester.tap(find.textContaining('About 92 metres'));
    await tester.pump();
    expect(answers.value[0], 0);
    expect(find.text('1/100 answered'), findsOneWidget);
    expect(find.bySemanticsLabel('Question 1, answered'), findsOneWidget);
    expect(find.bySemanticsLabel('Question 2'), findsOneWidget);
    expect(identical(grid(), before), isTrue, reason: 'the grid of 100 chips was not rebuilt');

    // Jump to question 7 from the grid, then Next.
    await tester.ensureVisible(find.bySemanticsLabel('Question 7'));
    await tester.tap(find.bySemanticsLabel('Question 7'));
    await tester.pump();
    expect(index.value, 6);
    expect(find.textContaining('Question 7 of 100'), findsOneWidget);
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(index.value, 7);
    expect(identical(grid(), before), isTrue);
    await tester.pump(const Duration(seconds: 1));

    flagged.value = [7];
    await tester.pump();
    expect(find.bySemanticsLabel('Question 8, flagged'), findsOneWidget);
    expect(identical(grid(), before), isTrue);
    semantics.dispose();
  });
}
