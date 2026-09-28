import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../core/storage.dart';
import 'colors.dart';

export 'colors.dart';

class Spacing {
  Spacing._();
  static const double xs = 4, sm = 8, md = 12, lg = 16, xl = 20, xxl = 24, xxxl = 32;
}

class Radii {
  Radii._();
  static const double sm = 8, md = 12, lg = 14, xl = 18, xxl = 22, full = 999;
}

class FontSizes {
  FontSizes._();
  static const double xs = 12, sm = 14, md = 16, lg = 18, xl = 20, xxl = 24, xxxl = 30, display = 36;
}

const double kTouchTarget = 48;

class Shadows {
  Shadows._();
  static const card = [BoxShadow(color: Color(0x0f0f172a), blurRadius: 12, offset: Offset(0, 4))];
  static const raised = [BoxShadow(color: Color(0x1f0f172a), blurRadius: 20, offset: Offset(0, 8))];
}

enum ThemePreference { light, dark, system }

class ThemeState {
  final ThemePreference preference;
  final Brightness system;
  const ThemeState(this.preference, this.system);
  bool get isDark => preference == ThemePreference.system ? system == Brightness.dark : preference == ThemePreference.dark;
  ThemeColors get colors => isDark ? darkColors : lightColors;
}

class ThemeNotifier extends Notifier<ThemeState> {
  @override
  ThemeState build() {
    final saved = Storage.getJSONSync<String>(StorageKeys.theme, 'system');
    final pref = ThemePreference.values.firstWhere((p) => p.name == saved, orElse: () => ThemePreference.system);
    final system = SchedulerBinding.instance.platformDispatcher.platformBrightness;
    final observer = _BrightnessObserver(() {
      state = ThemeState(state.preference, SchedulerBinding.instance.platformDispatcher.platformBrightness);
    });
    WidgetsBinding.instance.addObserver(observer);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(observer));
    return ThemeState(pref, system);
  }

  void setPreference(ThemePreference p) {
    state = ThemeState(p, state.system);
    Storage.setJSON(StorageKeys.theme, p.name);
  }
}

class _BrightnessObserver extends WidgetsBindingObserver {
  final VoidCallback onChange;
  _BrightnessObserver(this.onChange);
  @override
  void didChangePlatformBrightness() => onChange();
}

final themeProvider = NotifierProvider<ThemeNotifier, ThemeState>(ThemeNotifier.new);

/// Convenience: `final c = ref.watch(colorsProvider);`
final colorsProvider = Provider<ThemeColors>((ref) => ref.watch(themeProvider).colors);
final isDarkProvider = Provider<bool>((ref) => ref.watch(themeProvider).isDark);

/// System bar icons follow the app's theme, not the phone's: dark icons on the light theme, light icons on the
/// dark one, including when the user picks a theme that differs from the system setting. The status bar is
/// transparent (the header draws under it); Android 15+ enforces edge-to-edge and ignores the bar colours, older
/// versions paint the navigation bar in the card colour.
SystemUiOverlayStyle systemOverlayFor(ThemeColors c, bool isDark) => SystemUiOverlayStyle(
      statusBarColor: const Color(0x00000000),
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: c.card,
      systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    );

/// Material theme derived from our palette, so stock widgets (dialogs, pickers, text fields) match.
ThemeData buildMaterialTheme(ThemeColors c, bool isDark, {bool liteMotion = false}) {
  final scheme = ColorScheme(
    brightness: isDark ? Brightness.dark : Brightness.light,
    primary: c.primary,
    onPrimary: c.primaryForeground,
    secondary: c.accent,
    onSecondary: Colors.white,
    error: c.destructive,
    onError: Colors.white,
    surface: c.card,
    onSurface: c.foreground,
    surfaceContainerHighest: c.muted,
    onSurfaceVariant: c.mutedForeground,
    outline: c.border,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.background,
    canvasColor: c.card,
    cardColor: c.card,
    dividerColor: c.border,
    // InkSparkle is a fragment shader per splash; lite phones get the plain ripple.
    splashFactory: liteMotion ? InkRipple.splashFactory : InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: c.card,
      foregroundColor: c.foreground,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(color: c.foreground, fontWeight: FontWeight.w700, fontSize: 17),
      iconTheme: IconThemeData(color: c.foreground),
      systemOverlayStyle: systemOverlayFor(c, isDark),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: c.card, surfaceTintColor: Colors.transparent),
    dialogTheme: DialogThemeData(backgroundColor: c.card, surfaceTintColor: Colors.transparent),
    snackBarTheme: SnackBarThemeData(backgroundColor: c.surfaceElevated, contentTextStyle: TextStyle(color: c.foreground)),
    textTheme: Typography.material2021(platform: TargetPlatform.android).black.apply(bodyColor: c.foreground, displayColor: c.foreground),
    // Android: the SDK's predictive-back builder — the page follows the back gesture on Android 14+ (the manifest
    // opts in with enableOnBackInvokedCallback) and uses the Android 16 fade-forwards transition for pushes and
    // button pops. lite: fade-upwards, one opacity + one translate for 300 ms (no gesture tracking, no scrim).
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      TargetPlatform.android: liteMotion ? const FadeUpwardsPageTransitionsBuilder() : PredictiveBackPageTransitionsBuilder(fallbackColor: c.background),
      TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
    }),
  );
}
