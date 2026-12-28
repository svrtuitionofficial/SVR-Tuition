import 'dart:async';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'device_tier.dart';

/// What the phone can do (static: RAM/cores/OS/display) + what it should do right now
/// (dynamic: battery saver, low-power mode, OS reduce-motion). One source of truth for every
/// "how much can this device take" decision, from ₹5k Android Go phones to Pro Max iPhones.
class DeviceProfile {
  final DeviceTier tier;
  final double ramGb;
  final int cores;
  /// Android SDK int or iOS major version.
  final int osVersion;
  final bool isLowRamDevice;
  final bool isTablet;
  /// Display refresh rate in Hz (60 on most budget phones, 90/120 on newer ones).
  final double refreshRate;
  final bool batterySaver;
  final bool reduceMotion;

  const DeviceProfile({
    required this.tier,
    required this.ramGb,
    required this.cores,
    required this.osVersion,
    required this.isLowRamDevice,
    required this.isTablet,
    required this.refreshRate,
    required this.batterySaver,
    required this.reduceMotion,
  });

  static const unknown = DeviceProfile(tier: DeviceTier.mid, ramGb: 4, cores: 8, osVersion: 0, isLowRamDevice: false, isTablet: false, refreshRate: 60, batterySaver: false, reduceMotion: false);

  DeviceProfile copyWith({bool? batterySaver, bool? reduceMotion}) => DeviceProfile(
        tier: tier,
        ramGb: ramGb,
        cores: cores,
        osVersion: osVersion,
        isLowRamDevice: isLowRamDevice,
        isTablet: isTablet,
        refreshRate: refreshRate,
        batterySaver: batterySaver ?? this.batterySaver,
        reduceMotion: reduceMotion ?? this.reduceMotion,
      );

  /// Effective performance level. Battery saver / low-power mode drops one level; reduce-motion
  /// disables decorative animation regardless of hardware.
  PerfLevel get level {
    var l = switch (tier) {
      DeviceTier.high => (ramGb >= 8 && cores >= 8 && refreshRate >= 90) ? PerfLevel.ultra : PerfLevel.high,
      DeviceTier.mid => PerfLevel.balanced,
      DeviceTier.low => PerfLevel.lite,
    };
    if (batterySaver && l != PerfLevel.lite) l = PerfLevel.values[l.index + 1];
    return l;
  }

  PerfBudget get budget => PerfBudget.forLevel(level, reduceMotion: reduceMotion, refreshRate: refreshRate);
}

/// ultra: flagships on 90/120 Hz — everything on. high: flagships / iPhone 12+. balanced: mid-range.
/// lite: <3 GB / Android Go / battery saver on a mid phone — no decorative motion, no glow, tighter caches.
enum PerfLevel { ultra, high, balanced, lite }

class PerfBudget {
  final PerfLevel level;
  /// Multiplier for animation durations and stagger delays (0 = instant).
  final double motionScale;
  /// Children beyond this index mount without an entrance animation.
  final int staggerLimit;
  /// Decorative ambient orbs / glows / pulses animate (false = static or hidden).
  final bool decorativeMotion;
  /// Soft shadows on cards (lite draws hairline borders only).
  final bool shadows;
  /// Material ink ripples on tappables.
  final bool ripples;
  /// Haptic feedback.
  final bool haptics;
  /// In-memory decoded image cache cap.
  final int imageCacheBytes;
  final int imageCacheEntries;
  /// Decode remote images at this multiple of the logical size (1 = exact, 2 = crisp on 3x screens).
  final double imageDecodeScale;
  /// "Show more" page size for windowed lists.
  final int listPageSize;
  /// ListView cacheExtent in logical pixels.
  final double listCacheExtent;
  /// Parallel file downloads.
  final int downloadConcurrency;
  /// Supabase realtime events per second budget.
  final int realtimeEventsPerSecond;
  /// Broadcast own presence in chat (costs a websocket heartbeat).
  final bool presenceBroadcast;
  /// Prefetch adjacent data (next tab, thumbnails) while idle.
  final bool prefetch;
  /// Payload size above which JSON decoding moves to an isolate.
  final int isolateJsonThresholdBytes;

  const PerfBudget({
    required this.level,
    required this.motionScale,
    required this.staggerLimit,
    required this.decorativeMotion,
    required this.shadows,
    required this.ripples,
    required this.haptics,
    required this.imageCacheBytes,
    required this.imageCacheEntries,
    required this.imageDecodeScale,
    required this.listPageSize,
    required this.listCacheExtent,
    required this.downloadConcurrency,
    required this.realtimeEventsPerSecond,
    required this.presenceBroadcast,
    required this.prefetch,
    required this.isolateJsonThresholdBytes,
  });

  static const _ultra = PerfBudget(level: PerfLevel.ultra, motionScale: 1, staggerLimit: 30, decorativeMotion: true, shadows: true, ripples: true, haptics: true, imageCacheBytes: 200 << 20, imageCacheEntries: 1500, imageDecodeScale: 2, listPageSize: 80, listCacheExtent: 1000, downloadConcurrency: 6, realtimeEventsPerSecond: 20, presenceBroadcast: true, prefetch: true, isolateJsonThresholdBytes: 256 << 10);
  static const _ultraReduced = PerfBudget(level: PerfLevel.ultra, motionScale: 0, staggerLimit: 30, decorativeMotion: false, shadows: true, ripples: true, haptics: true, imageCacheBytes: 200 << 20, imageCacheEntries: 1500, imageDecodeScale: 2, listPageSize: 80, listCacheExtent: 1000, downloadConcurrency: 6, realtimeEventsPerSecond: 20, presenceBroadcast: true, prefetch: true, isolateJsonThresholdBytes: 256 << 10);
  static const _high = PerfBudget(level: PerfLevel.high, motionScale: 1, staggerLimit: 24, decorativeMotion: true, shadows: true, ripples: true, haptics: true, imageCacheBytes: 120 << 20, imageCacheEntries: 1000, imageDecodeScale: 2, listPageSize: 60, listCacheExtent: 800, downloadConcurrency: 6, realtimeEventsPerSecond: 15, presenceBroadcast: true, prefetch: true, isolateJsonThresholdBytes: 128 << 10);
  static const _highReduced = PerfBudget(level: PerfLevel.high, motionScale: 0, staggerLimit: 24, decorativeMotion: false, shadows: true, ripples: true, haptics: true, imageCacheBytes: 120 << 20, imageCacheEntries: 1000, imageDecodeScale: 2, listPageSize: 60, listCacheExtent: 800, downloadConcurrency: 6, realtimeEventsPerSecond: 15, presenceBroadcast: true, prefetch: true, isolateJsonThresholdBytes: 128 << 10);
  static const _balanced = PerfBudget(level: PerfLevel.balanced, motionScale: 0.8, staggerLimit: 12, decorativeMotion: true, shadows: true, ripples: true, haptics: true, imageCacheBytes: 60 << 20, imageCacheEntries: 500, imageDecodeScale: 1.5, listPageSize: 40, listCacheExtent: 500, downloadConcurrency: 4, realtimeEventsPerSecond: 10, presenceBroadcast: true, prefetch: false, isolateJsonThresholdBytes: 64 << 10);
  static const _balancedReduced = PerfBudget(level: PerfLevel.balanced, motionScale: 0, staggerLimit: 12, decorativeMotion: false, shadows: true, ripples: true, haptics: true, imageCacheBytes: 60 << 20, imageCacheEntries: 500, imageDecodeScale: 1.5, listPageSize: 40, listCacheExtent: 500, downloadConcurrency: 4, realtimeEventsPerSecond: 10, presenceBroadcast: true, prefetch: false, isolateJsonThresholdBytes: 64 << 10);
  static const _lite = PerfBudget(level: PerfLevel.lite, motionScale: 0.55, staggerLimit: 5, decorativeMotion: false, shadows: false, ripples: false, haptics: true, imageCacheBytes: 24 << 20, imageCacheEntries: 150, imageDecodeScale: 1, listPageSize: 20, listCacheExtent: 250, downloadConcurrency: 2, realtimeEventsPerSecond: 5, presenceBroadcast: false, prefetch: false, isolateJsonThresholdBytes: 32 << 10);
  static const _liteReduced = PerfBudget(level: PerfLevel.lite, motionScale: 0, staggerLimit: 5, decorativeMotion: false, shadows: false, ripples: false, haptics: true, imageCacheBytes: 24 << 20, imageCacheEntries: 150, imageDecodeScale: 1, listPageSize: 20, listCacheExtent: 250, downloadConcurrency: 2, realtimeEventsPerSecond: 5, presenceBroadcast: false, prefetch: false, isolateJsonThresholdBytes: 32 << 10);

  factory PerfBudget.forLevel(PerfLevel level, {bool reduceMotion = false, double refreshRate = 60}) {
    return switch (level) {
      PerfLevel.ultra => reduceMotion ? _ultraReduced : _ultra,
      PerfLevel.high => reduceMotion ? _highReduced : _high,
      PerfLevel.balanced => reduceMotion ? _balancedReduced : _balanced,
      PerfLevel.lite => reduceMotion ? _liteReduced : _lite,
    };
  }
}

DeviceProfile _profile = DeviceProfile.unknown;

/// Static snapshot (safe before `runApp`). Prefer [perfProvider] inside widgets so battery-saver changes apply live.
DeviceProfile get deviceProfile => _profile;
PerfBudget get perfBudget => _profile.budget;

/// Call once at startup. One device_info round trip; the battery-saver read happens after the first frame
/// in [DeviceProfileNotifier] so it never gates the splash.
Future<void> initDeviceProfile() async {
  var ramGb = 4.0;
  var cores = Platform.numberOfProcessors;
  var os = 0;
  var lowRam = false;
  var tablet = false;
  try {
    if (Platform.isAndroid) {
      final i = await DeviceInfoPlugin().androidInfo.timeout(const Duration(milliseconds: 600));
      ramGb = i.physicalRamSize / 1024;
      os = i.version.sdkInt;
      lowRam = i.isLowRamDevice;
    } else if (Platform.isIOS) {
      final i = await DeviceInfoPlugin().iosInfo.timeout(const Duration(milliseconds: 600));
      ramGb = i.physicalRamSize / 1024;
      os = int.tryParse(i.systemVersion.split('.').first) ?? 0;
      tablet = i.model.toLowerCase().contains('ipad');
    }
  } catch (_) {}
  deviceTier = tierFor(ramGb: ramGb, lowRam: lowRam);
  var refresh = 60.0;
  try {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isNotEmpty) {
      refresh = views.first.display.refreshRate;
      final size = views.first.physicalSize / views.first.devicePixelRatio;
      tablet = tablet || size.shortestSide >= 600;
    }
  } catch (_) {}
  final reduce = SchedulerBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
  _profile = DeviceProfile(tier: deviceTier, ramGb: ramGb, cores: cores, osVersion: os, isLowRamDevice: lowRam, isTablet: tablet, refreshRate: refresh, batterySaver: false, reduceMotion: reduce);
  applyImageCacheBudget();
}

/// Decoded-image cache sized for the phone, not Flutter's 100 MB default. Idempotent; re-applied when the
/// budget changes live (battery saver).
void applyImageCacheBudget() {
  final b = perfBudget;
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = b.imageCacheBytes
    ..maximumSize = b.imageCacheEntries;
}

class DeviceProfileNotifier extends Notifier<DeviceProfile> {
  @override
  DeviceProfile build() {
    // Battery saver flips at runtime (user toggles it, or the OS at 15%): re-evaluate the level live.
    Timer? poll;
    StreamSubscription<BatteryState>? sub;
    Future<void> refresh() async {
      try {
        final saver = await Battery().isInBatterySaveMode;
        if (saver != state.batterySaver) state = state.copyWith(batterySaver: saver);
      } catch (_) {}
    }

    try {
      sub = Battery().onBatteryStateChanged.listen((_) => refresh());
    } catch (_) {}
    poll = Timer.periodic(const Duration(minutes: 2), (_) => refresh());
    refresh(); // first read, off the startup critical path
    final observer = _A11yObserver(() {
      final reduce = SchedulerBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
      if (reduce != state.reduceMotion) state = state.copyWith(reduceMotion: reduce);
    });
    WidgetsBinding.instance.addObserver(observer);
    ref.onDispose(() {
      poll?.cancel();
      sub?.cancel();
      WidgetsBinding.instance.removeObserver(observer);
    });
    return _profile;
  }
}

class _A11yObserver extends WidgetsBindingObserver {
  final VoidCallback onChange;
  _A11yObserver(this.onChange);
  @override
  void didChangeAccessibilityFeatures() => onChange();
}

final deviceProfileProvider = NotifierProvider<DeviceProfileNotifier, DeviceProfile>(DeviceProfileNotifier.new);

/// `final perf = ref.watch(perfProvider);` — live budget. Widgets gate decorative work on it.
final perfProvider = Provider<PerfBudget>((ref) {
  final b = ref.watch(deviceProfileProvider).budget;
  _profile = ref.read(deviceProfileProvider);
  applyImageCacheBudget();
  return b;
});

/// Window size class (Material 3): compact < 600 dp, medium < 840 dp, expanded ≥ 840 dp.
enum WindowClass { compact, medium, expanded }

WindowClass windowClassOf(double width) => width < 600 ? WindowClass.compact : width < 840 ? WindowClass.medium : WindowClass.expanded;
