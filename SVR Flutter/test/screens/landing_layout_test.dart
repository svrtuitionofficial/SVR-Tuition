// The landing screen is the first thing every cold start renders, and it had no test at all.
// A bare `Row(crossAxisAlignment: stretch)` inside AppScreen's scroll view got unbounded height and
// threw "BoxConstraints forces an infinite height" on every frame, which cascaded into
// `!semantics.parentDataDirty` and left the app stuck on a black screen. These sizes cover both
// branches of the two-up feature grid: 320 dp takes the stacked Column, 360/800 take the Row.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/auth/landing_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(412, 915), 1.0), (Size(800, 1280), 1.0), (Size(780, 360), 1.0), (Size(1280, 800), 1.0)];

/// The test font renders every glyph 1 em wide, which reports overflows no phone shows.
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

  for (final (size, scale) in _sizes) {
    testWidgets('landing screen lays out at ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => const LandingScreen()),
        GoRoute(path: '/login', builder: (_, _) => const SizedBox.shrink()),
        GoRoute(path: '/signup', builder: (_, _) => const SizedBox.shrink()),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            routerConfig: router,
            builder: (context, app) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: app!,
            ),
          ),
        ),
      );
      await tester.pump();

      final e = tester.takeException();
      final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
      expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
    });
  }
}
