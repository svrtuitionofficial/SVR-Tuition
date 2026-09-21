import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../lib/device_profile.dart';

/// Responsive breakpoints from the live window (responds to fold/unfold and split-screen).
/// Widths are dp: 320 = iPhone SE / small Androids, 600+ = tablets and unfolded foldables.
class LayoutInfo {
  final double width, height;
  const LayoutInfo(this.width, this.height);
  bool get isSmall => width < 360;
  bool get isTablet => min(width, height) >= 600;
  bool get isWide => width >= 900;
  /// Tile/card columns for grids: 1 on phones, 2 on tablets, 3 on landscape tablets / desktops.
  int get columns => isWide ? 3 : isTablet ? 2 : 1;
  /// Two-up stat tiles collapse to one column only on very narrow phones.
  int get tileColumns => isSmall ? 1 : isWide ? 4 : isTablet ? 3 : 2;
  /// Readable line length on tablets; null = edge to edge on phones.
  double? get contentMaxWidth => isTablet ? 760 : null;
  double get gutter => isSmall ? 12 : 16;
  /// Material 3 window size class (compact phone / medium tablet-portrait / expanded tablet-landscape).
  WindowClass get windowClass => windowClassOf(width);
  bool get isLandscape => width > height;
}

LayoutInfo useLayout() {
  final size = MediaQuery.sizeOf(useContext());
  return LayoutInfo(size.width, size.height);
}

LayoutInfo layoutOf(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return LayoutInfo(size.width, size.height);
}
