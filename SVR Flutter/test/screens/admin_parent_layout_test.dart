// Layout robustness: admin / parent / auth subtrees at the three sizes that break real phones —
// a 320×568 iPhone SE at 1.6× text, a 360×780 budget Android, an 800×1280 tablet. Any RenderFlex
// overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/tuition_dues.dart';
import 'package:svr_tuition/models/analytics_daily.dart';
import 'package:svr_tuition/models/attendance.dart';
import 'package:svr_tuition/models/payment.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/screens/admin/analytics_screen.dart';
import 'package:svr_tuition/screens/admin/components/check_row.dart';
import 'package:svr_tuition/screens/admin/components/user_manager.dart';
import 'package:svr_tuition/screens/admin/payments/ledger_row.dart';
import 'package:svr_tuition/screens/admin/payments/payments_common.dart';
import 'package:svr_tuition/screens/admin/payments/record_row.dart';
import 'package:svr_tuition/screens/auth/forgot_password_screen.dart';
import 'package:svr_tuition/screens/auth/login_screen.dart';
import 'package:svr_tuition/screens/auth/signup_screen.dart';
import 'package:svr_tuition/screens/parent/attendance_screen.dart';
import 'package:svr_tuition/screens/parent/components/read_only_notice.dart';
import 'package:svr_tuition/screens/parent/dashboard_screen.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/ui.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0)];

final _student = Profile(
  id: 's1',
  email: 'priya.raghunathan.longname@example.com',
  fullName: 'Priya Raghunathan Venkatasubramanian',
  role: UserRole.student,
  isActive: true,
  phone: '+919876543210',
  fatherPhone: '+919876543211',
  createdAt: '2024-11-05T00:00:00Z',
);

Map<String, dynamic> _paymentJson({required String id, required int month, String status = 'pending', String? proof}) => {
      'id': id,
      'student_id': 's1',
      'amount': 150000,
      'currency': 'INR',
      'status': status,
      'payment_method': 'gpay',
      'transaction_id': '412345678901234567890',
      'description': 'Fee payment for month $month with a fairly long description text',
      'month': month,
      'year': DateTime.now().year,
      'paid_at': status == 'paid' ? '2025-0$month-10T10:00:00Z' : null,
      'proof_url': proof,
      'created_at': '2025-0$month-01T10:00:00Z',
    };

final _payments = [
  _paymentJson(id: 'p1', month: 1, status: 'paid'),
  _paymentJson(id: 'p2', month: 2, status: 'pending', proof: 'https://example.com/proof.png'),
];

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child, {bool scroll = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: scroll ? SingleChildScrollView(child: child) : child),
      ),
    ),
  );
  await tester.pump();
  _expectNoOverflow(tester, size, scale);
}

/// Fails with the overflowing widget's creator chain, not just "overflowed by N pixels".
void _expectNoOverflow(WidgetTester tester, Size size, double scale) {
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build, {bool scroll = true}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build(), scroll: scroll);
    });
  }
}

/// The test font renders every glyph 1 em wide (about twice Roboto), which reports overflows no phone
/// shows. Load the SDK's bundled Roboto so widths match the device.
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

  _forEachSize('admin ledger row', () {
    final payments = _payments.map(Payment.fromJson).toList();
    final item = StudentDuesItem(student: _student, payments: payments, dues: computeStudentDues(_student.createdAt, _payments, DateTime.now().year));
    return LedgerRow(item: item, isLast: false, onRecord: (_, _, _, _) {}, onReviewProof: (_, _) {}, onSetStartMonth: () {}, onRemind: () {});
  });

  _forEachSize('admin record row', () {
    final p = Payment.fromJson(_payments[1]);
    return RecordRow(payment: p, student: _student, isLast: false, verifyingId: null, onEdit: () {}, onPreview: () {}, onReceipt: () {}, onVerify: (_) {}, onWhatsApp: () {});
  });

  _forEachSize('admin user row', () => UserRow(user: _student, role: UserRole.student, isLast: false, toggling: false, onEdit: () {}, onReset: () {}, onToggle: () {}, onDelete: () {}));
  _forEachSize('admin user row (opens Student 360)', () => UserRow(user: _student, role: UserRole.student, isLast: true, toggling: false, onOpen: () {}, onEdit: () {}, onReset: () {}, onToggle: () {}, onDelete: () {}));

  _forEachSize('parent attendance grid', () {
    final month = DateTime(2026, 3);
    final rows = [
      for (var d = 1; d <= 20; d++)
        Attendance.fromJson({'id': 'a$d', 'student_id': 's1', 'batch_id': 'b1', 'date': '2026-03-${d.toString().padLeft(2, '0')}', 'status': d % 5 == 0 ? 'absent' : d % 7 == 0 ? 'late' : 'present'}),
    ];
    return AttendanceMonthGrid(month: month, rows: rows);
  });

  _forEachSize('admin analytics trend table', () {
    final rows = [
      for (var d = 1; d <= 12; d++)
        AnalyticsDaily(id: '$d', date: '2026-03-${d.toString().padLeft(2, '0')}', activeStudents: 1234, attendanceRate: 87.5, paymentsCollected: 12345600, newEnrollments: 42),
    ];
    return TrendTable(rows: rows);
  });

  // A child the admin has restricted: the parent tree must say so instead of showing a bare name + email.
  _forEachSize('parent child card (payment locked)', () {
    final locked = Profile.fromJson({
      ..._student.toJson(),
      'is_payment_locked': true,
      'payment_lock_reason': 'Three months of tuition fees are outstanding for this student account.',
    });
    return ChildHeaderCard(student: locked, avatarColor: Palette.amber[500]!);
  });

  _forEachSize('parent child card (no restriction)', () => ChildHeaderCard(student: _student, avatarColor: Palette.amber[500]!));

  _forEachSize('parent no students linked', () => const NoStudentsLinked());

  // Batch roster row for a student whose profile was deactivated: badge under the subtitle, Remove on the right.
  _forEachSize(
    'admin roster row (deactivated student)',
    () => CheckRow(
      checked: true,
      onToggle: () {},
      title: _student.fullName!,
      subtitle: '${_student.email} · Enrolled: 5/11/2024',
      badge: const AppBadge(label: 'Deactivated', tone: BadgeTone.destructive),
      right: AppButton(title: 'Remove', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () {}),
    ),
  );

  test('accountIssueOf reports the strongest restriction with a reason', () {
    Profile p(Map<String, dynamic> over) => Profile.fromJson({..._student.toJson(), ...over});
    expect(accountIssueOf(_student), isNull);
    expect(accountIssueOf(p({'is_active': false}))?.label, 'Deactivated');
    // Deactivation outranks the other two.
    expect(accountIssueOf(p({'is_active': false, 'is_suspended': true, 'is_payment_locked': true}))?.label, 'Deactivated');
    expect(accountIssueOf(p({'is_suspended': true, 'is_payment_locked': true}))?.label, 'Suspended');
    expect(accountIssueOf(p({'is_suspended': true, 'suspension_reason': 'Repeated absence'}))?.reason, 'Repeated absence');
    // Blank reasons fall back to copy rather than rendering an empty line.
    expect(accountIssueOf(p({'is_payment_locked': true, 'payment_lock_reason': '   '}))?.reason, isNotEmpty);
  });

  // Auth forms must stay reachable with the on-screen keyboard up on a 320×568 phone.
  for (final (size, scale) in _sizes) {
    for (final (name, screen) in <(String, Widget)>[('login', const LoginScreen()), ('signup', SignupScreen()), ('forgot password', const ForgotPasswordScreen())]) {
      testWidgets('$name form fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
        await _pumpRouted(tester, size, scale, screen);
      });

      testWidgets('$name form fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x with the keyboard up', (tester) async {
        await _pumpRouted(tester, size, scale, screen, keyboard: 300);
      });
    }
  }
}

/// Auth screens need a GoRouter in scope (`context.go` links, `GoRouterState`).
/// [keyboard] emulates the on-screen keyboard's bottom view inset.
Future<void> _pumpRouted(WidgetTester tester, Size size, double scale, Widget screen, {double keyboard = 0}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => screen)]);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: app!,
        ),
      ),
    ),
  );
  await tester.pump();
  _expectNoOverflow(tester, size, scale);
}
