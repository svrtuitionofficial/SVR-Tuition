import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Phones stay portrait (every phone screen is designed and tested for it); tablets and unfolded foldables
/// (shortest side >= 600 dp, the Material tablet breakpoint) rotate freely and get the adaptive layouts.
List<DeviceOrientation> orientationsFor(Size logicalSize) => logicalSize.shortestSide >= 600 ? DeviceOrientation.values : const [DeviceOrientation.portraitUp];

List<DeviceOrientation>? _applied;

/// Sets the allowed orientations from the current display. Cheap and idempotent: safe on every metrics change.
void applyOrientationPolicy() {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return;
  final view = views.first;
  // The physical display, not the window: a split-screen window on a tablet is still a tablet, while a
  // folded foldable reports its small outer screen.
  final display = view.display;
  final size = display.size.isEmpty ? view.physicalSize / view.devicePixelRatio : display.size / display.devicePixelRatio;
  if (size.isEmpty) return;
  final next = orientationsFor(size);
  if (_applied != null && listEquals(next, _applied)) return;
  _applied = next;
  unawaited(SystemChrome.setPreferredOrientations(next));
}

class _OrientationObserver with WidgetsBindingObserver {
  // Fold / unfold swaps the display: re-evaluate (keyboard-driven metric changes dedupe to a no-op).
  @override
  void didChangeMetrics() => applyOrientationPolicy();
}

/// Call once after [WidgetsFlutterBinding.ensureInitialized].
void initOrientationPolicy() {
  applyOrientationPolicy();
  WidgetsBinding.instance.addObserver(_OrientationObserver());
}
