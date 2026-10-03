// Finance cockpit / dunning / proof-queue widgets at the sizes that break real phones (incl. phone landscape).
// Harness copied from admin_parent_layout_test.dart: any RenderFlex overflow fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:svr_tuition/hooks/use_async_data.dart';
import 'package:svr_tuition/screens/admin/payments/dunning_card.dart';
import 'package:svr_tuition/screens/admin/payments/finance_math.dart';
import 'package:svr_tuition/screens/admin/payments/finance_widgets.dart';
import 'package:svr_tuition/screens/admin/payments_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(780, 360), 1.0), (Size(640, 360), 1.0), (Size(1280, 800), 1.0)];

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(child: child)),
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

List<AgeBucket> _ageing() => ageOverdue([
  {'student_id': 's1', 'amount': 15000000, 'status': 'pending', 'due_date': '2026-09-20'},
  {'student_id': 's2', 'amount': 250000, 'status': 'pending', 'due_date': '2026-08-20'},
  {'student_id': 's3', 'amount': 99999900, 'status': 'pending', 'due_date': '2026-01-20'},
], '2026-10-03');

void main() {
  setUpAll(_loadRoboto);

  _forEachSize('finance txn row', () => const FinanceTxnRow(txn: FinanceTxn(id: 't', type: 'expense', category: 'maintenance', title: 'Air-conditioner annual maintenance contract renewal', amount: 12345650, date: '2026-09-28', method: 'bank')));

  _forEachSize('ageing buckets', () => AgeingBuckets(buckets: _ageing(), onTap: (_) {}, selected: 1));

  _forEachSize('collection chart', () => CollectionChart(months: feeMonths(lastSixMonths('2026-10-03'), [{'id': 's1', 'created_at': '2026-01-01'}], [{'student_id': 's1', 'amount': 150000, 'month': 9, 'year': 2026, 'created_at': '2026-09-01'}])));

  _forEachSize('finance period bar (custom)', () => FinancePeriodBar(kind: PeriodKind.custom, range: const DateRange('2026-09-03', '2026-09-18'), today: '2026-10-03', onChange: (_, _) {}));

  _forEachSize('new proof banner', () => NewProofBanner(count: 12, onReview: () {}, onDismiss: () {}));

  _forEachSize('dunning card with overdue preview', () {
    final dun = AsyncData<Dunning>(
      data: const Dunning(lastRunDate: '2026-10-03'),
      loading: false,
      refreshing: false,
      error: null,
      fromCache: false,
      refetch: () async {},
      refresh: () async {},
      setData: (_) {},
    );
    return DunningCard(dun: dun, ageing: _ageing(), nameOf: (id) => 'Priya Raghunathan Venkatasubramanian $id', onOpenBucket: (_) {});
  });
}
