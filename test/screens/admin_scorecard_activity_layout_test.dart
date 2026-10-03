// Layout robustness for the tutor scorecard card / details sheet and the payment activity row, at the sizes that
// break real phones (incl. phone landscape). Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/admin/activity_screen.dart';
import 'package:svr_tuition/screens/admin/tutor_activity_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(640, 360), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

final _tutor = TutorScore(
  id: 't1',
  name: 'Venkatasubramanian Raghunathan Krishnamurthy',
  email: 'venkatasubramanian.raghunathan@example.com',
  phone: '+919876543210',
  lastActive: '2026-09-30T10:00:00Z',
  active: true,
  batches: const [
    BatchScore(id: 'b1', name: 'Class 10 Mathematics — Evening Batch (CBSE board revision)', students: 34, due: 12, marked: 9, toGrade: 14, openDoubts: 6, marksPct: 71.4),
    BatchScore(id: 'b2', name: 'Physics', students: 18, due: 8, marked: 8, toGrade: 0, openDoubts: 0),
  ],
  students: 52,
  sheets: 17,
  homework: 12,
  tests: 4,
  graded: 88,
  qrSaves: 10,
  manualSaves: 7,
  doubtsAnswered: 23,
  gradingHours: 96,
  responseHours: 30,
  marksPct: 71.4,
);

final _edited = ActivityEntry(
  id: 'e1',
  action: AuditAction.edited,
  actorName: 'Priya Raghunathan Venkatasubramanian',
  actorRole: 'admin',
  studentName: 'Karthikeyan Subramaniam Iyer',
  amount: 1250050,
  oldAmount: 1000000,
  method: 'gpay',
  month: 9,
  year: 2026,
  oldStatus: 'pending',
  newStatus: 'paid',
  at: DateTime.now().subtract(const Duration(days: 3)).toIso8601String(),
);

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
}

void _expectNoOverflow(WidgetTester tester, Size size, double scale) {
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

/// Same column rule as the scorecard grid.
Widget _grid(double width, Widget card) {
  final cols = width >= 1200 ? 3 : width >= 600 ? 2 : 1;
  return Padding(
    padding: const EdgeInsets.all(16),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [for (var i = 0; i < cols; i++) Expanded(child: card)]),
  );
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

void main() {
  setUpAll(_loadRoboto);

  for (final (size, scale) in _sizes) {
    final tag = '${size.width.toInt()}×${size.height.toInt()} @${scale}x';

    testWidgets('tutor score card grid fits $tag', (tester) async {
      await _pumpAt(tester, size, scale, _grid(size.width, TutorScoreCard(tutor: _tutor, rank: 12, onTap: () {})));
      _expectNoOverflow(tester, size, scale);
    });

    testWidgets('tutor score details fit $tag', (tester) async {
      await _pumpAt(tester, size, scale, Padding(padding: const EdgeInsets.all(16), child: TutorScoreDetails(tutor: _tutor)));
      _expectNoOverflow(tester, size, scale);
    });

    testWidgets('activity row (expanded diff) fits $tag', (tester) async {
      await _pumpAt(tester, size, scale, Padding(padding: const EdgeInsets.all(16), child: ActivityRow(entry: _edited)));
      await tester.tap(find.byType(ActivityRow));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Before'), findsOneWidget);
      _expectNoOverflow(tester, size, scale);
    });
  }
}
