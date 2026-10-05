// Admin-control screens (payroll, timetable, growth, approvals, audit, security) at phone, phone+1.6x text,
// landscape and tablet sizes. Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Factor, FactorStatus, FactorType;
import 'package:svr_tuition/auth/auth_provider.dart' show userIdProvider;
import 'package:svr_tuition/lib/approvals.dart';
import 'package:svr_tuition/lib/holidays.dart';
import 'package:svr_tuition/screens/admin/control/approvals_screen.dart';
import 'package:svr_tuition/screens/admin/control/audit_screen.dart';
import 'package:svr_tuition/screens/admin/control/security_screen.dart';
import 'package:svr_tuition/screens/admin/growth/growth_math.dart';
import 'package:svr_tuition/screens/admin/growth/growth_screen.dart';
import 'package:svr_tuition/screens/admin/payroll/payroll_data.dart';
import 'package:svr_tuition/screens/admin/payroll/payroll_engine.dart';
import 'package:svr_tuition/screens/admin/payroll/payroll_screen.dart';
import 'package:svr_tuition/screens/admin/timetable/timetable_logic.dart';
import 'package:svr_tuition/screens/admin/timetable/timetable_screen.dart';
import 'package:svr_tuition/screens/admin/timetable/timetable_sheets.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(800, 1280), 1.0)];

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

const _long = 'Subramanian Venkatakrishnan Ramaswamy Iyer';

final _line = PayrollLineRow(
  id: 'l1',
  runId: 'r1',
  tutorId: 't1',
  tutorName: _long,
  classes: 22,
  minutes: 1980,
  students: 41,
  base: 3456700,
  adjustmentsTotal: -150000,
  net: 3306700,
  adjustments: const [PayAdjustment(AdjustmentKind.bonus, 50000, 'Diwali bonus for a great term'), PayAdjustment(AdjustmentKind.advance, 200000, 'Advance paid on the 5th')],
  items: const [
    PayItem(batchName: 'Monthly salary', type: PayRuleType.fixedMonthly, rate: 2000000, qty: 1, amount: 2000000),
    PayItem(batchId: 'b1', batchName: 'Class 10 CBSE Mathematics Evening Batch', type: PayRuleType.perHour, rate: 45000, qty: 32.5, amount: 1456700, estimated: true),
  ],
);

final _month = PayrollMonth(
  const PayrollRun(id: 'r1', month: 9, year: 2026, status: 'draft', notes: '$_long: No pay rule for Physics Crash Course (4 classes unpaid)\nSomeone: Batch has no class time set; counted 1 h per class'),
  [_line, PayrollLineRow(id: 'l2', runId: 'r1', tutorId: 't2', tutorName: 'Ravi', classes: 1, net: 0, status: 'paid')],
);

final _timetable = TimetableData(
  batches: [
    TtBatch(id: 'b1', name: 'Class 10 CBSE Mathematics Evening Batch', subject: 'Mathematics', days: const {'monday', 'wednesday', 'friday'}, start: '16:00', end: '17:30', tutorIds: const ['t1'], roomId: 'r1', students: 34),
    TtBatch(id: 'b2', name: 'Physics', days: const {'monday'}, start: '17:00', end: '18:00', tutorIds: const ['t1'], roomId: 'r1', students: 12),
    TtBatch(id: 'b3', name: 'Morning Chemistry', days: const {'tuesday', 'thursday', 'saturday'}, start: '06:30', end: '', students: 8),
    const TtBatch(id: 'b4', name: 'Unscheduled batch with a long name'),
  ],
  rooms: const [Room('r1', 'Hall A (ground floor)', 30)],
  tutorNames: const {'t1': _long},
  holidays: [Holiday(id: 'h', date: '2026-10-20', name: 'Diwali and the long weekend break', batchIds: const ['b1'])],
);

final _growth = GrowthData.fromJson({
  'period': {'from': '2026-10-01', 'to': '2026-10-06'},
  'series': [
    for (var m = 1; m <= 10; m++)
      {'month': '2026-${m.toString().padLeft(2, '0')}', 'active': 100 + m * 7, 'prev_active': 100 + (m - 1) * 7, 'churned': m, 'new_students': 5, 'revenue': 12345600 + m * 100000, 'payers': 90},
  ],
  'cohorts': [
    for (var m = 1; m <= 10; m++) {'cohort': '2026-${m.toString().padLeft(2, '0')}', 'size': 20, 'active': [for (var k = 0; k <= 10 - m; k++) 20 - k]},
  ],
  'ltv': {
    'paying_students': 120,
    'total': 98765400,
    'by_batch': [
      {'batch_id': 'b1', 'name': 'Class 10 CBSE Mathematics Evening Batch', 'is_active': true, 'students': 40, 'total': 9876500},
    ],
  },
  'profit': [
    {'batch_id': 'b1', 'name': 'Class 10 CBSE Mathematics Evening Batch', 'students': 34, 'fees': 12345600, 'payroll': 6543200, 'expenses': 1234500},
    {'batch_id': 'b2', 'name': 'Physics', 'students': 3, 'fees': 0, 'payroll': 500000, 'expenses': 10000},
  ],
  'seat_fill': [
    {'batch_id': 'b1', 'name': 'Class 10 CBSE Mathematics Evening Batch', 'capacity': 30, 'active': 34, 'trend': [10, 20, 25, 30, 33, 34]},
  ],
  'forecast_inputs': {'active_students': 140, 'expected_monthly': 15000000, 'students_with_fee': 120},
  'funnel': {'new': 40, 'demo_scheduled': 12, 'joined': 5},
  'plan_monthly': 15500000,
  'ltv_by_source': [
    {'source': 'Word of mouth from an existing parent', 'students': 30, 'total': 3000000},
  ],
});

final _approvals = [
  ApprovalRequest(
    id: 'a1',
    type: ApprovalType.feeWaiver,
    payload: const {'student_id': 's', 'student_name': _long, 'month': 9, 'year': 2026},
    amount: 150000,
    summary: 'Waive September 2026 for $_long because of a family emergency',
    reason: 'Father hospitalised for two weeks; family asked for one month off.',
    requestedBy: 'u1',
    status: 'pending',
    createdAt: '2026-10-05T10:00:00Z',
  ),
  ApprovalRequest(id: 'a2', type: ApprovalType.deleteStudent, payload: const {}, summary: 'Delete duplicate account', requestedBy: 'u1', status: 'failed', createdAt: '2026-10-01T10:00:00Z', result: const {'error': 'Only student accounts can be deleted'}),
];

final _audit = AuditEntry(
  id: 9,
  actor: 'u1',
  action: 'UPDATE',
  table: 'payments',
  createdAt: '2026-10-05T10:00:00Z',
  rowId: '11111111-2222-3333-4444-555555555555',
  diff: const {
    'status': {'old': 'pending', 'new': 'paid'},
    'notes': {'old': 'A very long note that was written by the admin while recording the payment at the desk', 'new': 'Short'},
    'amount': {'old': 150000, 'new': 120000},
  },
);

Widget _app(Size size, double scale, Widget child) => ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: child),
      ),
    );

Future<void> _pump(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(size, scale, child));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  void check(String where) {
    final e = tester.takeException();
    final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
    expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x $where\n$detail');
  }

  check('top');
  // Lazy lists only lay out what is on screen: scroll to the end so every section is built and measured.
  final scrollables = find.byType(Scrollable);
  if (scrollables.evaluate().isEmpty) return;
  for (var i = 0; i < 40; i++) {
    final pos = tester.state<ScrollableState>(scrollables.first).position;
    if (pos.pixels >= pos.maxScrollExtent) break;
    pos.jumpTo((pos.pixels + 400).clamp(0, pos.maxScrollExtent));
    await tester.pump();
    check('after scrolling to ${pos.pixels.round()}px');
  }
}

void main() {
  setUpAll(_loadRoboto);
  Future<void> noop() async {}

  final cases = <String, Widget Function()>{
    'payroll': () => PayrollView(
          label: 'September 2026',
          month: _month,
          busy: null,
          canGoForward: true,
          onPrev: () {},
          onNext: () {},
          onCalculate: () {},
          onApprove: () {},
          onReopen: () {},
          onDelete: () {},
          onNotify: () {},
          onOpen: (_) {},
          onRefresh: noop,
        ),
    'payroll line (draft)': () => SingleChildScrollView(padding: const EdgeInsets.all(16), child: PayrollLineSheet(run: _month.run!, line: _line, onChanged: noop)),
    'payroll line (approved)': () => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: PayrollLineSheet(run: const PayrollRun(id: 'r1', month: 9, year: 2026, status: 'approved'), line: _line, onChanged: noop),
        ),
    'timetable': () => TimetableView(data: _timetable, onEdit: (_) {}, onReschedule: ([_]) {}, onRefresh: noop, onOpenHolidays: () {}, onRetrySetup: () {}),
    'batch schedule sheet': () => SingleChildScrollView(padding: const EdgeInsets.all(16), child: BatchScheduleSheet(batch: _timetable.batches[1], data: _timetable)),
    'rooms sheet': () => SingleChildScrollView(padding: const EdgeInsets.all(16), child: RoomsSheet(rooms: _timetable.rooms, batches: _timetable.batches)),
    'reschedule sheet': () => ProviderScope(
          overrides: [userIdProvider.overrideWithValue('u1')],
          child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: RescheduleSheet(batches: _timetable.batches, initial: _timetable.batches.first)),
        ),
    'growth': () => GrowthView(data: _growth, period: GrowthPeriod.thisMonth, onPeriod: (_) {}, onList: (t, k, key, {format, period = false}) {}, onRefresh: noop, onOpenRisk: () {}, onOpenAdmissions: () {}),
    'approvals': () => ApprovalsList(
          tab: 'pending',
          rows: _approvals,
          names: const {'u1': '$_long (admin)'},
          canLoadMore: true,
          loadingMore: false,
          onTab: (_) {},
          onOpen: (_) {},
          onLoadMore: () {},
          onRefresh: noop,
        ),
    'approval detail': () => SingleChildScrollView(padding: const EdgeInsets.all(16), child: ApprovalDetail(request: _approvals.first, names: const {'u1': '$_long (admin)'})),
    'audit': () => ListView(padding: const EdgeInsets.all(16), children: [AuditRow(entry: _audit, actor: _long, onTap: () {}), AuditDetail(entry: _audit, actor: _long)]),
    'security': () => SecurityView(
          data: (
            factors: [Factor(id: 'f', friendlyName: 'Authenticator 1790000000 on a long phone name', factorType: FactorType.totp, status: FactorStatus.verified, createdAt: DateTime(2026, 9), updatedAt: DateTime(2026, 9))],
            aal: null,
            requireMfa: false,
            backups: [
              const BackupRun(id: 'b', trigger: 'cron', status: 'failed', startedAt: '2026-10-05T21:30:00Z', error: 'Google Drive is not configured on the server; set the OAuth refresh token'),
              const BackupRun(id: 'c', trigger: 'manual', status: 'success', startedAt: '2026-10-04T10:00:00Z', sizeBytes: 3456789, counts: {'profiles': 400, 'payments': 3000}),
            ],
          ),
          busy: null,
          onRefresh: noop,
          onRetry: () {},
          onEnroll: () {},
          onRemove: (_) {},
          onPolicy: (_) {},
          onBackup: () {},
          onDownload: () {},
        ),
  };

  for (final entry in cases.entries) {
    for (final (size, scale) in _sizes) {
      testWidgets('${entry.key} fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
        await _pump(tester, size, scale, entry.value());
      });
    }
  }

  testWidgets('growth renders every section down to the funnel on a phone', (tester) async {
    await _pump(tester, const Size(360, 780), 1.0, cases['growth']!());
    expect(find.text('Admissions funnel'), findsOneWidget);
    expect(find.text('Demo scheduled'), findsOneWidget);
  });

  testWidgets('timetable shows the grid on tablets and the clash panel', (tester) async {
    await _pump(tester, const Size(800, 1280), 1.0, cases['timetable']!());
    expect(find.byType(WeekGrid), findsOneWidget);
    expect(find.textContaining('Clashes'), findsOneWidget);
  });
}
