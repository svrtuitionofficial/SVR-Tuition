// Fee automation UI at the sizes that break real phones: 320×568 at 1.6× text, 360×780, landscape 780×360 and an
// 800×1280 tablet. Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/components/payments/fee_due_cards.dart';
import 'package:svr_tuition/components/payments/payment_confirmation_modal.dart';
import 'package:svr_tuition/core/storage.dart';
import 'package:svr_tuition/components/payments/fee_status_timeline.dart';
import 'package:svr_tuition/lib/bank_statement.dart';
import 'package:svr_tuition/lib/fee_engine.dart';
import 'package:svr_tuition/lib/tuition_dues.dart';
import 'package:svr_tuition/lib/upi_payment.dart' show PendingUpiMonth;
import 'package:svr_tuition/screens/admin/payments/fee_plans_view.dart';
import 'package:svr_tuition/screens/admin/payments/fee_plans_sheets.dart';
import 'package:svr_tuition/screens/admin/payments/reconcile_data.dart';
import 'package:svr_tuition/screens/admin/payments/reconcile_view.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(800, 1280), 1.0)];

const _long = 'Subramanian Venkatakrishnan Ramaswamy Iyer';
const _sid = '3f0e9a52-8c1b-4d7e-9a11-2b6c5d4e7f80';
final _now = DateTime.now();
final _ym = ymOf(_now.year, _now.month);

FeeSchedule get _schedule => FeeSchedule(
      rules: const FeeRules(dueDay: 1, graceDays: 0, lateFeeType: LateFeeType.flat, lateFeeValue: 5000, lateFeeRecurring: true, lateFeeCapPaise: 20000),
      plans: [FeePlan(batchId: 'b', monthlyFeePaise: 9999900, fromYm: _ym - 6)],
      enrollments: const [FeeEnrollment(batchId: 'b', startYm: 0)],
      overrides: [FeeOverride(studentId: _sid, discountType: DiscountType.percent, discountValue: 10, label: 'Scholarship for siblings', fromYm: _ym - 6)],
    );

StudentDuesSummary get _dues => computeStudentDues('${_now.year - 1}-01-01T00:00:00Z', [
      {'month': _now.month, 'year': _now.year, 'status': 'paid', 'amount': 100000}, // part payment this month
    ], _now.year, schedule: _schedule);

List<Map<String, dynamic>> get _payments => [
      {'id': 'p1', 'month': 1, 'year': _now.year, 'status': 'pending', 'amount': 9999900, 'transaction_id': '612345678901', 'bundle_ref': 'SVR-ABCD-0126M3', 'created_at': _now.toIso8601String()},
      {'id': 'p2', 'month': 2, 'year': _now.year, 'status': 'pending', 'amount': 9999900, 'transaction_id': '612345678901', 'bundle_ref': 'SVR-ABCD-0126M3', 'created_at': _now.toIso8601String()},
      {'id': 'p3', 'month': 3, 'year': _now.year, 'status': 'paid', 'amount': 150000, 'transaction_id': '612345678902', 'verified_at': _now.toIso8601String()},
      {'id': 'p4', 'month': 4, 'year': _now.year, 'status': 'failed', 'amount': 150000, 'transaction_id': '612345678903', 'updated_at': _now.toIso8601String()},
    ];

FeeAdminData get _admin => FeeAdminData(
      batches: const [FeeBatch(id: 'b', name: 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B', subject: 'Physics, Chemistry and Mathematics'), FeeBatch(id: 'c', name: 'No plan batch')],
      plans: [FeePlan(id: '1', batchId: 'b', monthlyFeePaise: 150000, fromYm: _ym - 3), FeePlan(id: '2', batchId: 'b', monthlyFeePaise: 1800000, fromYm: _ym + 2)],
      overrides: [
        FeeOverride(id: 'o1', studentId: _sid, discountType: DiscountType.percent, discountValue: 10, label: 'Sibling', reason: 'Brother also studies in the evening batch with a long reason text', fromYm: _ym - 1),
        FeeOverride(id: 'o2', studentId: 'x', customFeePaise: 0, fromYm: _ym + 1, toYm: _ym + 5),
      ],
      names: const {_sid: _long, 'x': 'Priya'},
      enrollments: const {
        _sid: [FeeEnrollment(batchId: 'b', startYm: 0)],
      },
      rules: const FeeRules(lateFeeType: LateFeeType.flat, lateFeeValue: 5000, lateFeeRecurring: true, lateFeeCapPaise: 20000),
    );

ReconcileData get _rec => ReconcileData(
      credits: [
        const BankCredit(id: 'c1', date: '2026-10-06', amountPaise: 9999900, narration: 'BY TRANSFER-UPI/CR/612345678901/$_long/SBIN/ravi@oksbi/SVR-ABCD-0926 Fee--', utr: '612345678901'),
        const BankCredit(id: 'c2', date: '2026-10-06', amountPaise: 140000, narration: 'UPI/612345678904/PRIYA', utr: '612345678904'),
        const BankCredit(id: 'c3', date: '2026-10-07', amountPaise: 12345678, allocatedPaise: 100, narration: 'NEFT CR-UNKNOWN SENDER WITH A VERY LONG NARRATION THAT GOES ON AND ON'),
      ],
      pending: const [
        PendingFee(id: 'p1', studentId: _sid, studentName: _long, month: 9, year: 2026, amountPaise: 9999900, utr: '612345678901', date: '2026-10-06'),
        PendingFee(id: 'p2', studentId: 'x', studentName: 'Priya', month: 9, year: 2026, amountPaise: 150000, utr: '612345678904', date: '2026-10-06'),
        PendingFee(id: 'p3', studentId: 'y', studentName: 'Waiting Student With Long Name', month: 8, year: 2026, amountPaise: 150000, utr: '612345678999', date: '2026-09-06'),
      ],
      students: const [ReconcileStudent(_sid, _long), ReconcileStudent('x', 'Priya'), ReconcileStudent('y', 'Waiting')],
      imports: const [StatementImport(fileName: 'statement_with_a_very_long_file_name_2026.csv', bank: 'HDFC Bank', credits: 42, fresh: 40, duplicates: 2, createdAt: '2026-10-06T10:00:00Z')],
      autoClosed: 2,
    );

Future<void> _loadRoboto() async {
  final dir = Directory('${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

void _forEachSize(String name, Widget Function() build, {void Function(WidgetTester)? check}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
          home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: build())),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final e = tester.takeException();
      final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
      expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
      check?.call(tester);
    });
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Storage.init();
    await _loadRoboto();
  });

  _forEachSize(
    'payment sheet (3 months, part payments on)',
    () => SizedBox(
      height: 900,
      child: PaymentConfirmationModal(
        paymentId: null,
        studentId: _sid,
        month: 7,
        year: 2026,
        monthsList: const [PendingUpiMonth(month: 7, year: 2026, amountPaise: 9999900), PendingUpiMonth(month: 8, year: 2026, amountPaise: 9999900), PendingUpiMonth(month: 9, year: 2026, amountPaise: 9999900)],
        paymentLabel: 'Total Outstanding (3 Months) for a student with a long name',
        dueAmountPaise: 29999700,
        studentLabel: _long,
        detail: 'Jul, Aug, Sep 2026 · incl. ₹150 late fee',
        allowPartial: true,
        onSaved: () {},
      ),
    ),
    check: (t) {
      expect(find.textContaining('Ref SVR-${studentFeeCode(_sid)}-0726M3'), findsOneWidget);
      expect(find.text('UPI Ref No. / UTR'), findsOneWidget);
    },
  );

  _forEachSize(
    'fee due cards',
    () => FeeDueCards(dues: _dues, onPayMonth: (_) {}, onPayAll: () {}, rulesText: _schedule.rules.describe()),
    check: (t) {
      expect(find.text('Pay all dues in one go'), findsOneWidget);
      expect(find.textContaining('via UPI'), findsWidgets);
    },
  );

  _forEachSize(
    'submissions card',
    () => FeeSubmissionsCard(submissions: recentSubmissions(_payments), onReceipt: (_) {}),
    check: (t) {
      expect(find.text('Download receipt'), findsOneWidget);
      expect(find.text('Verifying'), findsOneWidget);
    },
  );

  _forEachSize('fee plans: batches', () => FeePlansBody(data: _admin, onBatch: (_) {}, onOverride: ([_]) {}, onSaveRules: (_) async => true));

  for (final tab in ['Students', 'Rules']) {
    for (final (size, scale) in _sizes) {
      testWidgets('fee plans: $tab fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
            home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: FeePlansBody(data: _admin, onBatch: (_) {}, onOverride: ([_]) {}, onSaveRules: (_) async => true))),
          ),
        ));
        await tester.pump();
        await tester.tap(find.text(tab));
        await tester.pump(const Duration(milliseconds: 600));
        final e = tester.takeException();
        final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
        expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
        if (tab == 'Students') expect(find.textContaining('= ₹1,350/month'), findsOneWidget);
        if (tab == 'Rules') expect(find.text('Save rules'), findsOneWidget);
      });
    }
  }

  _forEachSize(
    'reconcile body',
    () {
      final d = _rec;
      return ReconcileBody(
        data: d,
        result: reconcile(d.credits, d.pending, studentsByCode: d.studentsByCode),
        onImport: () {},
        onVerifyAll: () {},
        onVerify: (_, {useBankAmount = false}) {},
        onCreateFromReference: (_) {},
        onNotMatch: (_) {},
        onAssign: (_) {},
        onIgnore: (_) {},
        onReject: (_) {},
      );
    },
    check: (t) => expect(find.textContaining('Verify all 1 exact match'), findsOneWidget),
  );

  test('month options are newest first and cover the current month', () {
    final opts = monthOptions(now: DateTime(2026, 10, 6));
    expect(opts.first.label, 'October 2027');
    expect(opts.any((o) => o.label == 'October 2026'), isTrue);
  });
}
