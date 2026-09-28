// "This week" card on the parent dashboard + the notification settings body: pure logic and layout at the
// sizes that break real phones (harness copied from student_layout_test.dart, Roboto loaded so widths match).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/notification_prefs.dart';
import 'package:svr_tuition/lib/tuition_dues.dart';
import 'package:svr_tuition/models/attendance.dart';
import 'package:svr_tuition/models/marks.dart';
import 'package:svr_tuition/screens/parent/components/weekly_summary_card.dart';
import 'package:svr_tuition/screens/shared/notification_settings_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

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

// Sunday 27 Sep 2026, 18:00 IST: the window is Mon 21 → Sun 27.
final _now = DateTime.parse('2026-09-27T12:30:00Z');

Attendance _att(String date, String status) => Attendance.fromJson({'id': date, 'student_id': 's1', 'batch_id': 'b1', 'date': date, 'status': status});
Marks _mark(String createdAt, num score, num? total) => Marks.fromJson({'id': createdAt, 'exam_id': 'e1', 'student_id': 's1', 'score': score, 'created_at': createdAt, 'exam': {'name': 'Unit test', 'total_marks': total}});

void main() {
  setUpAll(_loadRoboto);

  group('computeWeeklySummary', () {
    test('counts only the last 7 IST days; late counts as attended', () {
      final s = computeWeeklySummary(
        attendance: [_att('2026-09-27', 'present'), _att('2026-09-25', 'late'), _att('2026-09-21', 'absent'), _att('2026-09-20', 'present')],
        marks: [
          _mark('2026-09-26T10:00:00Z', 40, 50), // 80%
          _mark('2026-09-20T19:00:00Z', 30, null), // 21 Sep 00:30 IST → in window, total defaults to 100 → 30%
          _mark('2026-09-20T18:00:00Z', 99, 100), // 20 Sep 23:30 IST → outside
        ],
        fee: MonthStatus.verifying,
        now: _now,
      );
      expect((s.present, s.late, s.total, s.marksCount, s.marksAvg, s.fee), (2, 1, 3, 2, 55.0, MonthStatus.verifying));
    });

    test('late minutes label', () {
      expect(Attendance.fromJson({'status': 'late', 'late_minutes': 30}).lateLabel, 'Late · 30 min');
      expect(Attendance.fromJson({'status': 'late', 'late_minutes': 90}).lateLabel, 'Late · 1 h 30 min');
      expect(Attendance.fromJson({'status': 'late', 'late_minutes': 120}).lateLabel, 'Late · 2 h');
      expect(Attendance.fromJson({'status': 'late'}).lateLabel, 'Late');
      expect(Attendance.fromJson({'status': 'present', 'late_minutes': 10}).lateLabel, null);
      // Rows written before the migration must not send the column.
      expect(Attendance.fromJson({'status': 'late'}).toJson().containsKey('late_minutes'), isFalse);
    });

    test('empty week', () {
      final s = computeWeeklySummary(attendance: const [], marks: const [], now: _now);
      expect((s.present, s.total, s.marksCount, s.marksAvg, s.fee), (0, 0, 0, null, null));
    });
  });

  group('WeeklySummaryCard', () {
    _forEachSize('filled card', () => const WeeklySummaryCard(summary: (present: 12, late: 2, total: 14, marksCount: 5, marksAvg: 87.5, fee: MonthStatus.verifying)));
    _forEachSize('empty card', () => const WeeklySummaryCard(summary: (present: 0, late: 0, total: 0, marksCount: 0, marksAvg: null, fee: null)));

    testWidgets('shows the numbers', (tester) async {
      await _pumpAt(tester, const Size(360, 780), 1, const WeeklySummaryCard(summary: (present: 3, late: 0, total: 4, marksCount: 2, marksAvg: 77.6, fee: MonthStatus.due)));
      expect(find.text('3/4 classes'), findsOneWidget);
      expect(find.text('2 added · 78% avg'), findsOneWidget);
      expect(find.text('Due'), findsOneWidget);
    });
  });

  group('NotificationSettingsView', () {
    const quiet = NotificationPrefs(muted: {NotificationCategory.fees}, quietEnabled: true, quietStart: '21:30', quietEnd: '06:45');
    _forEachSize('settings with quiet hours', () => NotificationSettingsView(prefs: quiet, onChanged: (_) {}));
    _forEachSize('settings defaults', () => NotificationSettingsView(prefs: const NotificationPrefs(), onChanged: (_) {}));

    testWidgets('toggling a category reports the muted set', (tester) async {
      NotificationPrefs? changed;
      await _pumpAt(tester, const Size(360, 780), 1, NotificationSettingsView(prefs: const NotificationPrefs(), onChanged: (p) => changed = p));
      await tester.tap(find.byType(Switch).first);
      expect(changed?.muted, {NotificationCategory.chat});
    });
  });
}
