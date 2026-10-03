// Layout robustness for the CSV import rows/bars and the Admin Access rows/sheet at the sizes that break real
// phones (same harness as admin_parent_layout_test.dart). Any RenderFlex overflow fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/auth/admin_scope.dart';
import 'package:svr_tuition/screens/admin/access_screen.dart';
import 'package:svr_tuition/screens/admin/import_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(640, 360), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

final _rows = validateImport(
  parseStudentCsv(
    'Full Name,Email,Phone,Batch\n'
    'Priya Raghunathan Venkatasubramanian,priya.raghunathan.longname@example.com,+919876543210,Class 8 Maths Evening Weekend Batch\n'
    ',not-an-email,123,Unknown Batch With A Very Long Name Indeed\n',
  ).records,
  batchesByName: const {'class 8 maths evening weekend batch': ImportBatch(id: 'b1', name: 'Class 8 Maths Evening Weekend Batch')},
  existingEmails: const {},
  defaultPassword: 'secret1',
  today: '2026-10-03',
);

const _admin = AccessAdmin(id: 'a1', name: 'Lakshmi Narayanan Subramaniam Iyer', email: 'lakshmi.narayanan.frontdesk@example.com', sections: {AdminSection.people, AdminSection.batches, AdminSection.finance, AdminSection.insights});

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
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build, {bool scroll = true}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) => _pumpAt(tester, size, scale, build(), scroll: scroll));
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

void main() {
  setUpAll(_loadRoboto);

  _forEachSize('import row (ready, batch)', () => ImportRowTile(row: _rows[0]));
  _forEachSize('import row (errors)', () => ImportRowTile(row: _rows[1]));
  _forEachSize('import row (enrol failed)', () => ImportRowTile(row: _rows[0], result: const ImportResult(ImportOutcome.enrolFailed, 'Account created, but enrolling in Class 8 Maths Evening Weekend Batch failed: seats')));
  _forEachSize('import counts', () => const ImportCounts(total: 1234, ready: 1200, results: {2: ImportResult(ImportOutcome.created), 3: ImportResult(ImportOutcome.failed, 'x')}));
  _forEachSize('import problems card', () => const ImportProblemsCard(problems: ['Column "Roll Number (internal)" is not recognised and will be ignored', 'Line 12 has 9 cells but the header has 7; the extra cells are ignored']));
  _forEachSize('import commit bar (idle)', () => ImportCommitBar(ready: 1200, done: 0, running: false, finished: false, cancelling: false, onImport: () {}, onCancel: () {}, onStartOver: () {}));
  _forEachSize('import commit bar (running)', () => ImportCommitBar(ready: 1200, done: 345, running: true, finished: false, cancelling: true, onImport: () {}, onCancel: () {}, onStartOver: () {}));

  _forEachSize('admin access row (limited)', () => AdminAccessRow(admin: _admin, onTap: () {}));
  _forEachSize('admin access row (you, full)', () => const AdminAccessRow(admin: AccessAdmin(id: 'me', name: '', email: 'owner.with.a.long.address@example.com'), isYou: true));
  _forEachSize('admin access notice', () => const AccessNotice(icon: Icons.shield, text: 'Workspaces limit what this admin sees in the app. Database permissions still treat them as an admin — give access only to trusted staff.'));
  _forEachSize('admin scope sheet', () => AdminScopeSheet(initial: const {AdminSection.finance}, onSave: (_) async => true));
}
