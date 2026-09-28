// Guards for the device-policy pass: high refresh rate only on flagship budgets, the per-budget request cap,
// and the budget-aware page transitions.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/core/request_gate.dart';
import 'package:svr_tuition/lib/device_profile.dart';
import 'package:svr_tuition/lib/device_tier.dart';
import 'package:svr_tuition/theme/theme.dart';

DeviceProfile _profile(DeviceTier tier, {double ram = 8, int cores = 8, double hz = 120, bool saver = false}) => DeviceProfile(
  tier: tier,
  ramGb: ram,
  cores: cores,
  osVersion: 34,
  isLowRamDevice: false,
  isTablet: false,
  refreshRate: hz,
  batterySaver: saver,
  reduceMotion: false,
);

void main() {
  group('high refresh rate policy', () {
    test('ultra and high request the fastest mode', () {
      expect(_profile(DeviceTier.high).level, PerfLevel.ultra);
      expect(wantsHighRefreshRate(_profile(DeviceTier.high)), isTrue);
      expect(wantsHighRefreshRate(_profile(DeviceTier.high, hz: 60)), isTrue); // high
    });

    test('balanced, lite and battery saver keep the system default', () {
      expect(wantsHighRefreshRate(_profile(DeviceTier.mid, ram: 4)), isFalse);
      expect(wantsHighRefreshRate(_profile(DeviceTier.low, ram: 2)), isFalse);
      // Battery saver drops ultra to high, but must still not ask for 120 Hz.
      expect(_profile(DeviceTier.high, saver: true).level, PerfLevel.high);
      expect(wantsHighRefreshRate(_profile(DeviceTier.high, saver: true)), isFalse);
    });
  });

  test('request concurrency follows the budget', () {
    expect(PerfBudget.forLevel(PerfLevel.ultra).requestConcurrency, 6);
    expect(PerfBudget.forLevel(PerfLevel.high).requestConcurrency, 6);
    expect(PerfBudget.forLevel(PerfLevel.balanced).requestConcurrency, 4);
    expect(PerfBudget.forLevel(PerfLevel.lite).requestConcurrency, 3);
  });

  group('RequestGate', () {
    test('never exceeds the limit and admits waiters in order', () async {
      final gate = RequestGate(() => 2);
      final release = List.generate(5, (_) => Completer<void>());
      final started = <int>[];
      var peak = 0;
      final runs = [
        for (var i = 0; i < 5; i++)
          gate.run(() async {
            started.add(i);
            if (gate.active > peak) peak = gate.active;
            await release[i].future;
            return i;
          }),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1]);
      expect(gate.waiting, 3);
      release[1].complete();
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1, 2]);
      for (final r in release) {
        if (!r.isCompleted) r.complete();
      }
      expect(await Future.wait(runs), [0, 1, 2, 3, 4]);
      expect(peak, 2);
      expect(gate.active, 0);
      expect(gate.waiting, 0);
    });

    test('a failing task frees its slot and rethrows', () async {
      final gate = RequestGate(() => 1);
      await expectLater(gate.run<void>(() async => throw StateError('x')), throwsStateError);
      expect(gate.active, 0);
      expect(await gate.run(() async => 7), 7);
    });

    test('a raised limit admits more waiters on the next release', () async {
      var limit = 1;
      final gate = RequestGate(() => limit);
      final first = Completer<void>();
      final started = <int>[];
      final a = gate.run(() async {
        started.add(0);
        await first.future;
      });
      final hold = Completer<void>();
      final rest = [for (var i = 1; i <= 2; i++) gate.run(() async {
        started.add(i);
        await hold.future;
      })];
      await Future<void>.delayed(Duration.zero);
      expect(started, [0]);
      limit = 3;
      first.complete();
      await a;
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1, 2]);
      hold.complete();
      await Future.wait(rest);
    });
  });

  test('page transitions: predictive back on Android unless lite, Cupertino on iOS', () {
    PageTransitionsBuilder android(bool lite) => buildMaterialTheme(lightColors, false, liteMotion: lite).pageTransitionsTheme.builders[TargetPlatform.android]!;
    expect(android(false), isA<PredictiveBackPageTransitionsBuilder>());
    expect(android(true), isA<FadeUpwardsPageTransitionsBuilder>());
    expect(buildMaterialTheme(lightColors, false).pageTransitionsTheme.builders[TargetPlatform.iOS], isA<CupertinoPageTransitionsBuilder>());
    expect(buildMaterialTheme(lightColors, false, liteMotion: true).splashFactory, InkRipple.splashFactory);
  });
}
