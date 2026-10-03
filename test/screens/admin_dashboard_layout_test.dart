// Admin dashboard bento at the five layout sizes (portrait, phone landscape, tablet both ways). Any RenderFlex
// overflow surfaces as a FlutterError and fails the test. Harness copied from admin_parent_layout_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/auth/admin_scope.dart';
import 'package:svr_tuition/lib/churn_risk.dart';
import 'package:svr_tuition/screens/admin/analytics_screen.dart';
import 'package:svr_tuition/screens/admin/dashboard_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(780, 360), 1.0), (Size(640, 360), 1.0), (Size(1280, 800), 1.0)];

const _full = AdminOverview(
  studentsTotal: 1240,
  studentsActive: 1198,
  tutorsTotal: 48,
  tutorsActive: 45,
  parentsTotal: 1102,
  batchesTotal: 64,
  batchesActive: 61,
  monthRevenue: 987654300,
  pendingCount: 132,
  pendingAmount: 23456700,
  attendance: (total: 640, present: 580, late: 25, absent: 35),
  enrollments7d: 12,
  homework7d: 340,
);

final _risk = AdminRisk(
  risks: [
    for (var i = 0; i < 5; i++) StudentRisk(studentId: 's$i', flags: const [RiskFlag.attendance, RiskFlag.fees], reasons: const ['Attendance 40%', 'Fee overdue 30 days']),
  ],
  names: {for (var i = 0; i < 5; i++) 's$i': 'Priya Raghunathan Venkatasubramanian $i'},
);

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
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

  _forEachSize('admin search field', () => AdminSearchField(onTap: () {}));

  _forEachSize('admin dashboard bento (full admin, risk loaded)', () => AdminDashboardBento(overview: _full, scope: null, risk: _risk, onOpen: (_) {}));

  _forEachSize('admin dashboard bento (legacy fallback, risk loading)', () => const AdminDashboardBento(overview: AdminOverview(studentsActive: 3, tutorsActive: 1, batchesActive: 2, monthRevenue: 0), scope: null, riskLoading: true, onOpen: _noop));

  _forEachSize('admin dashboard bento (finance sub-admin)', () => const AdminDashboardBento(overview: _full, scope: {AdminSection.finance}, onOpen: _noop));

  _forEachSize('attendance card (nothing marked)', () => const AttendanceTodayCard(counts: (total: 0, present: 0, late: 0, absent: 0)));

  testWidgets('sub-admin scope hides links it cannot open', (tester) async {
    await _pumpAt(tester, const Size(360, 780), 1, const AdminDashboardBento(overview: _full, scope: {AdminSection.finance}, onOpen: _noop));
    expect(find.text('Month revenue'), findsOneWidget);
    expect(find.text('Pending dues'), findsOneWidget);
    expect(find.text('At-risk students'), findsNothing);
    expect(find.text('Admin Access'), findsNothing);
    expect(find.text('Students'), findsNothing);
  });
}

void _noop(String _) {}
