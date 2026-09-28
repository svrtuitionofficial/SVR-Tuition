// Attendance register: late-arrival minutes, the save-sheet entry contract, the optional class QR card and the
// change-history rows — logic plus layout at 320×568 @1.6×, 360×780 and 800×1280 (any overflow fails).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/attendance/attendance_history_sheet.dart';
import 'package:svr_tuition/components/attendance/quick_attendance.dart';
import 'package:svr_tuition/models/enums.dart';
import 'package:svr_tuition/screens/tutor/attendance_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _long = 'Venkatasubramaniam Krishnamoorthy Iyengar';
const _email = 'venkatasubramaniam.krishnamoorthy@example.com';
const _sizes = [(size: Size(320, 568), scale: 1.6), (size: Size(360, 780), scale: 1.0), (size: Size(800, 1280), scale: 1.0)];

Future<void> _pump(WidgetTester tester, Widget child, ({Size size, double scale}) v) async {
  tester.view.physicalSize = v.size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = v.scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [colorsProvider.overrideWithValue(lightColors), isDarkProvider.overrideWithValue(false)],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child))),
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

AttendanceStudent _s(AttendanceStatus status, {int? late, String? note}) =>
    AttendanceStudent(id: 's1', fullName: _long, email: _email, status: status, lateMinutes: late, note: note);

void main() {
  setUpAll(_loadRoboto);

  group('late minutes', () {
    test('labels and custom input bounds', () {
      expect(lateMinuteChoices.map(formatLateMinutes), ['10 min', '30 min', '1 hr', '2 hr']);
      expect(formatLateMinutes(90), '1 hr 30 min');
      expect(parseLateMinutes('45'), 45);
      expect(parseLateMinutes('600'), 600);
      expect(parseLateMinutes('0'), isNull);
      expect(parseLateMinutes('601'), isNull);
      expect(parseLateMinutes(''), isNull);
    });

    test('present / absent clear the late time; re-marking late keeps it', () {
      final late = _s(AttendanceStatus.late, late: 30);
      expect(late.withStatus(AttendanceStatus.present).lateMinutes, isNull);
      expect(late.withStatus(AttendanceStatus.absent).lateMinutes, isNull);
      expect(late.withStatus(AttendanceStatus.late).lateMinutes, 30);
      expect(late.withStatus(AttendanceStatus.late, lateMinutes: 10).lateMinutes, 10);
      expect(_s(AttendanceStatus.present).withStatus(AttendanceStatus.late).lateMinutes, isNull);
    });

    test('mark key: a changed late time is an unsaved change and round-trips (old caches too)', () {
      expect(_s(AttendanceStatus.late, late: 30).markKey, 'late:30');
      expect(_s(AttendanceStatus.late).markKey, 'late');
      expect(_s(AttendanceStatus.present).markKey, 'present');
      expect(_s(AttendanceStatus.late, late: 30).markKey == _s(AttendanceStatus.late, late: 10).markKey, isFalse);
      final back = _s(AttendanceStatus.absent).withMarkKey('late:120');
      expect((back.status, back.lateMinutes), (AttendanceStatus.late, 120));
      final legacy = _s(AttendanceStatus.late, late: 5).withMarkKey('present');
      expect((legacy.status, legacy.lateMinutes), (AttendanceStatus.present, null));
    });

    test('cache JSON keeps late time and note', () {
      final j = _s(AttendanceStatus.late, late: 60, note: 'Bus delay').toJson();
      final back = AttendanceStudent.fromJson(j);
      expect((back.lateMinutes, back.note), (60, 'Bus delay'));
    });
  });

  group('save-sheet entries', () {
    test('lateMinutes only with late, leave note only for an absentee on leave', () {
      expect(attendanceEntry(_s(AttendanceStatus.late, late: 30)), {'studentId': 's1', 'status': 'late', 'lateMinutes': 30});
      expect(attendanceEntry(_s(AttendanceStatus.late)), {'studentId': 's1', 'status': 'late'});
      expect(attendanceEntry(_s(AttendanceStatus.present)), {'studentId': 's1', 'status': 'present'});
      expect(attendanceEntry(_s(AttendanceStatus.absent), onLeave: true), {'studentId': 's1', 'status': 'absent', 'note': 'Approved leave'});
      expect(attendanceEntry(_s(AttendanceStatus.present), onLeave: true), {'studentId': 's1', 'status': 'present'});
    });
  });

  test('history describes marks and parses rows', () {
    expect(describeMark('late', 30), 'Late · 30 min');
    expect(describeMark('present', null), 'Present');
    expect(describeMark(null, null), '—');
    final c = AttendanceChange.fromJson({'student_id': 's1', 'old_status': 'absent', 'new_status': 'late', 'new_late_minutes': 10, 'changed_by': 't1', 'created_at': '2026-09-28T04:00:00Z'});
    expect((c.oldStatus, c.newStatus, c.newLateMinutes, c.changedAt), ('absent', 'late', 10, '2026-09-28T04:00:00Z'));
  });

  testWidgets('QR is optional: "Mark without QR" folds the card, scanning stays one tap away', (tester) async {
    var scans = 0;
    await _pump(tester, ClassQrCard(onScan: () => scans++), _sizes[1]);
    await tester.tap(find.text('Mark without QR'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Marking without QR'), findsOneWidget);
    await tester.tap(find.text('Scan class QR'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(scans, 1);
  });

  for (final v in _sizes) {
    testWidgets('late row, QR card states, late sheet and history rows fit ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        Column(
          spacing: 8,
          children: [
            ClassQrCard(onScan: () {}),
            AttendanceRosterRow(student: _s(AttendanceStatus.late, late: 90, note: 'Bus was late from the depot today'), isSelected: false, isUnsaved: true, isDark: false, c: lightColors, onToggleSelect: () {}, onStatus: (_) {}),
            const LateMinutesSheet(current: 30),
            const AttendanceChangeRow(change: AttendanceChange(studentId: 's1', oldStatus: 'present', newStatus: 'late', newLateMinutes: 120, changedBy: 't1', changedAt: '2026-09-28T04:00:00Z'), studentName: _long, byName: _long),
          ],
        ),
        v,
      );
      expect(find.text('LATE · 1 HR 30 MIN'), findsOneWidget);
    });
  }
}
