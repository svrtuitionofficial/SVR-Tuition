// Bank statement match sheet at 320×568 @1.6×, 360×780, 800×1280 and 1280×800. Same harness as
// student_layout_test.dart: any RenderFlex overflow fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/payments/statement_reconcile_sheet.dart';
import 'package:svr_tuition/lib/statement_match.dart';
import 'package:svr_tuition/models/payment.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _longName = 'Venkata Subramanian Lakshmi Narayanan Iyer';
const _names = {
  's1': [_longName, 'Subramanian Iyer'],
  's2': ['Priya'],
  's3': ['Mohammed Abdul Rahman Siddiqui'],
};

Payment _pay(String id, String student, int paise, String? utr) =>
    Payment.fromJson({'id': id, 'student_id': student, 'amount': paise, 'status': 'pending', 'transaction_id': utr, 'month': 9, 'year': 2026, 'paid_at': '2026-09-02T05:00:00+00:00'});

final _credit = StatementCredit(
  date: DateTime.utc(2026, 9, 2),
  narration: 'BY TRANSFER-UPI/CR/624512345678/VENKATA SUBRAMANIAN LAKSH/SBIN/venkatasubramanian.lakshminarayanan@oksbi/Fee SVR 3F2A9C Sep 26',
  amountPaise: 15000000,
  refs: const {'624512345678'},
);

ReconcileResult get _result => ReconcileResult(
      strong: [
        StatementMatch(payment: _pay('p1', 's1', 15000000, '624512345678 (Backup UPI)'), credit: _credit, strength: MatchStrength.strong, reasons: const ['UTR 624512345678', 'Amount ₹150000']),
      ],
      possible: [
        StatementMatch(payment: _pay('p2', 's2', 15000000, 'UPI-PRIMARY'), credit: _credit, strength: MatchStrength.possible, reasons: const ['Note has SVR 3F2A9C', 'Name in narration', '3 days apart']),
      ],
      unmatched: [_pay('p3', 's3', 250000, 'T2409271234567890123456'), _pay('p4', 'gone', 99900, null)],
      creditCount: 42,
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

void main() {
  setUpAll(_loadRoboto);

  _forEachSize('statement sheet (before a file is chosen)', () => StatementReconcileSheet(pending: [_pay('p1', 's1', 150000, '624512345678')], names: _names, onApproved: () async {}));
  _forEachSize('statement match list (strong, possible, not found)', () => StatementMatchList(result: _result, names: _names, selected: const {'p1'}, fileName: 'OpTransactionHistory_27-09-2026_SVR_TUITION_CENTRE_account_statement.csv', onToggle: (_) {}));
  _forEachSize('statement match list (excel file error)', () => StatementMatchList(result: const ReconcileResult(error: excelNotSupported), names: _names, selected: const {}, fileName: 'statement.xlsx', onToggle: (_) {}));

  testWidgets('tapping a row toggles it', (tester) async {
    String? toggled;
    await _pumpAt(tester, const Size(360, 780), 1, StatementMatchList(result: _result, names: _names, selected: const {'p1'}, fileName: 'a.csv', onToggle: (id) => toggled = id));
    expect(find.text('Matched by UTR (1)'), findsOneWidget);
    expect(find.text('Not found in this statement (2)'), findsOneWidget);
    await tester.tap(find.text('Priya'));
    expect(toggled, 'p2');
  });
}
