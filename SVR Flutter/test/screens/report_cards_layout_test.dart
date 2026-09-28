// Report cards screen parts at the phone / tablet sizes that break real layouts (same harness as
// student_layout_test.dart). Pure widgets only: no network.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/report_cards_api.dart';
import 'package:svr_tuition/screens/shared/report_cards_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _longName = 'Venkatasubramanian Raghunathan Krishnamoorthy';
const _longMonth = 'September 2026';

const _run = EmailRun(
  total: 1240,
  sent: 1180,
  skipped: 38,
  failed: 12,
  remaining: 10,
  stoppedForLimit: true,
  failures: [(name: _longName, reason: 'No valid email for the student or linked parents'), (name: 'Asha', reason: '421 4.7.0 Temporary System Problem. Try again later.')],
);

const _parent = WhatsAppTarget(studentId: 's1', studentName: _longName, phone: '+91 98765 43210', contactName: 'Srinivasaraghavan Krishnamoorthy', relation: 'Father');

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))),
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

/// The test font renders every glyph 1 em wide; load the SDK's Roboto so widths match the device.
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

  _forEachSize('email panel before sending', () => ReportEmailPanel(monthLabel: _longMonth, students: 1240, emailed: 0, onSend: () {}));
  _forEachSize('email panel mid-run', () => const ReportEmailPanel(monthLabel: _longMonth, students: 1240, emailed: 600, run: EmailRun(total: 1240, sent: 20, remaining: 620), running: true));
  _forEachSize('email panel with results, failures and the Gmail limit', () => ReportEmailPanel(monthLabel: _longMonth, students: 1240, emailed: 1180, run: _run, onSend: () {}));
  _forEachSize('email panel before the migration', () => ReportEmailPanel(monthLabel: _longMonth, students: 3, emailed: 0, tracking: false, onSend: () {}));

  _forEachSize('WhatsApp header', () => ReportWhatsAppHeader(sent: 118, total: 360, next: _parent, tracking: false, onSendNext: () {}));
  _forEachSize('WhatsApp header, empty and done', () => const Column(children: [ReportWhatsAppHeader(sent: 0, total: 0), ReportWhatsAppHeader(sent: 4, total: 4)]));
  _forEachSize(
    'WhatsApp rows',
    () => Column(
      spacing: 8,
      children: [
        ReportWhatsAppRow(target: _parent, onSend: () {}, onPreview: () {}),
        ReportWhatsAppRow(target: _parent.markSent(), onSend: () {}),
        const ReportWhatsAppRow(target: WhatsAppTarget(studentId: 's2', studentName: _longName, phone: '9876543210', contactName: _longName, relation: 'Student'), busy: true),
      ],
    ),
  );

  testWidgets('email panel shows the run summary and failures', (tester) async {
    await _pumpAt(tester, const Size(360, 780), 1, ReportEmailPanel(monthLabel: _longMonth, students: 1240, emailed: 1180, run: _run, onSend: () {}));
    expect(find.text('Email the remaining 60'), findsOneWidget);
    expect(find.text('Processed 1230 of 1240'), findsOneWidget);
    expect(find.textContaining('daily sending limit'), findsOneWidget);
    expect(find.textContaining('No valid email'), findsOneWidget);
  });
}
