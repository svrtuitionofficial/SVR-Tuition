import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/upload_progress.dart';
import 'package:svr_tuition/shell/upload_progress_banner.dart';
import 'package:svr_tuition/ui/ui.dart';

void main() {
  // Regression: the banner lives in MaterialApp.builder above the Navigator (app.dart), where there is no
  // Overlay. Its cancel AppIconButton used to wrap a Tooltip, which threw "No Overlay widget found".
  testWidgets('upload banner with a cancel button renders above the Navigator', (tester) async {
    final id = startUploadJob('scan.png', 1000, () {});
    addTearDown(() => finishUploadJob(id));
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: const Scaffold(),
        builder: (context, child) => Stack(children: [child!, const UploadProgressBanner()]),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.byType(AppIconButton), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);
  });

  testWidgets('AppIconButton keeps its tooltip inside a route', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: Scaffold(body: AppIconButton(label: 'Close', icon: const Icon(Icons.close), onPressed: () {}))),
    ));
    expect(find.byType(Tooltip), findsOneWidget);
  });
}
