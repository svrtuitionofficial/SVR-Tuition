// Layout robustness for the Progress sections, the marks chart and the offline downloads row at the sizes
// that break real phones (same harness as student_layout_test.dart). Pure widgets only, no network.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/components/files/save_offline_button.dart';
import 'package:svr_tuition/lib/offline_files.dart';
import 'package:svr_tuition/lib/progress_stats.dart';
import 'package:svr_tuition/screens/student/downloads_screen.dart';
import 'package:svr_tuition/screens/student/progress_screen.dart';
import 'package:svr_tuition/ui/ui.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _longTitle = 'Trigonometric Identities & Heights and Distances — Chapter 9 Revision Worksheet';

ExamPoint _exam(String name, num score, num total, String date) => ExamPoint(name: name, date: date, score: score, total: total, percentage: score / total * 100);

final _points = [
  _exam('Unit Test 1', 62, 100, '2026-01-10'),
  _exam('Unit Test 2', 41, 50, '2026-01-24'),
  _exam('Mid Term', 88, 100, '2026-02-12'),
  _exam(_longTitle, 47, 50, '2026-03-02'),
];

const _saved = OfflineItem(url: 'https://files.example.com/a.pdf', name: 'a.pdf', title: _longTitle, kind: OfflineKind.homework, savedAt: '2026-03-01T10:00:00Z', bytes: 2457600);

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))),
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
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) => _pumpAt(tester, size, scale, build()));
  }
}

/// The test font renders every glyph 1 em wide; load the SDK's Roboto so widths match the device.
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

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadRoboto();
  });

  _forEachSize('marks chart (4 exams)', () => AppCard(child: MarksChart(points: _points)));
  _forEachSize('marks chart (1 exam)', () => AppCard(child: MarksChart(points: [_points.last])));
  _forEachSize('homework streak section', () => const HomeworkStreakSection(streak: HomeworkStreak(current: 12, best: 27, onTime: 131, total: 140)));
  _forEachSize('attendance section', () => const AttendanceProgressSection(summary: AttendanceProgress(rate30: 92, present: 180, late: 14, absent: 9)));
  _forEachSize('downloads row', () => Column(children: [OfflineFileRow(item: _saved, onOpen: () {}, onRemove: () {})]));
  _forEachSize('save offline button', () => const Row(children: [Expanded(child: AppText(_longTitle, maxLines: 1)), SaveOfflineButton(item: _saved)]));

  testWidgets('chart: summary semantics, latest selected, tap picks a point', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpAt(tester, const Size(360, 780), 1, AppCard(child: MarksChart(points: _points)));
    expect(find.bySemanticsLabel(RegExp(r'Average 82%, latest 94%')), findsOneWidget);
    expect(find.text(_longTitle), findsOneWidget);
    expect(find.text('47/50 · 2 Mar 2026'), findsOneWidget);

    // Leftmost point = oldest exam.
    final chart = tester.getRect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString() == '_MarksPainter'));
    await tester.tapAt(Offset(chart.left + 36, chart.center.dy));
    await tester.pump();
    expect(find.text('Unit Test 1'), findsOneWidget);
    expect(find.text('62%'), findsOneWidget);
    handle.dispose();
  });
}
