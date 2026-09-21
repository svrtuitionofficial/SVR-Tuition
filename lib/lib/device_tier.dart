import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

import 'device_profile.dart';

/// Capability bucket from RAM (primary). One source of truth for every "how much can this phone take"
/// decision: animation budget, list windowing, download parallelism, image cache policy.
/// Unknown (emulators) → mid.
///   low  : < 3 GB — Android Go / ₹5k phones, iPhone 6/6s/7, SE (1st gen)
///   mid  : 3–6 GB — most Indian mid-range Androids, iPhone 8/X/XR/11
///   high : ≥ 6 GB — flagships, iPhone 12 and newer
enum DeviceTier { high, mid, low }

DeviceTier deviceTier = DeviceTier.mid;

/// Call once at startup (before runApp) so the derived constants are correct for the whole session.
Future<void> initDeviceTier() async {
  try {
    if (Platform.isAndroid) {
      final info = await DeviceInfoPlugin().androidInfo.timeout(const Duration(milliseconds: 600));
      final gb = info.physicalRamSize / 1024; // MB → GB
      deviceTier = gb >= 6 ? DeviceTier.high : gb >= 3 ? DeviceTier.mid : DeviceTier.low;
      if (info.isLowRamDevice) deviceTier = DeviceTier.low;
    } else if (Platform.isIOS) {
      final info = await DeviceInfoPlugin().iosInfo.timeout(const Duration(milliseconds: 600));
      final gb = info.physicalRamSize / 1024;
      deviceTier = gb >= 6 ? DeviceTier.high : gb >= 3 ? DeviceTier.mid : DeviceTier.low;
    }
  } catch (_) {
    deviceTier = DeviceTier.mid;
  }
}

bool get isLowEnd => deviceTier == DeviceTier.low;

// Derived budgets now come from the live PerfBudget (device_profile.dart) so battery saver / reduce-motion
// apply too; the names are kept so existing call sites keep working.
/// Parallel file downloads per batch.
int get downloadConcurrency => perfBudget.downloadConcurrency;

/// Multiplier for animation durations and stagger delays.
double get motionScale => perfBudget.motionScale;

/// Children beyond this index mount without an entrance animation.
int get staggerLimit => perfBudget.staggerLimit;

/// Page size for useWindowed / "show more" lists.
int get listPageSize => perfBudget.listPageSize;

/// ListView.builder cacheExtent (px) per tier.
double get listCacheExtent => perfBudget.listCacheExtent;
