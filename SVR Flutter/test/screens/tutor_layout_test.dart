import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/churn_risk.dart';
import 'package:svr_tuition/lib/fee_summary.dart';
import 'package:svr_tuition/models/batch.dart';
import 'package:svr_tuition/models/enums.dart';
import 'package:svr_tuition/models/payment.dart';
import 'package:svr_tuition/components/timings/today_tuition_schedule_widget.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/models/tuition_timing.dart';
import 'package:svr_tuition/screens/tutor/attendance_screen.dart';
import 'package:svr_tuition/screens/tutor/batches_screen.dart';
import 'package:svr_tuition/screens/tutor/fees_screen.dart';
import 'package:svr_tuition/screens/tutor/homework_screen.dart' show dueDay;
import 'package:svr_tuition/screens/tutor/homework_submissions_screen.dart' show normalizeScoreFormat;
import 'package:svr_tuition/screens/tutor/marks_screen.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/ui.dart' show AppButton;

/// Pure tutor subtrees pumped at the sizes that break layouts: a 320 dp phone at 1.6× text, a common
/// 360 dp phone, and a 800 dp tablet. Any RenderFlex overflow surfaces as a FlutterError and fails the test.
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
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
      ),
    ),
  );
  await tester.pump();
  // An overflow throws a FlutterError during layout; the test framework fails the test on it.
}

/// flutter_test's default font draws every glyph 1 em wide (about twice a real font), which would flag
/// overflows no phone shows. Load the SDK's Roboto (the app's default family) so widths are realistic.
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
  final students = [
    for (var i = 0; i < 3; i++)
      AttendanceStudent(id: 's$i', fullName: i == 1 ? null : _long, email: _email, status: AttendanceStatus.values[i], phone: '9876543210'),
  ];

  for (final v in _sizes) {
    testWidgets('attendance roster rows fit ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        Column(
          spacing: 8,
          children: [
            for (var i = 0; i < students.length; i++)
              AttendanceRosterRow(student: students[i], isSelected: i == 0, isUnsaved: i != 1, isDark: false, c: lightColors, onToggleSelect: () {}, onStatus: (_) {}),
          ],
        ),
        v,
      );
      expect(find.byType(AttendanceRosterRow), findsNWidgets(3));
    });

    testWidgets('marks entry card fits ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        MarksStudentCard(
          student: const StudentMark(studentId: 'm1', fullName: _long, email: _email, score: 87.5, remarks: 'Consistently strong; watch the algebra section.', marksheetPhotos: [MarksheetPhoto(url: 'https://x/1.jpg', name: 'one.jpg'), MarksheetPhoto(url: 'https://x/2.jpg', name: 'two.jpg')]),
          totalMarks: 100,
          uploading: null,
          onDraft: (_) {},
          onCommit: (_) {},
          onRemovePhoto: (_) {},
          onUpload: (_) {},
        ),
        v,
      );
      expect(find.text('88%'), findsOneWidget);
    });

    testWidgets('fee ledger row fits ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        const FeeLedgerRow(
          payment: Payment(id: 'p1', studentId: 's1', amount: 150000, status: PaymentStatus.paid, paymentMethod: 'gpay', transactionId: 'UPI1234567890ABCDEF', month: 9, year: 2026, verifiedBy: 'admin'),
          studentName: _long,
          canEdit: true,
          last: false,
          onEdit: _noop,
          onUndo: _noop,
        ),
        v,
      );
      expect(find.textContaining('GPay'), findsOneWidget);
    });

    testWidgets('fee month summary fits ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        FeeMonthSummaryCard(
          label: 'September 2026',
          summary: const FeeMonthSummary(collectedPaise: 12345600, collectedCount: 82, awaitingPaise: 450000, awaitingCount: 3, dueStudents: 17),
          canGoForward: false,
          onPrev: _noop,
          onNext: _noop,
        ),
        v,
      );
      expect(find.text('Still due'), findsOneWidget);
    });

    testWidgets('fee approval row fits ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        const FeeApprovalRow(
          payment: Payment(id: 'p2', studentId: 's1', amount: 150000, status: PaymentStatus.pending, paymentMethod: 'upi', transactionId: '412345678901', proofUrl: 'payment-proofs/s1/x.jpg', month: 9, year: 2026),
          studentName: _long,
          busy: false,
          last: true,
          onReview: _noop,
          onApprove: _noop,
          onReject: _noop,
        ),
        v,
      );
      expect(find.text('Approve'), findsOneWidget);
      expect(find.textContaining('UPI'), findsOneWidget);
    });

    testWidgets('batch card fits ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        TutorBatchCard(
          item: const BatchWithCount(
            batch: Batch(id: 'b1234567890', name: 'Class 10 Mathematics Evening Batch', subject: 'Mathematics', description: 'Board exam preparation with weekly tests.', schedule: {'days': ['monday', 'wednesday', 'friday'], 'time': '6:00 PM - 7:30 PM'}),
            studentCount: 42,
            studentIds: ['s1', 's2'],
          ),
          atRisk: const [
            RiskRow(StudentRisk(studentId: 's1', flags: [RiskFlag.attendance, RiskFlag.fees], reasons: ['Absent 4 of last 6 classes', 'Fees pending 2 months']), _long),
            RiskRow(StudentRisk(studentId: 's2', flags: [RiskFlag.homework], reasons: ['3 homework not submitted']), 'Priya'),
          ],
          onAttendance: () {},
          onMessage: () {},
          onChat: (_) {},
        ),
        v,
      );
      expect(find.text('42 students'), findsOneWidget);
    });

    testWidgets('inactive batch card badges and disables actions ${v.size.width}dp @${v.scale}x', (tester) async {
      await _pump(
        tester,
        TutorBatchCard(
          item: const BatchWithCount(
            batch: Batch(id: 'b9', name: 'Class 12 Physics Morning Batch (archived)', subject: 'Physics', isActive: false, schedule: {'days': ['tuesday'], 'time': '6:00 AM - 7:30 AM'}),
            studentCount: 0,
            studentIds: [],
          ),
          atRisk: const [],
          onAttendance: _noop,
          onMessage: _noop,
          onChat: _ignore,
        ),
        v,
      );
      expect(find.text('Inactive'), findsOneWidget);
      // Attendance only loads active batches, so both actions must be unreachable.
      for (final b in tester.widgetList<AppButton>(find.byType(AppButton))) {
        expect(b.disabled, isTrue, reason: b.title);
      }
    });

    testWidgets("today's tuition schedule card fits ${v.size.width}dp @${v.scale}x", (tester) async {
      await _pump(
        tester,
        const TodayTuitionScheduleWidget(
          timing: TuitionTiming(
            id: 't1',
            date: '2026-09-20',
            morningActive: true,
            morningStartTime: '06:00',
            morningEndTime: '08:00',
            morningNotes: 'Mathematics formula test and long problem-solving drill for the board batch',
            eveningActive: true,
            eveningStartTime: '17:30',
            eveningEndTime: '20:30',
            eveningNotes: 'Science chapter 4 revision and doubt clearing',
          ),
          role: UserRole.tutor,
        ),
        v,
      );
      expect(find.text("Today's Tuition Schedule"), findsOneWidget);
    });
  }

  // Pure rules the screens above depend on; cheap to pin, expensive to get wrong.
  test('typed marks are raw marks, validated against the exam total', () {
    expect(parseTypedMarks('46', 60), 46);
    expect(parseTypedMarks('46/60', 60), 46); // not 77% of 100
    expect(parseTypedMarks('46/50', 60), isNull); // denominator must be the exam total
    expect(parseTypedMarks('61', 60), isNull);
    expect(parseTypedMarks('20', 20), 20);
    expect(parseTypedMarks('', 60), isNull);
    expect(parseTypedMarks('abc', 60), isNull);
  });

  test('homework due dates compare on the calendar part only', () {
    expect(dueDay('2026-09-20T23:59:59.000Z'), '2026-09-20');
    expect(dueDay('2026-09-20'), '2026-09-20');
    expect(dueDay(null), isNull);
    expect(dueDay(''), isNull);
  });

  test('homework and test-paper grading share one rule', () {
    expect(normalizeScoreFormat('80'), '80/100');
    expect(normalizeScoreFormat('45/50'), '45/50');
    expect(normalizeScoreFormat(''), ''); // empty clears the grade back to NULL = pending
    expect(normalizeScoreFormat('A+'), isNull);
  });
}

void _ignore(Object? _) {}

void _noop() {}
