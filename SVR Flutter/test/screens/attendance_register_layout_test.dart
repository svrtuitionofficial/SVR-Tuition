// Monthly register: grid metrics, virtualisation, taps and layout at 320×568 @1.6×, 360×780 and 800×1280
// (any overflow fails the test).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/attendance/register_data.dart';
import 'package:svr_tuition/components/attendance/register_grid.dart';
import 'package:svr_tuition/screens/tutor/attendance_register_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _long = 'Venkatasubramaniam Krishnamoorthy Iyengar';
const _sizes = [(size: Size(320, 568), scale: 1.6), (size: Size(360, 780), scale: 1.0), (size: Size(800, 1280), scale: 1.0)];

Future<void> _pump(WidgetTester tester, Widget child, ({Size size, double scale}) v, {bool scroll = true}) async {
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
          body: scroll ? SingleChildScrollView(padding: const EdgeInsets.all(16), child: child) : child,
        ),
      ),
    ),
  );
  await tester.pump();
}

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

/// 60 students × 31 days, every day a class.
AttendanceRegister _big() => buildRegister(
  year: 2026,
  month: 10,
  todayIso: '2026-10-20',
  students: [for (var i = 0; i < 60; i++) RegisterStudent(id: 's$i', name: i == 0 ? _long : 'Student ${i.toString().padLeft(2, '0')}', active: i != 3)],
  attendance: [
    for (var d = 1; d <= 20; d++)
      for (var i = 0; i < 60; i++)
        {
          'student_id': 's$i',
          'date': '2026-10-${d.toString().padLeft(2, '0')}',
          'status': const ['present', 'absent', 'late'][(i + d) % 3],
          'late_minutes': (i + d) % 3 == 2 ? 600 : null,
        },
  ],
  leaves: const [
    {'student_id': 's1', 'start_date': '2026-10-02', 'end_date': '2026-10-25'},
  ],
);

void main() {
  setUpAll(_loadRoboto);

  test('metrics: phones scroll sideways, tablets stretch the days to the width', () {
    final phone = RegisterMetrics.fit(width: 360, height: 500, days: 31);
    expect(phone.cellW, 32);
    expect(phone.width, greaterThan(360));
    expect(phone.rowH, greaterThanOrEqualTo(kTouchTarget));
    final big = RegisterMetrics.fit(width: 320, height: 300, days: 31, textScale: 1.6);
    expect(big.rowH, greaterThan(phone.rowH));
    expect(big.footH, 0); // short viewport: rows get the room
    final tablet = RegisterMetrics.fit(width: 1280, height: 700, days: 30);
    expect(tablet.nameW, 200);
    expect(tablet.width, closeTo(1280, 0.01));
    expect(tablet.cellW, greaterThanOrEqualTo(26)); // whole month on screen, no sideways scroll
    final wide = RegisterMetrics.fit(width: 1600, height: 900, days: 30);
    expect(wide.cellW, greaterThan(phone.cellW));
    expect(wide.width, closeTo(1600, 0.01));
    // A portrait tablet cannot fit 31 days: comfortable cells, sideways scroll.
    expect(RegisterMetrics.fit(width: 800, height: 1280, days: 31).cellW, 32);
  });

  test('hit testing: day under a position, totals area is not a day', () {
    final m = RegisterMetrics.fit(width: 360, height: 500, days: 30);
    expect(m.dayAt(0), 1);
    expect(m.dayAt(m.cellW * 29 + 1), 30);
    expect(m.dayAt(m.daysW + 5), isNull);
    expect(m.dayAt(-1), isNull);
  });

  for (final v in _sizes) {
    testWidgets('60 × 31 grid builds only the visible rows at ${v.size.width}dp @${v.scale}x', (tester) async {
      final r = _big();
      await _pump(
        tester,
        AttendanceRegisterGrid(data: r, todayIso: '2026-10-20', onDayTap: (_) {}, onStudentTap: (_) {}, onCellTap: (_, _) {}),
        v,
        scroll: false,
      );
      expect(find.text('Student'), findsOneWidget);
      expect(find.text(_long), findsOneWidget);
      // Fixed-extent builder: far fewer name cells than students are mounted.
      final mounted = find.textContaining('Student ').evaluate().length;
      expect(mounted, greaterThan(0));
      expect(mounted, lessThan(45));
      expect(find.text('Student 59'), findsNothing);
      // Scrolling to the end of the month and of the roster stays overflow-free.
      await tester.drag(find.byType(AttendanceRegisterGrid), const Offset(-600, 0));
      await tester.pump();
      await tester.drag(find.byType(AttendanceRegisterGrid), const Offset(0, -900));
      await tester.pump();
      expect(find.text('Student'), findsOneWidget); // pinned corner still on screen
    });

    testWidgets('controls, legend and student summary fit ${v.size.width}dp @${v.scale}x', (tester) async {
      final r = _big();
      await _pump(
        tester,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            RegisterControls(
              batches: const [
                RegisterBatch(id: 'b1', name: '$_long evening batch', subject: 'Mathematics and Statistics'),
                RegisterBatch(id: 'b2', name: 'B', subject: 'S', isActive: false),
              ],
              batchId: 'b1',
              onBatch: (_) {},
              monthLabel: 'September 2026',
              onPrev: () {},
              onThisMonth: () {},
            ),
            const RegisterLegend(),
            RegisterStudentSummary(register: r, row: 1, onProfile: () {}),
          ],
        ),
        v,
      );
      expect(find.text('September 2026'), findsOneWidget);
      expect(find.text('Open student profile'), findsOneWidget);
      expect(find.text('Absent · approved leave'), findsWidgets);
    });
  }

  testWidgets('taps: day header opens that day (not a future one), a mark opens its cell, the name its student', (tester) async {
    final r = _big();
    final days = <int>[], cells = <(int, int)>[], students = <int>[];
    await _pump(
      tester,
      AttendanceRegisterGrid(data: r, todayIso: '2026-10-20', onDayTap: days.add, onStudentTap: students.add, onCellTap: (row, day) => cells.add((row, day))),
      _sizes[2],
      scroll: false,
    );
    final m = RegisterMetrics.fit(width: 800, height: 1280, days: 31);
    final origin = tester.getTopLeft(find.byType(AttendanceRegisterGrid));
    Offset at(int day, double y) => origin + Offset(m.nameW + (day - 0.5) * m.cellW, y);
    await tester.tapAt(at(2, m.headH / 2));
    await tester.tapAt(at(19, m.headH / 2));
    expect(days, [2, 19]);
    final firstRow = m.headH + 1 + m.rowH / 2;
    await tester.tapAt(at(3, firstRow));
    expect(cells, [(0, 3)]);
    await tester.tapAt(origin + Offset(m.nameW / 2, firstRow));
    expect(students, [0]);
  });

  testWidgets('future days in the header are not tappable', (tester) async {
    final days = <int>[];
    await _pump(tester, AttendanceRegisterGrid(data: _big(), todayIso: '2026-10-05', onDayTap: days.add), _sizes[2], scroll: false);
    final m = RegisterMetrics.fit(width: 800, height: 1280, days: 31);
    final origin = tester.getTopLeft(find.byType(AttendanceRegisterGrid));
    await tester.tapAt(origin + Offset(m.nameW + 5.5 * m.cellW, m.headH / 2)); // the 6th
    await tester.tapAt(origin + Offset(m.nameW + 4.5 * m.cellW, m.headH / 2)); // the 5th (today)
    expect(days, [5]);
  });
}
