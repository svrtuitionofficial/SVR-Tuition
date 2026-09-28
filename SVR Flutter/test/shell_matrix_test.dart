// The app shell on every device class: role tabs + header, menu sheet, offline / upload banners, toasts, lock
// screen and the error fallback, from a 320 dp Android 8 phone at 1.6x bold text to a landscape tablet with a
// side cutout. Any RenderFlex overflow fails the test; the lite budget must paint no blurred shadow and hold
// no opacity layer at rest.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:svr_tuition/auth/auth_provider.dart';
import 'package:svr_tuition/hooks/use_online.dart';
import 'package:svr_tuition/lib/biometrics.dart';
import 'package:svr_tuition/lib/device_profile.dart';
import 'package:svr_tuition/lib/offline_queue.dart';
import 'package:svr_tuition/lib/upload_progress.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/navigation/role_nav.dart';
import 'package:svr_tuition/shell/app_header.dart';
import 'package:svr_tuition/shell/biometric_gate.dart';
import 'package:svr_tuition/shell/error_boundary.dart';
import 'package:svr_tuition/shell/menu_sheet.dart';
import 'package:svr_tuition/shell/notification_bell.dart';
import 'package:svr_tuition/shell/offline_banner.dart';
import 'package:svr_tuition/shell/offline_queue_sheet.dart';
import 'package:svr_tuition/shell/role_shell.dart';
import 'package:svr_tuition/shell/upload_progress_banner.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/toast.dart';

import 'support/core_harness.dart';

const _longName = 'Venkatasubramaniam Krishnamoorthy Iyengar';

class _FixedUnread extends UnreadCountNotifier {
  final int n;
  _FixedUnread(this.n);
  @override
  int build() => n;
}

class _FixedUploads extends UploadProgressNotifier {
  final List<UploadJob> jobs;
  _FixedUploads(this.jobs);
  @override
  List<UploadJob> build() => jobs;
}

class _FixedQueue extends OfflineQueueNotifier {
  final List<QueueEntry> entries;
  _FixedQueue(this.entries);
  @override
  List<QueueEntry> build() => entries;
}

Profile _profile(UserRole role) => Profile(id: 'u1', email: 'venkatasubramaniam.krishnamoorthy@example-school.in', fullName: _longName, role: role, isActive: true);

QueueEntry _entry(String id, {int retries = 0, String? error}) => QueueEntry(
      id: id,
      path: '/api/tutor/attendance',
      method: 'POST',
      body: const {'entries': [1, 2, 3], 'date': '2026-03-12'},
      createdAt: DateTime.utc(2026, 3, 12, 4, 30).millisecondsSinceEpoch,
      retryCount: retries,
      lastError: error,
      meta: const QueueMeta(kind: 'attendance-save', clientId: 'c', label: 'Attendance · Grade 10 Mathematics Evening Batch · 12 Mar'),
    );

/// Tab body with state that a resize or rotation must not lose.
class _TabBody extends StatefulWidget {
  final String label;
  const _TabBody(this.label);
  @override
  State<_TabBody> createState() => _TabBodyState();
}

class _TabBodyState extends State<_TabBody> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [Text('Content ${widget.label}'), TextField(key: ValueKey('field-${widget.label}'), controller: controller)]),
      );
}

GoRouter _router(UserRole role) {
  final tabs = roleTabs[role]!;
  return GoRouter(
    initialLocation: tabs[0].path,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => RoleShell(role: role, navigationShell: shell),
        branches: [
          for (final t in tabs)
            StatefulShellBranch(routes: [GoRoute(path: t.path, builder: (_, _) => _TabBody(t.label))]),
        ],
      ),
    ],
  );
}

Widget _shellApp(Device d, GoRouter router, {List<Override> overrides = const []}) => ProviderScope(
      overrides: [...deviceOverrides(d), profileProvider.overrideWithValue(null), ...overrides],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp.router(
          theme: buildMaterialTheme(ref.watch(colorsProvider), d.dark, liteMotion: d.level == PerfLevel.lite),
          builder: (context, app) => Directionality(textDirection: d.rtl ? TextDirection.rtl : TextDirection.ltr, child: app!),
          routerConfig: router,
        ),
      ),
    );

void main() {
  setUpAll(loadRoboto);

  group('role shell', () {
    for (final d in kDevices) {
      for (final role in UserRole.values) {
        testWidgets('${role.name} tabs + header fit: $d', (tester) async {
          setWindow(tester, d);
          await tester.pumpWidget(_shellApp(d, _router(role), overrides: [unreadCountProvider.overrideWith(() => _FixedUnread(128))]));
          await tester.pumpAndSettle();

          for (final tab in roleTabs[role]!) {
            expect(find.text(tab.label), findsOneWidget, reason: 'every tab keeps its label on $d');
          }
          expect(find.text('99+'), findsOneWidget);
          // Switching tabs animates the pill and the indicator; it must settle (no ticker left running).
          await tester.tap(find.text(roleTabs[role]!.last.label));
          await tester.pumpAndSettle();
          expect(find.text('Content ${roleTabs[role]!.last.label}'), findsOneWidget);
          expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing in the shell repaints per frame at rest');
        });
      }
    }

    testWidgets('the bar and header stay inside the system insets (cutout, gesture bar)', (tester) async {
      const d = Device('tall flagship', Size(412, 915), level: PerfLevel.ultra, insets: EdgeInsets.only(top: 44, bottom: 24));
      setWindow(tester, d);
      await tester.pumpWidget(_shellApp(d, _router(UserRole.student)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.bySemanticsLabel('Open menu')).top, greaterThanOrEqualTo(44), reason: 'header buttons clear the status bar / cutout');
      for (final tab in roleTabs[UserRole.student]!) {
        expect(tester.getRect(find.text(tab.label)).bottom, lessThanOrEqualTo(915 - 24), reason: 'tab labels clear the gesture bar');
      }
    });

    testWidgets('the tab bar leaves when the keyboard opens and returns after it', (tester) async {
      const d = Device('budget phone', Size(360, 780));
      setWindow(tester, d);
      await tester.pumpWidget(_shellApp(d, _router(UserRole.tutor)));
      await tester.pumpAndSettle();
      expect(find.text('Homework'), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(find.text('Homework'), findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Homework'), findsOneWidget);
    });

    testWidgets('live resize (rotation, split-screen, unfold) keeps the tab, its state and its layout', (tester) async {
      const d = Device('budget phone', Size(360, 780));
      setWindow(tester, d);
      await tester.pumpWidget(_shellApp(d, _router(UserRole.student)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Homework'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-Homework')), 'half written answer');

      for (final size in const [Size(780, 360), Size(1280, 800), Size(600, 400), Size(360, 330), Size(320, 568), Size(800, 1280)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'no overflow at $size');
        expect(find.text('Content Homework'), findsOneWidget, reason: 'same tab at $size');
        expect(find.text('half written answer'), findsOneWidget, reason: 'field text survives the resize to $size');
        expect(tester.getSize(find.byType(RoleShell)), size);
      }
    });

    for (final level in const [PerfLevel.lite, PerfLevel.ultra]) {
      testWidgets('${level.name} budget: ${level == PerfLevel.lite ? 'no shadow, no opacity layer' : 'shadows on'}', (tester) async {
        final d = Device('phone', const Size(360, 780), level: level);
        setWindow(tester, d);
        await tester.pumpWidget(_shellApp(d, _router(UserRole.student), overrides: [unreadCountProvider.overrideWith(() => _FixedUnread(3))]));
        await tester.pumpAndSettle();
        final shell = find.byType(RoleShell);
        final shadows = decorationsUnder(shell).where((b) => b.boxShadow != null && b.boxShadow!.isNotEmpty);
        if (level == PerfLevel.lite) {
          expect(shadows, isEmpty);
          expect(find.descendant(of: shell, matching: find.byType(BackdropFilter)), findsNothing);
          expect(find.descendant(of: shell, matching: find.byType(ImageFiltered)), findsNothing);
          // At rest nothing is translucent: an opacity of 1 paints straight through, anything less is an
          // offscreen layer on every frame.
          expect(tester.widgetList<FadeTransition>(find.descendant(of: shell, matching: find.byType(FadeTransition))).where((f) => f.opacity.value < 1), isEmpty);
          expect(tester.widgetList<Opacity>(find.descendant(of: shell, matching: find.byType(Opacity))).where((o) => o.opacity < 1), isEmpty);
          expect(tester.widgetList<AnimatedOpacity>(find.descendant(of: shell, matching: find.byType(AnimatedOpacity))).where((o) => o.opacity < 1), isEmpty);
        } else {
          expect(shadows, isNotEmpty, reason: 'flagships keep the richer chrome');
        }
      });
    }

    testWidgets('reduce motion: a tab switch is instant', (tester) async {
      const d = Device('phone', Size(360, 780), level: PerfLevel.ultra, reduceMotion: true);
      setWindow(tester, d);
      await tester.pumpWidget(_shellApp(d, _router(UserRole.student)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Results'));
      await tester.pump();
      // One more frame for the zero-length implicit animations to report completion; then nothing may tick.
      await tester.pump();
      expect(find.text('Content Results'), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'no animation controller ticking');
    });
  });

  group('header', () {
    for (final d in kDevices) {
      testWidgets('long title ellipsises between the buttons: $d', (tester) async {
        setWindow(tester, d);
        await tester.pumpWidget(appOn(
          d,
          const Scaffold(appBar: AppHeader(role: UserRole.admin, title: 'Attendance Insights and Payment Activity'), body: SizedBox.expand()),
          overrides: [profileProvider.overrideWithValue(null)],
        ));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Open menu'), findsOneWidget);
        expect(find.bySemanticsLabel('Notifications'), findsOneWidget);
      });
    }
  });

  group('menu sheet', () {
    for (final d in kDevices) {
      for (final role in UserRole.values) {
        testWidgets('${role.name} menu fits and lists every destination: $d', (tester) async {
          setWindow(tester, d);
          await tester.pumpWidget(appOn(
            d,
            Scaffold(body: Consumer(builder: (context, ref, _) => TextButton(onPressed: () => showMenuSheet(context, ref, role), child: const Text('open')))),
            overrides: [profileProvider.overrideWithValue(_profile(role))],
          ));
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();

          expect(find.text('${role.name.toUpperCase()} PORTAL'), findsOneWidget);
          // Every screen registered for the role is reachable from the menu, whatever group it lands in.
          for (final item in roleNav[role]!) {
            expect(find.descendant(of: find.byType(MenuSheet), matching: find.text(item.label)), findsOneWidget, reason: '${item.label} is in the ${role.name} menu');
          }
          await tester.scrollUntilVisible(find.text('Sign Out'), 200, scrollable: find.byType(Scrollable).last);
          expectNotTruncated(tester, 'Sign Out');
          final sheet = tester.getRect(find.byType(MenuSheet));
          expect(sheet.width, lessThanOrEqualTo(640), reason: 'sheets cap their width on tablets');
        });
      }
    }
  });

  group('offline banner', () {
    List<Override> offline({int queued = 0}) => [
          onlineProvider.overrideWith((ref) => Stream.value(false)),
          offlineQueueProvider.overrideWith(() => _FixedQueue([for (var i = 0; i < queued; i++) _entry('q$i')])),
        ];

    for (final d in kDevices) {
      testWidgets('fits, and the header sits right under it: $d', (tester) async {
        setWindow(tester, d);
        await tester.pumpWidget(appOn(
          d,
          const OfflineBannerLayout(child: Scaffold(appBar: AppHeader(role: UserRole.tutor), body: SizedBox.expand())),
          overrides: [profileProvider.overrideWithValue(null), ...offline(queued: 12)],
        ));
        await tester.pumpAndSettle();
        expect(find.text('You are offline'), findsOneWidget);
        expect(find.textContaining('12 changes queued'), findsOneWidget);
        final banner = tester.getRect(find.byType(OfflineBanner));
        expect(banner.top, 0);
        expect(tester.getRect(find.text('You are offline')).top, greaterThanOrEqualTo(d.insets.top), reason: 'banner text clears the status bar');
        // The status-bar inset is spent once, by the banner: the header below must not add it again.
        expect(tester.getRect(find.bySemanticsLabel('Open menu')).top - banner.bottom, lessThan(16));
      });
    }

    testWidgets('online and nothing queued: no banner, the header keeps the status-bar inset', (tester) async {
      const d = Device('budget phone', Size(360, 780));
      setWindow(tester, d);
      await tester.pumpWidget(appOn(
        d,
        const OfflineBannerLayout(child: Scaffold(appBar: AppHeader(role: UserRole.tutor), body: SizedBox.expand())),
        overrides: [profileProvider.overrideWithValue(null), onlineProvider.overrideWith((ref) => Stream.value(true)), offlineQueueProvider.overrideWith(() => _FixedQueue(const []))],
      ));
      await tester.pumpAndSettle();
      expect(find.text('You are offline'), findsNothing);
      expect(tester.getRect(find.bySemanticsLabel('Open menu')).top, greaterThanOrEqualTo(24));
    });

    for (final d in kDevices) {
      testWidgets('queue sheet lists entries with a date that formats: $d', (tester) async {
        setWindow(tester, d);
        await tester.pumpWidget(appOn(
          d,
          Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => showOfflineQueueSheet(context), child: const Text('open')))),
          overrides: [
            onlineProvider.overrideWith((ref) => Stream.value(false)),
            offlineQueueProvider.overrideWith(() => _FixedQueue([_entry('a'), _entry('b', retries: 3, error: 'The server is having trouble (502). Please try again in a moment.')])),
          ],
        ));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Pending sync'), findsOneWidget);
        // 04:30 UTC is 10:00 IST on any phone, whatever its own timezone.
        expect(find.text('Queued at 12 Mar 10:00 am'), findsNWidgets(2));
        expect(find.text('Retrying (3)'), findsOneWidget);
        expectNotTruncated(tester, 'Retry now');
      });
    }
  });

  group('upload banner', () {
    for (final d in kDevices) {
      testWidgets('two uploads with long names fit: $d', (tester) async {
        setWindow(tester, d);
        final jobs = [
          UploadJob(id: 'u1', name: 'Grade 10 Mathematics Chapter 7 Coordinate Geometry answer sheet scan.pdf', bytesSent: 3 << 20, totalBytes: 19 << 20, startedAt: 0, cancel: () {}),
          UploadJob(id: 'u2', name: 'photo.jpg', bytesSent: 0, totalBytes: 0, startedAt: 0),
        ];
        await tester.pumpWidget(appOn(
          d,
          const Scaffold(body: Stack(children: [SizedBox.expand(), UploadProgressBanner()])),
          overrides: [uploadProgressProvider.overrideWith(() => _FixedUploads(jobs))],
        ));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Cancel upload'), findsOneWidget);
        expect(find.text('Preparing…'), findsOneWidget);
        final card = tester.getRect(find.bySemanticsLabel('Cancel upload'));
        expect(card.top, greaterThanOrEqualTo(d.insets.top));
        expect(tester.getSize(find.byType(UploadProgressBanner).first).width, lessThanOrEqualTo(d.size.width));
      });
    }
  });

  group('toasts', () {
    for (final d in kDevices) {
      testWidgets('three long toasts fit under the status bar: $d', (tester) async {
        setWindow(tester, d);
        late WidgetRef ref;
        await tester.pumpWidget(appOn(
          d,
          Scaffold(
            body: Stack(children: [
              Consumer(builder: (context, r, _) {
                ref = r;
                return const SizedBox.expand();
              }),
              const ToastHost(),
            ]),
          ),
        ));
        ref.read(toastProvider).error('Could not save attendance for Grade 10 Mathematics Evening Batch', 'Too many requests. Try again in 12 s.');
        ref.read(toastProvider).success('Synced 12 pending changes');
        ref.read(toastProvider).info('Back online — syncing your data...', 'x' * 900);
        await tester.pumpAndSettle();
        expect(find.text('Synced 12 pending changes'), findsOneWidget);
        // The stack is clipped to the window below the status bar; when it cannot all fit (a split-screen
        // half), the newest toast is the one in view.
        final stack = tester.getRect(find.descendant(of: find.byType(ToastHost), matching: find.byType(SingleChildScrollView)));
        expect(stack.top, greaterThanOrEqualTo(d.insets.top), reason: 'toasts clear the status bar / cutout');
        expect(stack.bottom, lessThanOrEqualTo(d.size.height), reason: 'a very long message cannot push toasts off screen');
        expect(stack.width, lessThanOrEqualTo(560));
        final newest = tester.getRect(find.text('Back online — syncing your data...'));
        expect(newest.top, greaterThanOrEqualTo(stack.top));
        expect(newest.bottom, lessThanOrEqualTo(stack.bottom));
        for (final dismiss in find.bySemanticsLabel('Dismiss').evaluate()) {
          final box = dismiss.renderObject! as RenderBox;
          expect(box.size.shortestSide, greaterThanOrEqualTo(44), reason: 'dismiss is a full touch target');
        }
        // Let the auto-dismiss timers run out (errors linger 5 s).
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        expect(find.text('Synced 12 pending changes'), findsNothing);
      });
    }
  });

  group('biometric lock screen', () {
    for (final d in kDevices) {
      for (final label in const ['Face or Fingerprint', 'Fingerprint']) {
        testWidgets('$label fits and keeps both ways out: $d', (tester) async {
          setWindow(tester, d);
          await tester.pumpWidget(appOn(
            d,
            BiometricLockScreen(info: BiometricInfo(available: true, label: label), authing: false, error: 'Too many attempts. Use your device PIN, or sign out and use your password.', onUnlock: () {}, onSignOut: () {}),
          ));
          await tester.pumpAndSettle();
          expect(find.text('Unlock with $label'), findsOneWidget);
          await tester.ensureVisible(find.text('Sign out and use password'));
          await tester.pumpAndSettle();
          expectNotTruncated(tester, 'Sign out and use password');
        });
      }
    }
  });

  group('error fallback', () {
    for (final d in kDevices) {
      testWidgets('shows a human message and a way back: $d', (tester) async {
        setWindow(tester, d);
        var retried = 0;
        await tester.pumpWidget(appOn(d, ErrorFallback(error: StateError("type 'Null' is not a subtype of type 'String' in type cast"), onRetry: () => retried++)));
        await tester.pumpAndSettle();
        expect(find.text('Something went wrong'), findsOneWidget);
        expect(find.textContaining('subtype'), findsNothing, reason: 'no raw exception text for users');
        await tester.tap(find.text('Try again'));
        expect(retried, 1);
      });
    }
  });
}
