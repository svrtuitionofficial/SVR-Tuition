// AI Tutor pieces of the doubt thread at the sizes that break real phones (same harness as
// student_layout_test.dart): 320×568 @1.6× text, 360×780, 800×1280 and 1280×800.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/ai_doubts.dart';
import 'package:svr_tuition/screens/shared/doubt_thread_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

/// Long lines and an unbroken formula are the point: a short answer fits anywhere.
const _answer = 'Hint: which two numbers multiply to 6 and add to 5?\n'
    '1. Write x^2 + 5x + 6 as x^2 + 2x + 3x + 6 (splitting the middle term).\n'
    '2. Group: x(x + 2) + 3(x + 2) = (x + 2)(x + 3).\n'
    '3. So x = -2 or x = -3. Check: (-2)^2 + 5(-2) + 6 = 4 - 10 + 6 = 0.\n'
    'sqrt(b^2-4ac)=sqrt(25-24)=sqrt(1)=1,x=(-b±sqrt(b^2-4ac))/2a=(-5±1)/2';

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

void _forEachSize(String name, Widget Function() build, {void Function()? verify}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build());
      verify?.call();
    });
  }
}

/// The test font renders every glyph 1 em wide (about twice Roboto); load the SDK's Roboto so widths match devices.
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

  _forEachSize(
    'AI Tutor reply (badge + disclaimer)',
    () => const AiTutorReplyBubble(text: _answer, createdAt: '2026-09-27T10:00:00Z'),
    verify: () {
      expect(find.text('AI Tutor'), findsOneWidget);
      expect(find.text(kAiDisclaimer), findsOneWidget);
    },
  );
  _forEachSize('AI Tutor thinking row', () => const AiTutorThinking(), verify: () => expect(find.text('AI Tutor is thinking…'), findsOneWidget));
}
