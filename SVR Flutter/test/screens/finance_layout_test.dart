// Admin Finance widgets at 320×568 @1.6×, 360×780, 800×1280 and 1280×800. Same harness as
// student_layout_test.dart: any RenderFlex overflow fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/finance.dart';
import 'package:svr_tuition/screens/admin/finance/entries_screen.dart';
import 'package:svr_tuition/screens/admin/finance/finance_data.dart';
import 'package:svr_tuition/screens/admin/finance/finance_overview_screen.dart';
import 'package:svr_tuition/screens/admin/finance/finance_widgets.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _today = '2026-09-27';
const _sep = DateRange('2026-09-01', '2026-09-30');
const _longTitle = 'Quarterly electricity bill for the Anna Nagar branch including arrears and late fee';
const _longName = 'Venkata Subramanian Lakshmi Narayanan Iyer';

FinanceEntry _exp(String date, int amount, {String category = 'rent', String title = 'Rent', bool recurring = false, String? receipt, String? tutorId, String? paidTo}) => FinanceEntry(
      kind: EntryKind.expense,
      id: '$category-$date-$amount',
      category: category,
      title: title,
      amount: amount,
      date: date,
      method: 'upi',
      isRecurring: recurring,
      receiptUrl: receipt,
      tutorId: tutorId,
      paidTo: paidTo,
    );

final _entries = [
  _exp('2026-09-03', 2500000, recurring: true, title: 'Rent – September'),
  _exp('2026-09-05', 1234550, category: 'electricity', title: _longTitle, receipt: '/api/files/payment-proof/x'),
  _exp('2026-09-10', 1800000, category: 'salary', title: 'Salary – $_longName', tutorId: 't1', recurring: true),
  _exp('2026-09-12', 99900, category: 'refreshments', title: 'Tea & snacks', paidTo: 'Murugan Tea Stall'),
  _exp('2026-08-03', 2500000, recurring: true),
  _exp('2026-03-15', 700000, category: 'marketing', title: 'Pamphlets'),
  const FinanceEntry(kind: EntryKind.income, id: 'i1', category: 'material_sale', title: 'Physics study material sets for Class 12', amount: 450000, date: '2026-09-08', method: 'cash'),
];

final _fees = [
  for (var i = 0; i < 40; i++) FeeIncome(id: 'f$i', studentId: 's${i % 3}', amount: 150000, method: i.isEven ? 'cash' : 'gpay', date: '2026-0${9 - i % 6}-0${1 + i % 9}', at: '2026-09-01T10:00:00Z'),
];

FinanceData _data({bool setupNeeded = false}) => FinanceData(
      fees: _fees,
      entries: setupNeeded ? const [] : _entries,
      budgets: setupNeeded ? const {} : const {'rent': 2000000, 'electricity': 1500000, 'software': 300000},
      names: const {'s0': _longName, 's1': 'Priya', 's2': 'Mohammed Abdul Rahman Siddiqui'},
      pendingAmount: 12345600,
      pendingCount: 17,
      setupNeeded: setupNeeded,
    );

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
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
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build());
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

Widget _overview({bool setupNeeded = false}) {
  final d = _data(setupNeeded: setupNeeded);
  return SingleChildScrollView(child: FinanceOverviewBody(data: d, view: FinanceView.of(d, _sep, _today), range: _sep, onBudgets: () {}, onOpen: (_) {}));
}

// In the app the header and rows are ListView items; scroll here too so only width overflows fail.
Widget _header({bool setupNeeded = false}) => SingleChildScrollView(child: FinanceEntriesHeader(
      kind: EntryKind.expense,
      period: (kind: PeriodKind.thisMonth, custom: null),
      today: _today,
      onPeriod: (_) {},
      category: 'electricity',
      onCategory: (_) {},
      method: null,
      onMethod: (_) {},
      searchController: TextEditingController(),
      setupNeeded: setupNeeded,
      count: 128,
      total: 123456789,
      onAdd: () {},
      onRepeat: () {},
    ));

const _tutors = [(id: 't1', name: _longName), (id: 't2', name: 'Anita')];

void main() {
  setUpAll(_loadRoboto);

  _forEachSize('finance overview', _overview);
  _forEachSize('finance overview before the migration', () => _overview(setupNeeded: true));
  _forEachSize('expenses header', _header);
  _forEachSize('expenses header before the migration', () => _header(setupNeeded: true));
  _forEachSize('expense rows', () => SingleChildScrollView(child: Column(children: [for (final e in _entries) FinanceTxnRow(txn: FinanceTxn.of(e), framed: true, tutorNames: const {'t1': _longName}, onTap: () {})])));
  _forEachSize('edit salary expense sheet', () => FinanceEntrySheet(kind: EntryKind.expense, entry: _entries[2], today: _today, tutors: _tutors, onSave: (_, _) async => true, onDelete: () async => true));
  _forEachSize('edit expense with receipt sheet', () => FinanceEntrySheet(kind: EntryKind.expense, entry: _entries[1], today: _today, onSave: (_, _) async => true, onDelete: () async => true));
  _forEachSize('add income sheet', () => FinanceEntrySheet(kind: EntryKind.income, today: _today, onSave: (_, _) async => true));
  _forEachSize('budgets sheet', () => BudgetsSheet(limits: const {'rent': 2000000, 'salary': 12345600}, spent: const {'rent': 2500000, 'salary': 1800000}, periodLabel: 'September 2026', onSave: (_) async => true));

  testWidgets('entry sheet validates before saving', (tester) async {
    FinanceEntry? saved;
    await _pumpAt(tester, const Size(360, 780), 1, FinanceEntrySheet(kind: EntryKind.income, today: _today, onSave: (e, _) async {
      saved = e;
      return true;
    }));
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(saved, isNull);
    expect(find.text('Pick a category'), findsOneWidget);
    expect(find.text('Enter a title'), findsOneWidget);
    expect(find.text('Enter a valid amount'), findsOneWidget);
  });

  testWidgets('overview shows profit, margin and the setup notice', (tester) async {
    await _pumpAt(tester, const Size(360, 780), 1, _overview(setupNeeded: true));
    expect(find.text(setupNeededNotice), findsOneWidget);
    expect(find.text('Net profit'), findsOneWidget);
    expect(find.text('Margin 100%'), findsOneWidget, reason: 'no expenses before the migration: all income is profit');
  });
}
