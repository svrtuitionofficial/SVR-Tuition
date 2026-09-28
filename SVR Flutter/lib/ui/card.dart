import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../lib/device_profile.dart';
import '../theme/theme.dart';
import 'text.dart';

class AppCard extends ConsumerWidget {
  final Widget child;
  final bool padded;
  final EdgeInsets? padding;
  final EdgeInsets? margin;
  final Color? color;
  final Color? borderColor;
  final BorderRadius? radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const AppCard({
    super.key,
    required this.child,
    this.padded = true,
    this.padding,
    this.margin,
    this.color,
    this.borderColor,
    this.radius,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final r = radius ?? BorderRadius.circular(Radii.xl);
    final inner = Padding(padding: padding ?? (padded ? const EdgeInsets.all(Spacing.lg) : EdgeInsets.zero), child: child);
    // Own layer: a card in a scrolling column composites instead of repainting; the 1px border keeps hierarchy without shadows.
    return Container(
      margin: margin,
      decoration: BoxDecoration(borderRadius: r, boxShadow: shadows ? Shadows.card : null),
      child: RepaintBoundary(
        child: Material(
          color: color ?? c.card,
          shape: RoundedRectangleBorder(borderRadius: r, side: BorderSide(color: borderColor ?? c.cardBorder)),
          clipBehavior: Clip.antiAlias,
          child: onTap == null && onLongPress == null
              ? inner
              : InkWell(onTap: onTap, onLongPress: onLongPress, highlightColor: c.muted.withValues(alpha: 0.5), child: inner),
        ),
      ),
    );
  }
}

class CardHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? right;
  const CardHeader({super.key, required this.title, this.subtitle, this.right});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Spacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.md,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(title, variant: TextVariant.heading),
                  if (subtitle != null)
                    Padding(padding: const EdgeInsets.only(top: 2), child: AppText(subtitle!, variant: TextVariant.caption, tone: TextTone.muted)),
                ],
              ),
            ),
            ?right,
          ],
        ),
      );
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? right;
  final EdgeInsets? margin;
  const SectionHeader({super.key, required this.title, this.subtitle, this.right, this.margin});

  @override
  Widget build(BuildContext context) => Padding(
        padding: margin ?? const EdgeInsets.symmetric(vertical: Spacing.sm),
        child: Row(
          spacing: Spacing.md,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(title, variant: TextVariant.subheading),
                  if (subtitle != null) AppText(subtitle!, variant: TextVariant.caption, tone: TextTone.muted),
                ],
              ),
            ),
            ?right,
          ],
        ),
      );
}

/// Hairline divider (RN `Divider`).
class AppDivider extends ConsumerWidget {
  final EdgeInsets? margin;
  const AppDivider({super.key, this.margin});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
        height: 1 / MediaQuery.devicePixelRatioOf(context),
        margin: margin ?? const EdgeInsets.symmetric(vertical: Spacing.md),
        color: ref.watch(colorsProvider).border,
      );
}

/// RN `Row`: horizontal, vertically centred, gap sm.
class RowLine extends StatelessWidget {
  final List<Widget> children;
  final double gap;
  final MainAxisAlignment mainAxisAlignment;
  final CrossAxisAlignment crossAxisAlignment;
  final MainAxisSize mainAxisSize;
  const RowLine({
    super.key,
    required this.children,
    this.gap = Spacing.sm,
    this.mainAxisAlignment = MainAxisAlignment.start,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.mainAxisSize = MainAxisSize.max,
  });

  @override
  Widget build(BuildContext context) => Row(
        spacing: gap,
        mainAxisAlignment: mainAxisAlignment,
        crossAxisAlignment: crossAxisAlignment,
        mainAxisSize: mainAxisSize,
        children: children,
      );
}

/// Label/value line used in detail lists. [value] is a String/num (rendered as label text) or a Widget.
class KeyValue extends StatelessWidget {
  final String label;
  final dynamic value;
  final TextTone? valueTone;
  const KeyValue({super.key, required this.label, required this.value, this.valueTone});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: Spacing.md,
          children: [
            Expanded(flex: 5, child: AppText(label, variant: TextVariant.caption, tone: TextTone.muted)),
            if (value is Widget)
              // Bounded: a wide badge on a 320 dp phone at 1.6x text scales to fit instead of overflowing the row.
              Flexible(flex: 7, child: Align(alignment: AlignmentDirectional.centerEnd, child: value as Widget))
            else
              Expanded(
                flex: 7,
                child: AppText('$value', variant: TextVariant.label, tone: valueTone ?? TextTone.defaultTone, textAlign: TextAlign.right),
              ),
          ],
        ),
      );
}
