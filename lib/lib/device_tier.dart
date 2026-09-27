import 'device_profile.dart';

/// Capability bucket from RAM (primary). One source of truth for every "how much can this phone take"
/// decision: animation budget, list windowing, download parallelism, image cache policy.
/// Unknown (emulators) → mid.
///   low  : < 3 GB — Android Go / ₹5k phones, iPhone 6/6s/7, SE (1st gen)
///   mid  : 3–6 GB — most Indian mid-range Androids, iPhone 8/X/XR/11
///   high : ≥ 6 GB — flagships, iPhone 12 and newer
enum DeviceTier { high, mid, low }

DeviceTier deviceTier = DeviceTier.mid;

/// Set by [initDeviceProfile] (one device_info round trip serves both).
DeviceTier tierFor({required double ramGb, required bool lowRam}) => lowRam || ramGb < 3 ? DeviceTier.low : ramGb >= 6 ? DeviceTier.high : DeviceTier.mid;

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
