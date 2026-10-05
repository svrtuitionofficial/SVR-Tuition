// Pure logic behind the admin overview fixes: CSV hardening + Excel BOM, export number/date cells, parent
// contacts, absentee grouping, tutor register sampling, trend chart maths and full-admin-only areas.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/auth/admin_scope.dart';
import 'package:svr_tuition/lib/csv_export.dart';
import 'package:svr_tuition/lib/share.dart';
import 'package:svr_tuition/models/analytics_daily.dart';
import 'package:svr_tuition/screens/admin/overview/absentees_sheet.dart';
import 'package:svr_tuition/screens/admin/overview/student_contact_sheet.dart';
import 'package:svr_tuition/screens/admin/overview/trend_chart.dart';
import 'package:svr_tuition/screens/admin/tutor_activity_screen.dart';

void main() {
  group('csv', () {
    test('formula-looking text is neutralised, numbers are not', () {
      expect(csvCell('=HYPERLINK("x")'), '"\'=HYPERLINK(""x"")"');
      expect(csvCell('+91 98765 43210'), "'+91 98765 43210");
      expect(csvCell('@SUM(A1)'), "'@SUM(A1)");
      expect(csvCell('-5'), "'-5");
      expect(csvCell(-5), '-5');
      expect(csvCell(46.0), '46');
      expect(csvCell(1500.5), '1500.5');
      expect(csvCell('Doe, Jane'), '"Doe, Jane"');
      expect(csvCell(null), '');
    });

    test('CSV files get exactly one UTF-8 BOM; other types none', () {
      expect(fileContent('a,b', 'text/csv'), '﻿a,b');
      expect(fileContent('﻿a,b', 'text/csv'), '﻿a,b');
      expect(fileContent('BEGIN:VCALENDAR', 'text/calendar'), 'BEGIN:VCALENDAR');
    });

    test('amounts are plain rupee numbers, dates IST calendar days', () {
      expect(exportRupees(150000), 1500);
      expect(exportRupees(150050), 1500.5);
      expect(exportRupees(null), 0);
      expect(exportDate('2026-10-04T20:00:00Z'), '2026-10-05'); // 01:30 IST next day
      expect(exportDate('2026-10-04'), '2026-10-04');
      expect(exportDate(''), '');
      expect(exportDate(null), '');
    });
  });

  test('contacts: parents first, unusable and duplicate numbers dropped', () {
    final c = studentContacts({'father_name': 'Ravi', 'father_phone': '98765 43210', 'mother_phone': '+91 9876543210', 'phone': '12', 'email': 'x@y'});
    expect(c, [(label: 'Father · Ravi', phone: '98765 43210')]);
    expect(studentContacts(null), isEmpty);
  });

  test('absentees: one row per student, batches merged, sorted by name', () {
    final list = groupAbsentees([
      {'student_id': 's2', 'batch': {'name': 'Maths'}, 'student': {'full_name': 'Zara'}},
      {'student_id': 's1', 'batch': {'name': 'Maths'}, 'student': {'full_name': 'arun'}},
      {'student_id': 's1', 'batch': {'name': 'Physics'}, 'student': {'full_name': 'arun'}},
    ]);
    expect(list.map((a) => a.name), ['arun', 'Zara']);
    expect(list.first.batches, ['Maths', 'Physics']);
  });

  test('scorecard: registers come from the summary, marked_by from a sample', () {
    expect(registerSample([
      {'batch_id': 'b1', 'student_id': 's1'},
      {'batch_id': 'b1', 'student_id': 's2'},
      {'batch_id': 'b1', 'student_id': 's3'},
      {'batch_id': 'b2', 'student_id': 's1'},
    ]), ['s1', 's2']);
    final out = aggregateScorecard(const ScorecardInput(
      today: '2026-10-04',
      days: 7,
      tutors: [{'id': 't1', 'full_name': 'Asha', 'email': 'a@x', 'is_active': true}],
      batchTutors: [{'batch_id': 'b1', 'tutor_id': 't1'}],
      batches: [{'id': 'b1', 'name': 'Maths', 'schedule': {'days': ['monday', 'wednesday']}}],
      enrollments: [{'batch_id': 'b1', 'student_id': 's1'}],
      // Both class days were registered, but the sampled student only appears on one of them.
      registers: [{'batch_id': 'b1', 'date': '2026-09-28'}, {'batch_id': 'b1', 'date': '2026-09-30'}],
      attendance: [{'batch_id': 'b1', 'date': '2026-09-28', 'marked_by': 't1', 'created_at': '2026-09-28T10:00:00Z'}],
    ));
    expect(out.single.compliance, 1);
    expect(out.single.sheets, 1);
    expect(out.single.lastActive, '2026-09-28T10:00:00Z');
  });

  test('trend chart maths', () {
    expect(trendIndexAt(0, 300, 30), 0);
    expect(trendIndexAt(299.9, 300, 30), 29);
    expect(trendIndexAt(500, 300, 30), 29);
    expect(trendIndexAt(10, 300, 0), 0);
    expect(trendAxisMax(TrendMetric.attendance, [40, 60]), 100);
    expect(trendAxisMax(TrendMetric.collections, [0, 0]), 1);
    expect(trendAxisMax(TrendMetric.students, [3, 9, 4]), 9);
  });

  test('System Health and Access are full-admin only', () {
    expect(adminCanOpen(null, '/admin/health'), isTrue);
    expect(adminCanOpen(const {AdminSection.insights}, '/admin/health'), isFalse);
    expect(adminCanOpen(const {AdminSection.finance}, '/admin/payments?q=a%20b'), isTrue);
    expect(studentsSearchPath('a&b c'), '/admin/students?q=a%26b+c');
  });

  testWidgets('trend chart fits 320 dp at 1.6x text and picks the tapped day', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rows = [
      for (var d = 1; d <= 30; d++) AnalyticsDaily.fromJson({'date': '2026-09-${d.toString().padLeft(2, '0')}', 'attendance_rate': 50 + d, 'payments_collected': d * 123456700}),
    ];
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)), child: app!),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: TrendChart(rows: rows, metric: TrendMetric.collections))),
      ),
    ));
    expect(tester.takeException(), isNull);
    final day1 = TrendMetric.collections.format(123456700);
    expect(find.text(day1), findsNothing); // latest day selected first
    final bars = find.descendant(of: find.byType(TrendChart), matching: find.byType(CustomPaint)).first;
    await tester.tapAt(tester.getTopLeft(bars) + const Offset(2, 50));
    await tester.pump();
    expect(find.text(day1), findsOneWidget);
  });
}
