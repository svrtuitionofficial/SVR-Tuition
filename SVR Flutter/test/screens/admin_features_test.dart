// Admin command center, Student 360, attendance insights and class-QR verification: pure folds + layout at the
// sizes that break real phones (any RenderFlex overflow fails). Harness as in class_qr_layout_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/admin/activity_log_screen.dart' show auditKeyset;
import 'package:svr_tuition/screens/admin/attendance_insights_screen.dart';
import 'package:svr_tuition/screens/admin/class_qr_screen.dart' show ClassQrVerificationCard;
import 'package:svr_tuition/screens/admin/components/admin_data.dart';
import 'package:svr_tuition/screens/admin/components/today_board.dart';
import 'package:svr_tuition/screens/admin/student_360_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0)];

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
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) => _pumpAt(tester, size, scale, build()));
  }
}

TodayBoard _board() => buildTodayBoard(
  attendance: [
    {'batch_id': 'b1', 'status': 'present'},
    {'batch_id': 'b1', 'status': 'absent'},
    {'batch_id': 'b1', 'status': 'late', 'late_minutes': 25},
    {'batch_id': 'b2', 'status': 'late'},
  ],
  batches: [
    {'id': 'b1', 'name': 'Class 10 Maths'},
    {'id': 'b2', 'name': 'Class 12 Physics'},
    {'id': 'b3', 'name': 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B'},
    {'id': 'b4', 'name': 'Class 9 Science'},
  ],
  pendingApprovals: 4,
  pendingLeaves: 2,
  openDoubts: null,
  activeStudentIds: ['s1', 's2', 's3', 's4'],
  monthPayments: [
    {'student_id': 's1', 'status': 'paid'},
    {'student_id': 's2', 'status': 'pending', 'transaction_id': 'UTR123'},
    {'student_id': 's3', 'status': 'pending'},
    {'student_id': 'gone', 'status': 'paid'},
  ],
  month: 9,
);

void main() {
  group('today board', () {
    test('counts absent / late (+minutes), unmarked batches and students yet to pay', () {
      final b = _board();
      expect(b.absent, 1);
      expect(b.late, 2);
      expect(b.lateMinutes, 25);
      expect(b.unmarked, ['Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B', 'Class 9 Science']);
      // s1 paid, s2 awaiting approval with a UTR; s3 (pending, no proof) and s4 still owe.
      expect(b.feesDue, 2);
      expect(b.openDoubts, isNull);
    });

    test('round-trips through its cache JSON', () {
      final b = TodayBoard.fromJson(_board().toJson());
      expect(b.unmarked.length, 2);
      expect(b.pendingLeaves, 2);
      expect(b.feesDue, 2);
      expect(b.month, 9);
    });
  });

  group('attendance insights', () {
    final agg = aggregateAttendance(
      [
        for (var i = 0; i < 10; i++) {'student_id': 'a', 'status': i < 6 ? 'present' : 'absent'},
        for (var i = 0; i < 10; i++) {'student_id': 'b', 'status': i < 4 ? 'late' : 'present', 'late_minutes': i < 4 ? 10 : null},
        {'student_id': 'c', 'status': 'absent'},
        {'status': 'present'},
      ],
      [
        {'tutor_id': 't1', 'source': 'save'},
        {'tutor_id': 't1', 'source': 'manual'},
        {'tutor_id': 't1', 'source': 'scan'},
        {'tutor_id': 't2', 'source': 'save'},
        {'tutor_id': 't2', 'source': 'save'},
        {'tutor_id': 't2', 'source': 'save'},
      ],
    );
    StudentAttendanceStat s(String id) => agg.students.firstWhere((x) => x.id == id);

    test('late counts as attended; minutes add up', () {
      expect(s('a').percent, 60);
      expect(s('b').percent, 100);
      expect(s('b').late, 4);
      expect(s('b').lateMinutes, 40);
      expect(agg.rows, 22);
    });

    test('defaulters below the threshold, lowest first; latecomers 3+', () {
      expect(defaulters(agg.students, 75).map((x) => x.id), ['c', 'a']);
      expect(defaulters(agg.students, 50).map((x) => x.id), ['c']);
      expect(latecomers(agg.students).map((x) => x.id), ['b']);
    });

    test('QR-verified vs manual saves per tutor, busiest first', () {
      expect(agg.tutors.map((t) => t.id), ['t2', 't1']);
      expect((agg.tutors.last.qrSaves, agg.tutors.last.manualSaves, agg.tutors.last.scans), (1, 1, 1));
    });
  });

  test('student 360 month attendance counts only this month', () {
    final m = monthAttendance([
      {'date': '2026-09-02', 'status': 'present'},
      {'date': '2026-09-03', 'status': 'late', 'late_minutes': 15},
      {'date': '2026-09-04', 'status': 'absent'},
      {'date': '2026-08-30', 'status': 'absent'},
    ], '2026-09-01');
    expect((m.total, m.attended, m.late, m.lateMinutes, m.absent), (3, 2, 1, 15, 1));
  });

  test('search terms cannot break the PostgREST or-filter', () {
    expect(ilikeTerm('  Ravi, (Kumar)%* '), 'Ravi Kumar');
    expect(ilikeTerm('a"b\\c'), 'a b c');
    expect(ilikeTerm('ravi@example.com'), 'ravi@example.com');
  });

  test('activity keyset breaks created_at ties by id', () {
    expect(
      auditKeyset((at: '2026-09-28T10:00:00+00:00', id: 'abc')),
      'created_at.lt."2026-09-28T10:00:00+00:00",and(created_at.eq."2026-09-28T10:00:00+00:00",id.lt.abc)',
    );
  });

  _forEachSize(
    'today board grid',
    () => TodayBoardGrid(
      board: _board(),
      onAttendance: () {},
      onApprovals: () {},
      onLeaves: () {},
      onDoubts: () {},
      onInsights: () {},
      unmarkedSub: 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B, Class 9 Science',
    ),
  );
  _forEachSize('class QR verification card', () => const ClassQrVerificationCard(qrSaves: 128, manualSaves: 1024));
  _forEachSize('class QR verification card (not available)', () => const ClassQrVerificationCard(qrSaves: null, manualSaves: null));
  _forEachSize('marks trend bars', () => MarksTrendBars(points: [for (var i = 0; i < 12; i++) (label: 'Unit test $i', pct: (i * 9.5) % 100)]));
  _forEachSize('verification bar', () => const VerificationBar(label: 'Venkatasubramaniam Krishnamoorthy Iyengar', qr: 1234, manual: 56));

  testWidgets('today tiles route their taps', (tester) async {
    final taps = <String>[];
    await _pumpAt(
      tester,
      const Size(360, 780),
      1,
      TodayBoardGrid(
        board: _board(),
        onAttendance: () => taps.add('attendance'),
        onApprovals: () => taps.add('approvals'),
        onLeaves: () => taps.add('leaves'),
        onDoubts: () => taps.add('doubts'),
        onInsights: () => taps.add('insights'),
        unmarkedSub: '2 batches',
      ),
    );
    await tester.tap(find.text('Absent today'));
    await tester.tap(find.text('Fee approvals'));
    await tester.tap(find.text('Leave requests'));
    expect(taps, ['attendance', 'approvals', 'leaves']);
    expect(find.text('Unanswered doubts'), findsNothing);
  });
}
