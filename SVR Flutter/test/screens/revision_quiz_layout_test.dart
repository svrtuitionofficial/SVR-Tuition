// Layout robustness for the tutor's weekly revision quiz card at the sizes that break real phones
// (same harness as student_layout_test.dart). Pure form only, no network.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/tutor/components/revision_quiz_schedule_card.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _longBatch = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';
const _batches = [(id: 'b1', name: _longBatch), (id: 'b2', name: 'Class 10 Maths')];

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
  await tester.pump(const Duration(seconds: 1));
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
  final dir = Directory('${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

Widget _form({bool enabled = true, bool unavailable = false, String preview = 'Next: Sun, 4 Oct · 10:00 AM', int weekday = 3}) => RevisionScheduleForm(
      batches: _batches,
      batchId: 'b1',
      onBatch: (_) {},
      weekday: weekday,
      onWeekday: (_) {},
      time: '18:30',
      onTime: (_) {},
      duration: '180',
      onDuration: (_) {},
      count: '50',
      onCount: (_) {},
      enabled: enabled,
      onEnabled: (_) {},
      preview: preview,
      unavailable: unavailable,
      canSave: true,
      onSave: () {},
    );

void main() {
  setUpAll(_loadRoboto);

  _forEachSize('revision schedule (on)', _form);
  _forEachSize('revision schedule (off)', () => _form(enabled: false, preview: 'Off · turn on to auto-create a revision quiz every week'));
  _forEachSize(
    'revision schedule (migration missing)',
    () => _form(unavailable: true, preview: 'Needs the database update 20260929_revision_quizzes.sql. Ask the admin to apply it.'),
  );
}
