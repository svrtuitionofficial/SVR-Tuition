import 'package:flutter/widgets.dart';

import 'device_profile.dart';

/// Decode width for a remote image shown at [logicalWidth] dp: exact on lite phones (no oversized bitmaps in
/// a 2 GB heap), up to 2× on flagships for crisp 3× screens. Pass to `CachedNetworkImage.memCacheWidth` /
/// `Image.network(cacheWidth:)`.
/// Fade-in for remote images: off on lite and under reduce-motion (a per-row 500 ms opacity animation during a
/// chat scroll is exactly the compositing a Mali-400 cannot afford), scaled otherwise.
Duration imageFade([int ms = 150]) => Duration(milliseconds: perfBudget.motionScale == 0 || perfBudget.level == PerfLevel.lite ? 0 : (ms * perfBudget.motionScale).round());

int cacheWidthFor(BuildContext context, double logicalWidth) {
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final scale = perfBudget.imageDecodeScale.clamp(1.0, dpr);
  return (logicalWidth * scale).round().clamp(32, 2048);
}
