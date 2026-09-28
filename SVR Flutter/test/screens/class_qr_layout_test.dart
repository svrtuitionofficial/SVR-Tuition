// Layout robustness for the class QR attendance subtrees — the scan card / result banner, the scanner hint, the
// marking-mode switch over roster rows, and the admin code + check-in rows — at the sizes that break real phones.
// Any RenderFlex overflow fails the test. Harness as in student_layout_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/attendance/quick_attendance.dart';
import 'package:svr_tuition/lib/class_qr.dart';
import 'package:svr_tuition/models/enums.dart';
import 'package:svr_tuition/screens/admin/class_qr_screen.dart';
import 'package:svr_tuition/screens/tutor/attendance_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _long = 'Venkatasubramaniam Krishnamoorthy Iyengar';
const _email = 'venkatasubramaniam.krishnamoorthy@example.com';
const _longBatch = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';
const _qrId = '3f2b8c1e-0d4a-4b6f-9a1e-7c5d2e8f9a10';

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child, {Color? background}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(backgroundColor: background, body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))),
      ),
    ),
  );
  await tester.pump();
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build, {Color? background}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build(), background: background);
    });
  }
}

/// The test font renders every glyph 1 em wide (about twice Roboto); load the SDK's Roboto so widths match a device.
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

ScannedClassQr _scan({required bool verified}) => ScannedClassQr(
      qr: const ClassQr(id: _qrId, batchId: null, secret: '0123456789abcdef0123456789abcdef'),
      batchId: null,
      date: '2026-09-28',
      label: '$_longBatch · Room 2 door',
      verified: verified,
    );

AttendanceRosterRow _row(String id, AttendanceStatus status, {bool onLeave = false, VoidCallback? onTapBody}) => AttendanceRosterRow(
      student: AttendanceStudent(id: id, fullName: _long, email: _email, status: status),
      isSelected: false,
      isUnsaved: true,
      isDark: false,
      c: lightColors,
      onToggleSelect: () {},
      onStatus: (_) {},
      onLeave: onLeave,
      onTapBody: onTapBody,
    );

Widget _modeAndRoster(MarkMode? mode) => Column(
      spacing: 8,
      children: [
        AttendanceModeSwitch(mode: mode, onLeaveCount: 3, onChanged: (_) {}),
        _row('s1', mode == MarkMode.selectPresent ? AttendanceStatus.absent : AttendanceStatus.present, onTapBody: mode == null ? null : () {}),
        _row('s2', AttendanceStatus.absent, onLeave: true, onTapBody: mode == null ? null : () {}),
        _row('s3', AttendanceStatus.late, onTapBody: mode == null ? null : () {}),
      ],
    );

ClassQrCode _code({String? batchId = 'b1', bool active = true, String label = _longBatch, String? rotatedAt = '2026-09-28T05:30:00Z'}) => ClassQrCode({
      'id': _qrId,
      'batch_id': batchId,
      'label': label,
      'is_active': active,
      'created_at': '2026-09-20T04:00:00Z',
      'rotated_at': rotatedAt,
      'batch': batchId == null ? null : {'name': _longBatch},
    });

Widget _codeRow(ClassQrCode code, {bool busy = false}) => ClassQrCodeRow(code: code, busy: busy, onPrint: () {}, onShare: () {}, onAction: (_) {});

ClassQrCheckin _checkin(String source, {bool batch = true}) => ClassQrCheckin({
      'id': 'c-$source-$batch',
      'batch_id': batch ? 'b1' : null,
      'checkin_date': '2026-09-28',
      'source': source,
      'created_at': '2026-09-28T03:35:00Z',
      'tutor': {'full_name': _long, 'email': _email},
      'batch': batch ? {'name': _longBatch} : null,
    });

void main() {
  setUpAll(_loadRoboto);

  // Tutor: scan action + result banner.
  _forEachSize('class QR card (scan action)', () => ClassQrCard(onScan: () {}));
  _forEachSize('class QR card (checking)', () => ClassQrCard(busy: true, onScan: () {}));
  _forEachSize('class QR banner (verified)', () => ClassQrCard(scan: _scan(verified: true), onScan: () {}));
  _forEachSize('class QR banner (scanned offline, re-checking)', () => ClassQrCard(scan: _scan(verified: false), busy: true, onScan: () {}));
  _forEachSize('scanner hint (waiting)', () => const ClassQrScanHint(rejected: false), background: Palette.black);
  _forEachSize('scanner hint (not a class QR)', () => const ClassQrScanHint(rejected: true), background: Palette.black);

  // Tutor: marking-mode switch over the roster.
  _forEachSize('mode switch + roster (no mode yet)', () => _modeAndRoster(null));
  _forEachSize('mode switch + roster (all present except)', () => _modeAndRoster(MarkMode.allPresent));
  _forEachSize('mode switch + roster (select present)', () => _modeAndRoster(MarkMode.selectPresent));

  // Admin.
  _forEachSize('admin QR row (batch code, renewed)', () => _codeRow(_code()));
  _forEachSize('admin QR row (inactive whole-centre code)', () => _codeRow(_code(batchId: null, active: false, label: 'Whole centre', rotatedAt: null)));
  _forEachSize('admin QR row (printing)', () => _codeRow(_code(label: ''), busy: true));
  _forEachSize('admin check-in rows', () => Column(children: [ClassQrCheckinRow(checkin: _checkin('scan', batch: false)), ClassQrCheckinRow(checkin: _checkin('save'))]));

  testWidgets('scan card calls back; banner says verified or offline', (tester) async {
    var scans = 0;
    await _pumpAt(tester, const Size(360, 780), 1, ClassQrCard(onScan: () => scans++));
    await tester.tap(find.text('Scan class QR'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(scans, 1);

    await _pumpAt(tester, const Size(360, 780), 1, ClassQrCard(scan: _scan(verified: true), onScan: () => scans++));
    expect(find.text('QR verified'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Scan again'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(scans, 2);

    await _pumpAt(tester, const Size(360, 780), 1, ClassQrCard(scan: _scan(verified: false), onScan: () {}));
    expect(find.text('QR scanned offline'), findsOneWidget);
  });

  testWidgets('mode switch reports the picked mode; a row tap toggles in either mode', (tester) async {
    final picked = <MarkMode>[];
    var taps = 0;
    await _pumpAt(
      tester,
      const Size(360, 780),
      1,
      Column(children: [AttendanceModeSwitch(mode: MarkMode.allPresent, onLeaveCount: 0, onChanged: picked.add), _row('s1', AttendanceStatus.present, onTapBody: () => taps++)]),
    );
    await tester.tap(find.text('Select present'));
    await tester.tap(find.text('All present except…'));
    expect(picked, [MarkMode.selectPresent, MarkMode.allPresent]);
    await tester.tap(find.text(_long));
    expect(taps, 1);
  });

  testWidgets('admin row shows scope, status and the printout reference', (tester) async {
    var prints = 0;
    await _pumpAt(tester, const Size(360, 780), 1, ClassQrCodeRow(code: _code(batchId: null, label: 'Main hall', rotatedAt: null), busy: false, onPrint: () => prints++, onShare: () {}, onAction: (_) {}));
    expect(find.text('Main hall'), findsOneWidget);
    expect(find.text('Whole centre'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.textContaining('Ref 3F2B8C1E'), findsOneWidget);
    await tester.tap(find.text('Print'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(prints, 1);
  });
}
