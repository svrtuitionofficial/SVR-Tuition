import 'package:flutter/services.dart';

import 'device_profile.dart';

/// Replaces expo-haptics. Every call swallows platform errors (no haptics on emulators / some Androids).
class Haptics {
  const Haptics();

  Future<void> _safe(Future<void> Function() f) async {
    if (!perfBudget.haptics) return;
    try {
      await f();
    } catch (_) {}
  }

  Future<void> lightClick() => _safe(HapticFeedback.lightImpact);
  Future<void> mediumClick() => _safe(HapticFeedback.mediumImpact);
  Future<void> heavyClick() => _safe(HapticFeedback.heavyImpact);
  Future<void> selection() => _safe(HapticFeedback.selectionClick);

  // ponytail: Flutter has no notification haptics; two-tap impacts approximate iOS success/error patterns.
  Future<void> successPattern() => _safe(() async {
        await HapticFeedback.lightImpact();
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await HapticFeedback.mediumImpact();
      });

  Future<void> errorPattern() => _safe(() async {
        await HapticFeedback.heavyImpact();
        await Future<void>.delayed(const Duration(milliseconds: 90));
        await HapticFeedback.heavyImpact();
      });
}

const haptics = Haptics();
