import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/navigation/role_nav.dart';
import 'package:svr_tuition/shell/role_shell.dart';

GoRouter _buildTestRouter(UserRole role) {
  final tabs = roleTabs[role]!;
  return GoRouter(
    initialLocation: tabs[0].path,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => RoleShell(role: role, navigationShell: shell),
        branches: [
          for (var i = 0; i < tabs.length; i++)
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: tabs[i].path,
                  builder: (_, _) => Scaffold(body: Text('Content ${tabs[i].label}')),
                ),
              ],
            ),
        ],
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final role in UserRole.values) {
    testWidgets('RoleShell renders all tabs for ${role.name}', (tester) async {
      final router = _buildTestRouter(role);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final tab in roleTabs[role]!) {
        expect(find.text(tab.label), findsOneWidget);
        expect(find.byIcon(tab.icon), findsOneWidget);
      }
    });
  }

  testWidgets('Tapping tab switches branch and animates without errors', (tester) async {
    final router = _buildTestRouter(UserRole.student);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Content Dashboard'), findsOneWidget);

    // Tap second tab (Papers)
    await tester.tap(find.text('Papers'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    expect(find.text('Content Papers'), findsOneWidget);
  });

  const testSizes = [
    (Size(320, 568), 1.6),
    (Size(360, 780), 1.0),
    (Size(800, 1280), 1.0),
  ];

  for (final (size, scale) in testSizes) {
    testWidgets('RoleShell bottom navbar fits ${size.width}x${size.height} @${scale}x without overflow', (tester) async {
      final router = _buildTestRouter(UserRole.student);
      tester.view.physicalSize = size * 2.0;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
              padding: const EdgeInsets.only(bottom: 20),
            ),
            child: MaterialApp.router(
              routerConfig: router,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  }
}
