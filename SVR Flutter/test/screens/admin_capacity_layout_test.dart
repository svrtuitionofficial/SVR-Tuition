// Layout robustness for the capacity heatmap pieces at the sizes that break real phones, phone/tablet
// landscape included. Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/admin/capacity_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(640, 360), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

final _batches = [
  CapacityBatch.fromRow({'id': 'a', 'name': 'Class 10 - Morning Mathematics Intensive Batch', 'subject': '10th Standard CBSE', 'capacity': 150, 'schedule': {'days': ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'], 'time': '16:00-17:30'}}, 148),
  CapacityBatch.fromRow({'id': 'b', 'name': 'Physics', 'subject': '', 'capacity': 30, 'schedule': {'days': ['monday'], 'time': '7:00'}}, 4),
  CapacityBatch.fromRow({'id': 'c', 'name': 'Chemistry', 'subject': '12th', 'capacity': 30, 'schedule': {'days': ['saturday'], 'time': 'after school'}}, 20),
];

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(Spacing.lg), child: child)),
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

  _forEachSize('capacity heatmap', () => CapacityHeatmap(grid: buildCapacityGrid(_batches), onCell: (_, _, _) {}));
  _forEachSize('capacity batch row', () => Column(children: [for (final b in _batches) CapacityBatchRow(batch: b, suggestion: 'Consider opening a new batch', onOpen: () {})]));

  testWidgets('tapping a heatmap cell reports its slot and batches', (tester) async {
    (int?, int, int)? tapped;
    await _pumpAt(tester, const Size(1280, 800), 1, CapacityHeatmap(grid: buildCapacityGrid(_batches), onCell: (h, d, l) => tapped = (h, d, l.length)));
    await tester.tap(find.text('4/30'));
    expect(tapped, (7, 0, 1));
    expect(find.text('148/150'), findsNWidgets(7));
  });
}
