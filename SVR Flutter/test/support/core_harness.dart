// Shared harness for the core (shell + UI kit) tests: realistic fonts, a fixed device budget and theme, and one
// pump helper that sets window size, text scale, insets, bold text and direction the way a phone would.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:svr_tuition/lib/device_profile.dart';
import 'package:svr_tuition/lib/device_tier.dart';
import 'package:svr_tuition/theme/theme.dart';

/// flutter_test's default font draws every glyph 1 em wide; load the SDK's Roboto so widths are realistic.
Future<void> loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final name in const ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final f = File('${dir.path}/$name');
    if (f.existsSync()) loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

/// No battery plugin, no periodic poll (a pending Timer fails widget tests).
class FixedProfile extends DeviceProfileNotifier {
  final DeviceProfile profile;
  FixedProfile(this.profile);
  @override
  DeviceProfile build() => profile;
}

class FixedTheme extends ThemeNotifier {
  final bool dark;
  FixedTheme(this.dark);
  @override
  ThemeState build() => ThemeState(dark ? ThemePreference.dark : ThemePreference.light, Brightness.light);
}

DeviceProfile profileFor(PerfLevel level, {bool reduceMotion = false}) => switch (level) {
      PerfLevel.ultra => DeviceProfile(tier: DeviceTier.high, ramGb: 12, cores: 8, osVersion: 36, isLowRamDevice: false, isTablet: false, refreshRate: 120, batterySaver: false, reduceMotion: reduceMotion),
      PerfLevel.high => DeviceProfile(tier: DeviceTier.high, ramGb: 6, cores: 8, osVersion: 34, isLowRamDevice: false, isTablet: false, refreshRate: 60, batterySaver: false, reduceMotion: reduceMotion),
      PerfLevel.balanced => DeviceProfile(tier: DeviceTier.mid, ramGb: 4, cores: 8, osVersion: 30, isLowRamDevice: false, isTablet: false, refreshRate: 60, batterySaver: false, reduceMotion: reduceMotion),
      // 2 GB, Android 8, Mali-400 class.
      PerfLevel.lite => DeviceProfile(tier: DeviceTier.low, ramGb: 2, cores: 4, osVersion: 26, isLowRamDevice: true, isTablet: false, refreshRate: 60, batterySaver: false, reduceMotion: reduceMotion),
    };

/// One device/situation: window, text scale, theme, budget, system insets, accessibility switches.
class Device {
  final String name;
  final Size size;
  final double scale;
  final bool dark;
  final PerfLevel level;
  final bool bold;
  final bool rtl;
  final bool reduceMotion;

  /// Status bar / cutout, gesture bar or 3-button bar, and (landscape) a side cutout.
  final EdgeInsets insets;
  const Device(
    this.name,
    this.size, {
    this.scale = 1,
    this.dark = false,
    this.level = PerfLevel.balanced,
    this.bold = false,
    this.rtl = false,
    this.reduceMotion = false,
    this.insets = const EdgeInsets.only(top: 24, bottom: 16),
  });

  @override
  String toString() => '$name ${size.width.toInt()}x${size.height.toInt()} @${scale}x ${dark ? 'dark' : 'light'} ${level.name}${bold ? ' bold' : ''}${rtl ? ' rtl' : ''}';
}

/// The device classes the app ships to, smallest first. 1.6 is the app-wide text-scale clamp.
const kDevices = <Device>[
  Device('small old phone, 3-button nav', Size(320, 568), scale: 1.6, level: PerfLevel.lite, bold: true, insets: EdgeInsets.only(top: 20, bottom: 48)),
  Device('small old phone', Size(320, 568), scale: 1.6, dark: true, level: PerfLevel.lite),
  Device('small phone, small font', Size(320, 568), scale: 0.85, level: PerfLevel.lite),
  Device('budget phone', Size(360, 780), dark: true),
  Device('budget phone', Size(360, 780), scale: 1.3, rtl: true),
  Device('tall flagship, cutout', Size(412, 915), scale: 1.15, level: PerfLevel.ultra, insets: EdgeInsets.only(top: 44, bottom: 24)),
  Device('split screen', Size(600, 400), level: PerfLevel.high, insets: EdgeInsets.only(top: 24)),
  Device('phone half of a split', Size(360, 330), scale: 1.3, insets: EdgeInsets.only(top: 24)),
  Device('tablet', Size(800, 1280), level: PerfLevel.high, dark: true),
  Device('tablet landscape, side cutout', Size(1280, 800), level: PerfLevel.ultra, insets: EdgeInsets.only(top: 24, left: 32, bottom: 16)),
];

void setWindow(WidgetTester tester, Device d) {
  tester.view.physicalSize = d.size;
  tester.view.devicePixelRatio = 1;
  final padding = FakeViewPadding(left: d.insets.left, top: d.insets.top, right: d.insets.right, bottom: d.insets.bottom);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  tester.platformDispatcher.textScaleFactorTestValue = d.scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(boldText: d.bold, disableAnimations: d.reduceMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
}

List<Override> deviceOverrides(Device d) => [
      deviceProfileProvider.overrideWith(() => FixedProfile(profileFor(d.level, reduceMotion: d.reduceMotion))),
      themeProvider.overrideWith(() => FixedTheme(d.dark)),
    ];

/// Themed app shell for [d]; [home] is the whole page (bring your own Scaffold).
Widget appOn(Device d, Widget home, {List<Override> overrides = const []}) => ProviderScope(
      overrides: [...deviceOverrides(d), ...overrides],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildMaterialTheme(ref.watch(colorsProvider), d.dark, liteMotion: d.level == PerfLevel.lite),
          builder: (context, app) => Directionality(textDirection: d.rtl ? TextDirection.rtl : TextDirection.ltr, child: app!),
          home: home,
        ),
      ),
    );

/// Pumps [child] as a screen body on [d]. [scroll] wraps it in a padded scroll view, like `AppScreen`.
Future<void> pumpOn(WidgetTester tester, Device d, Widget child, {List<Override> overrides = const [], bool scroll = true}) async {
  setWindow(tester, d);
  await tester.pumpWidget(appOn(d, Scaffold(body: scroll ? SingleChildScrollView(padding: const EdgeInsets.all(16), child: child) : child), overrides: overrides));
  await tester.pump();
}

/// A label that must be readable in full (buttons, dialog actions): fails when it was ellipsised.
void expectNotTruncated(WidgetTester tester, String text) {
  final found = find.text(text).evaluate();
  expect(found, isNotEmpty, reason: '"$text" is not on screen');
  for (final e in found) {
    final p = e.renderObject;
    if (p is RenderParagraph) expect(p.didExceedMaxLines, isFalse, reason: '"$text" is truncated');
  }
}

/// Box decorations under [root]: what the lite budget must keep free of blurred shadows.
Iterable<BoxDecoration> decorationsUnder(Finder root) sync* {
  final boxes = find.descendant(of: root, matching: find.byWidgetPredicate((w) => w is Container || w is DecoratedBox || w is AnimatedContainer), matchRoot: true);
  for (final e in boxes.evaluate()) {
    final w = e.widget;
    final d = w is Container
        ? w.decoration
        : w is DecoratedBox
            ? w.decoration
            : (w as AnimatedContainer).decoration;
    if (d is BoxDecoration) yield d;
  }
}
