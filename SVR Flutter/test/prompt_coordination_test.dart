import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/biometrics.dart';
import 'package:svr_tuition/lib/device_profile.dart';
import 'package:svr_tuition/lib/device_tier.dart';
import 'package:svr_tuition/shell/biometric_offer_sheet.dart';
import 'package:svr_tuition/shell/prompt_coordinator.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/toast.dart';

class _FixedProfile extends DeviceProfileNotifier {
  final DeviceProfile profile;
  _FixedProfile(this.profile);
  @override
  DeviceProfile build() => profile;
}

final _testProfile = DeviceProfile(
  tier: DeviceTier.high,
  ramGb: 8,
  cores: 8,
  osVersion: 33,
  isLowRamDevice: false,
  isTablet: false,
  refreshRate: 60,
  batterySaver: false,
  reduceMotion: false,
);

void main() {
  group('PromptCoordinator', () {
    test('initial state is none', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(promptCoordinatorProvider), ActivePrompt.none);
    });

    test('setActive and clear update prompt coordinator', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(promptCoordinatorProvider.notifier);
      notifier.setActive(ActivePrompt.biometricSheet);
      expect(container.read(promptCoordinatorProvider), ActivePrompt.biometricSheet);
      expect(notifier.isSheetActive, isTrue);
      expect(notifier.isPromptActive, isTrue);

      notifier.clear();
      expect(container.read(promptCoordinatorProvider), ActivePrompt.none);
      expect(notifier.isSheetActive, isFalse);
      expect(notifier.isPromptActive, isFalse);
    });
  });

  group('Toast coordination & dismissAll', () {
    testWidgets('disposing a toast provider cancels delayed dismissal', (tester) async {
      final container = ProviderContainer();
      container.read(toastItemsProvider.notifier).show(ToastKind.info, 'Saved');
      container.dispose();
      await tester.pump(const Duration(seconds: 6));
      expect(tester.takeException(), isNull);
    });

    test('dismissAll empties the active toast items', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(toastItemsProvider.notifier);
      notifier.show(ToastKind.success, 'Test 1');
      notifier.show(ToastKind.info, 'Test 2');
      expect(container.read(toastItemsProvider).length, 2);

      notifier.dismissAll();
      expect(container.read(toastItemsProvider), isEmpty);
    });

    testWidgets('ToastHost does not render cards when biometric sheet is active', (tester) async {
      final container = ProviderContainer(
        overrides: [
          deviceProfileProvider.overrideWith(() => _FixedProfile(_testProfile)),
        ],
      );
      addTearDown(container.dispose);

      container.read(toastItemsProvider.notifier).show(ToastKind.success, 'Notifications enabled!');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  Text('Dashboard Body'),
                  ToastHost(),
                ],
              ),
            ),
          ),
        ),
      );

      // Toast is visible when no modal sheet is active
      expect(find.text('Notifications enabled!'), findsOneWidget);

      // Mark biometricSheet as active
      container.read(promptCoordinatorProvider.notifier).setActive(ActivePrompt.biometricSheet);
      await tester.pump();

      // Toast must be suppressed to avoid hovering over the modal backdrop
      expect(find.text('Notifications enabled!'), findsNothing);

      // Clear the prompt coordinator
      container.read(promptCoordinatorProvider.notifier).clear();
      await tester.pump();

      // Toast reappears smoothly once modal backdrop is gone
      expect(find.text('Notifications enabled!'), findsOneWidget);

      // Drain timer before test ends
      container.read(toastItemsProvider.notifier).dismissAll();
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('BiometricOfferSheet UI', () {
    testWidgets('renders redesigned biometric offer sheet with proper buttons', (tester) async {
      var declineCalled = false;

      const info = BiometricInfo(available: true, label: 'Fingerprint');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceProfileProvider.overrideWith(() => _FixedProfile(_testProfile)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showBiometricOfferSheet(
                      context,
                      info: info,
                      onEnable: () async => true,
                      onDecline: () {
                        declineCalled = true;
                      },
                    );
                  },
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      // Tap to open sheet
      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      // Verify Title, Subtitle, Trust Badge, and Buttons
      expect(find.text('Unlock with Fingerprint'), findsOneWidget);
      expect(find.text('Encrypted on this device'), findsOneWidget);
      expect(find.text('Enable Fingerprint'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);

      // Tap 'Not now'
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();

      expect(declineCalled, isTrue);
      // Sheet should be dismissed
      expect(find.text('Unlock with Fingerprint'), findsNothing);
    });

    testWidgets('tapping Enable calls onEnable and dismisses sheet', (tester) async {
      var enabledCalled = false;
      const info = BiometricInfo(available: true, label: 'Fingerprint');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceProfileProvider.overrideWith(() => _FixedProfile(_testProfile)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showBiometricOfferSheet(
                      context,
                      info: info,
                      onEnable: () async {
                        enabledCalled = true;
                        return true;
                      },
                      onDecline: () {},
                    );
                  },
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Enable Fingerprint'));
      await tester.pumpAndSettle();

      expect(enabledCalled, isTrue);
      expect(find.text('Unlock with Fingerprint'), findsNothing);
    });

    testWidgets('renders dark mode biometric offer sheet without null operator errors', (tester) async {
      const info = BiometricInfo(available: true, label: 'Fingerprint');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceProfileProvider.overrideWith(() => _FixedProfile(_testProfile)),
            isDarkProvider.overrideWithValue(true),
            colorsProvider.overrideWithValue(darkColors),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showBiometricOfferSheet(
                      context,
                      info: info,
                      onEnable: () async => true,
                      onDecline: () {},
                    );
                  },
                  child: const Text('Open Dark Sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dark Sheet'));
      await tester.pumpAndSettle();

      expect(find.text('Unlock with Fingerprint'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
