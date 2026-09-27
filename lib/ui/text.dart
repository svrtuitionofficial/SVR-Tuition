import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../theme/theme.dart';

enum TextVariant { display, title, heading, subheading, body, label, caption, small }

enum TextTone { defaultTone, muted, primary, destructive, success, warning, inverse }

/// Honour the system font size (Android allows up to 200%) but stop before fixed-height rows/chips break.
const double kMaxFontScale = 1.6;

class _Variant {
  final double size, lineHeight, letterSpacing;
  final FontWeight weight;
  const _Variant(this.size, this.weight, this.lineHeight, [this.letterSpacing = 0]);
}

const _variants = {
  TextVariant.display: _Variant(FontSizes.xxxl, FontWeight.w800, 36, -0.5),
  TextVariant.title: _Variant(FontSizes.xxl, FontWeight.w700, 30, -0.3),
  TextVariant.heading: _Variant(FontSizes.lg, FontWeight.w700, 24),
  TextVariant.subheading: _Variant(FontSizes.md, FontWeight.w600, 22),
  TextVariant.body: _Variant(FontSizes.md, FontWeight.w400, 22),
  TextVariant.label: _Variant(FontSizes.sm, FontWeight.w600, 20),
  TextVariant.caption: _Variant(FontSizes.sm, FontWeight.w400, 20),
  TextVariant.small: _Variant(FontSizes.xs, FontWeight.w500, 16),
};

Color toneColor(TextTone tone, ThemeColors c) => switch (tone) {
      TextTone.muted => c.mutedForeground,
      TextTone.primary => c.primary,
      TextTone.destructive => c.destructive,
      TextTone.success => c.success,
      TextTone.warning => c.warning,
      TextTone.inverse => Palette.white,
      TextTone.defaultTone => c.foreground,
    };

/// Variant style for use in RichText / TextSpan. `height` is a ratio, so a caller overriding fontSize keeps
/// the variant's line-box ratio (RN Text does the same to avoid clipping under font scaling).
TextStyle textStyleFor(TextVariant variant, ThemeColors c, [TextTone tone = TextTone.defaultTone]) => _styles.putIfAbsent((variant, tone, c), () {
      final v = _variants[variant]!;
      return TextStyle(
        fontSize: v.size,
        fontWeight: v.weight,
        letterSpacing: v.letterSpacing,
        height: v.lineHeight / v.size,
        leadingDistribution: TextLeadingDistribution.even,
        color: toneColor(tone, c),
      );
    });

// Every AppText in every list row allocated its TextStyle per build. ThemeColors is one of two palette
// singletons, so this is bounded at variants × tones × 2.
final _styles = <(TextVariant, TextTone, ThemeColors), TextStyle>{};

class AppText extends ConsumerWidget {
  final String text;
  final TextVariant variant;
  final TextTone tone;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final Color? color;
  final FontWeight? fontWeight;
  final double? fontSize;

  const AppText(
    this.text, {
    super.key,
    this.variant = TextVariant.body,
    this.tone = TextTone.defaultTone,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.color,
    this.fontWeight,
    this.fontSize,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    var s = textStyleFor(variant, c, tone);
    if (color != null || fontWeight != null || fontSize != null) {
      s = s.copyWith(color: color, fontWeight: fontWeight, fontSize: fontSize);
    }
    if (style != null) s = s.merge(style);
    // No per-text MediaQuery.withClampedTextScaling: it depends on the whole MediaQuery, so every AppText
    // rebuilt on each frame of the keyboard animation. The app root clamps the entire tree once (app.dart).
    return Text(
      text,
      style: s,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow ?? (maxLines != null ? TextOverflow.ellipsis : null),
    );
  }
}
