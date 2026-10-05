// Admin search result cards at the sizes that break real phones (harness from admin_parent_layout_test.dart):
// any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/admin/search_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(640, 360), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

final _students = SearchGroup(
  kind: SearchKind.students,
  hasMore: true,
  hits: [
    for (var i = 0; i < searchGroupLimit; i++)
      SearchHit(
        id: 's$i',
        title: 'Priya Raghunathan Venkatasubramanian $i',
        subtitle: 'priya.raghunathan.longname$i@example.com · +919876543210',
        href: '/admin/students?q=s$i',
        active: i.isEven,
      ),
  ],
);

final _payments = SearchGroup(
  kind: SearchKind.payments,
  hasMore: false,
  hits: [
    for (final r in [
      {'id': 'p1', 'amount': 1234567800, 'status': 'pending_verification', 'month': 12, 'year': 2025, 'transaction_id': '412345678901234567890', 'student': {'full_name': 'A very long student name that keeps going', 'email': 'x@y.z'}},
    ])
      searchHitFor(SearchKind.payments, r, '4123'),
  ],
);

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

void _forEachSize(String name, Widget Function() build, {double minWidth = 0}) {
  for (final (size, scale) in _sizes.where((s) => s.$1.width >= minWidth)) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) => _pumpAt(tester, size, scale, build()));
  }
}

/// The test font renders every glyph 1 em wide; load the SDK's Roboto so widths match the device.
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

void main() {
  setUpAll(_loadRoboto);

  _forEachSize('search students group', () => SearchGroupCard(group: _students, onHit: (_) {}, onSeeAll: () {}));
  _forEachSize('search payments group', () => SearchGroupCard(group: _payments, onHit: (_) {}, onSeeAll: () {}));
  // Two-column results: the screen only lays groups side by side at width >= 900.
  _forEachSize(
    'search groups side by side',
    () => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        Expanded(child: SearchGroupCard(group: _students, onHit: (_) {}, onSeeAll: () {})),
        Expanded(child: SearchGroupCard(group: _payments, onHit: (_) {}, onSeeAll: () {})),
      ],
    ),
    minWidth: 900,
  );
  _forEachSize(
    'search recents',
    () => RecentSearchesCard(recents: ['priya.raghunathan.longname@example.com', 'Maths', 'x' * 40], onPick: (_) {}, onClear: () {}),
  );

  testWidgets('hit row exposes an Open label and reports taps', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: Scaffold(body: SearchHitRow(hit: _students.hits.first, icon: Icons.person, onTap: () => tapped++))),
    ));
    await tester.tap(find.bySemanticsLabel('Open ${_students.hits.first.title}'));
    expect(tapped, 1);
  });
}
