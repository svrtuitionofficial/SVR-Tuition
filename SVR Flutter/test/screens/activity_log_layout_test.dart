// Admin payment activity rows at the sizes that break layouts: a 320 dp phone at 1.6× text, a 360 dp phone,
// an 800 dp tablet and a 1280 dp landscape tablet. Any RenderFlex overflow fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/admin/activity_log_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [
  (size: Size(320, 568), scale: 1.6),
  (size: Size(360, 780), scale: 1.0),
  (size: Size(800, 1280), scale: 1.0),
  (size: Size(1280, 800), scale: 1.0),
];

const _long = 'Venkatasubramaniam Krishnamoorthy Iyengar';

/// flutter_test's default font draws every glyph 1 em wide; load the SDK's Roboto so widths are realistic.
Future<void> _loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final name in const ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']) {
    final f = File('${dir.path}/$name');
    if (f.existsSync()) loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

void main() {
  setUpAll(_loadRoboto);
  final now = DateTime.now().toUtc();
  final entries = [
    ActivityEntry(id: 'a1', action: AuditAction.edited, actorName: _long, actorRole: 'admin', studentName: _long, amount: 1250000, oldAmount: 150000, method: 'gpay', month: 9, year: 2026, at: now.subtract(const Duration(minutes: 5)).toIso8601String()),
    ActivityEntry(id: 'a2', action: AuditAction.approved, actorName: 'Anita', actorRole: 'tutor', studentName: 'Ravi', amount: 150000, method: 'cash', month: 12, year: 2026, at: now.subtract(const Duration(days: 40)).toIso8601String()),
    ActivityEntry(id: 'a3', action: AuditAction.statusChanged, actorName: 'System', newStatus: 'refunded', amount: 99999900, at: now.toIso8601String()),
    ActivityEntry(id: 'a4', action: AuditAction.deleted, actorName: _long, actorRole: 'parent', studentName: null, method: 'offline', at: now.subtract(const Duration(hours: 3)).toIso8601String()),
  ];

  for (final v in _sizes) {
    testWidgets('activity rows fit ${v.size.width}x${v.size.height} @${v.scale}x', (tester) async {
      tester.view.physicalSize = v.size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = v.scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [colorsProvider.overrideWithValue(lightColors), isDarkProvider.overrideWithValue(false)],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(spacing: 8, children: [for (final e in entries) ActivityLogRow(entry: e)]),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(ActivityLogRow), findsNWidgets(entries.length));
      expect(find.text('₹1,500 → ₹12,500'), findsOneWidget);
      expect(find.text('marked a payment Refunded'), findsOneWidget);
      expect(find.text('Admin'), findsOneWidget);
      expect(find.textContaining('GPay · Sep 2026 · 5m ago'), findsOneWidget);
    });
  }

  test('AuditAction round-trips the DB value', () {
    for (final a in AuditAction.values) {
      expect(AuditAction.parse(a.db), a);
    }
    expect(AuditAction.statusChanged.db, 'status_changed');
  });

  test('ActivityEntry survives the offline cache round trip', () {
    final e = entries.first;
    final back = ActivityEntry.fromJson(e.toJson());
    expect(back.toJson(), e.toJson());
  });
}
