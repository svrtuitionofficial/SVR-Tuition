// Layout of the student learning additions (mistake notebook, practice, "Due soon", save-all, urgency card) at the
// sizes that break real phones; any RenderFlex overflow fails. Harness as in v36_features_test.dart.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/components/files/save_all_offline_button.dart';
import 'package:svr_tuition/lib/date_utils.dart' show getTodayIST;
import 'package:svr_tuition/lib/mistakes.dart';
import 'package:svr_tuition/models/models.dart';
import 'package:svr_tuition/screens/student/homework/due_soon.dart';
import 'package:svr_tuition/screens/student/homework/homework_card.dart';
import 'package:svr_tuition/screens/student/homework/homework_item.dart';
import 'package:svr_tuition/screens/student/mistakes_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0)];
const _long = 'Trigonometric Identities & Heights and Distances — Chapter 9 Revision Worksheet';
const _longBatch = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';
String _iso(int days) => DateTime.now().add(Duration(days: days)).toIso8601String().substring(0, 10);

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child, {bool scroll = true}) async {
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
        home: scroll
            ? Scaffold(
                body: SingleChildScrollView(
                  child: Padding(padding: const EdgeInsets.all(16), child: child),
                ),
              )
            : child,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build, {bool scroll = true, Future<void> Function(WidgetTester t)? then}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build(), scroll: scroll);
      if (then != null) {
        await then(tester);
        final e = tester.takeException();
        expect(e, isNull, reason: '$e');
      }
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

MistakeItem _mistake(int i, {int? chosen = 0}) => MistakeItem(
  quizId: 'q1',
  quizTitle: _long,
  batchName: _longBatch,
  submittedAt: '2026-09-20T10:00:00Z',
  index: i,
  prompt: 'If sin θ + cos θ = √2, find the value of tan θ + cot θ, showing every identity you use along the way.',
  options: const ['1', '2', 'An unexpectedly long option that wraps onto several lines at large text sizes', '√2'],
  chosen: chosen,
  correctIndex: 1,
  explanation: 'Square both sides: 1 + 2 sin θ cos θ = 2, so sin θ cos θ = ½ and tan θ + cot θ = 1 / (sin θ cos θ) = 2.',
);

HomeworkItem _hw(String id, int days) => HomeworkItem(
  hw: Homework(id: id, title: _long, description: 'Exercise 9.1 and 9.2', batchId: 'b1', dueDate: _iso(days), homeworkType: HomeworkType.write),
  batch: const BatchLite(id: 'b1', name: _longBatch, subject: 'Mathematics'),
);

void main() {
  setUpAll(_loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  _forEachSize('mistake tile (wrong pick)', () => MistakeTile(item: _mistake(0), mastered: true));
  _forEachSize('mistake tile (not answered)', () => MistakeTile(item: _mistake(1, chosen: null)));
  _forEachSize(
    'mistake group card, expanded and selected',
    () => MistakeGroupCard(
      group: MistakeGroup(
        quizId: 'q1',
        title: _long,
        batchName: _longBatch,
        submittedAt: '2026-09-20T10:00:00Z',
        items: [_mistake(0), _mistake(1, chosen: null)],
      ),
      mastered: const {},
      expanded: true,
      selected: true,
      onToggleExpanded: () {},
      onToggleSelected: () {},
    ),
  );
  _forEachSize(
    'practice: question, then feedback after a pick',
    () => MistakePracticeScreen(uid: 'u1', items: [_mistake(0), _mistake(1)]),
    scroll: false,
    then: (t) async {
      final option = find.text('An unexpectedly long option that wraps onto several lines at large text sizes').first;
      await t.ensureVisible(option);
      await t.pump();
      await t.tap(option);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Not quite'), findsOneWidget);
    },
  );
  _forEachSize('due soon block', () => HomeworkDueSoon(items: [_hw('a', -3), _hw('b', 0), _hw('c', 2)], total: 7, today: getTodayIST(), onOpen: (_) {}));
  _forEachSize(
    'homework card due in two days (amber)',
    () => HomeworkCard(hw: _hw('c', 2), index: 0, onOpen: () {}, onSubmit: () {}, onRetry: () {}, onDiscard: () {}),
  );
  _forEachSize('save all for offline (idle)', () => SaveAllOfflineButton(load: () async => const []));
  _forEachSize(
    'save all for offline (running, cancel shown)',
    () => SaveAllOfflineButton(load: () => Completer<List<Never>>().future),
    then: (t) async {
      await t.tap(find.text('Save all for offline'));
      await t.pump();
      expect(find.text('Preparing…'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    },
  );
}
