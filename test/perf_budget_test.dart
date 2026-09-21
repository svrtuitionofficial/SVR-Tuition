import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/device_profile.dart';
import 'package:svr_tuition/lib/device_tier.dart';
import 'package:svr_tuition/ui/motion.dart';

DeviceProfile _profile(DeviceTier tier, {double ram = 4, int cores = 8, double hz = 60, bool saver = false, bool reduce = false}) =>
    DeviceProfile(tier: tier, ramGb: ram, cores: cores, osVersion: 30, isLowRamDevice: false, isTablet: false, refreshRate: hz, batterySaver: saver, reduceMotion: reduce);

/// Test double: no battery plugin, no periodic poll (a pending Timer fails widget tests).
class _FixedProfile extends DeviceProfileNotifier {
  final DeviceProfile profile;
  _FixedProfile(this.profile);
  @override
  DeviceProfile build() => profile;
}

void main() {
  group('PerfLevel derivation', () {
    test('tier x hardware', () {
      expect(_profile(DeviceTier.high, ram: 8, hz: 120).level, PerfLevel.ultra);
      expect(_profile(DeviceTier.high, ram: 8, hz: 60).level, PerfLevel.high);
      expect(_profile(DeviceTier.high, ram: 6, hz: 120).level, PerfLevel.high);
      expect(_profile(DeviceTier.mid).level, PerfLevel.balanced);
      expect(_profile(DeviceTier.low, ram: 2).level, PerfLevel.lite);
    });

    test('battery saver drops one level and never underflows', () {
      expect(_profile(DeviceTier.high, ram: 8, hz: 120, saver: true).level, PerfLevel.high);
      expect(_profile(DeviceTier.high, saver: true).level, PerfLevel.balanced);
      expect(_profile(DeviceTier.mid, saver: true).level, PerfLevel.lite);
      expect(_profile(DeviceTier.low, ram: 2, saver: true).level, PerfLevel.lite);
    });

    test('reduce motion zeroes motion without changing the level', () {
      final p = _profile(DeviceTier.high, ram: 8, hz: 120, reduce: true);
      expect(p.level, PerfLevel.ultra);
      expect(p.budget.motionScale, 0);
      expect(p.budget.decorativeMotion, isFalse);
      expect(p.budget.shadows, isTrue);
    });

    test('lite budget turns off the expensive extras', () {
      final b = _profile(DeviceTier.low, ram: 2).budget;
      expect(b.shadows, isFalse);
      expect(b.ripples, isFalse);
      expect(b.decorativeMotion, isFalse);
      expect(b.presenceBroadcast, isFalse);
      expect(b.motionScale, greaterThan(0));
    });
  });

  Widget host(DeviceProfile p, Widget child) => ProviderScope(
        overrides: [deviceProfileProvider.overrideWith(() => _FixedProfile(p))],
        child: MaterialApp(home: child),
      );

  Finder opacityAbove(String text) => find.ancestor(of: find.text(text), matching: find.byType(Opacity));

  testWidgets('Reveal renders its child immediately when motionScale == 0', (tester) async {
    await tester.pumpWidget(host(_profile(DeviceTier.high, reduce: true), const Reveal(child: Text('hi'))));
    // First frame, no time advanced: the child is already at its end state with no fade layer.
    expect(find.text('hi'), findsOneWidget);
    expect(opacityAbove('hi'), findsNothing);
  });

  testWidgets('Reveal fades in when motion is on', (tester) async {
    await tester.pumpWidget(host(_profile(DeviceTier.high), const Reveal(child: Text('hi'))));
    expect(tester.widget<Opacity>(opacityAbove('hi')).opacity, 0);
    await tester.pumpAndSettle();
    expect(opacityAbove('hi'), findsNothing);
  });
}
