import 'dart:math';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../hooks/use_layout.dart';
import '../lib/device_profile.dart';
import '../theme/theme.dart';
import 'text.dart';

/// Dashboard stat tile (icon + value + label).
class StatTile extends ConsumerWidget {
  final String label;
  final Object value;
  final Widget? icon;
  final Color? color;
  final String? sub;
  final VoidCallback? onTap;
  const StatTile({super.key, required this.label, required this.value, this.icon, this.color, this.sub, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final tint = color ?? c.primary;
    final inner = Padding(
      padding: const EdgeInsets.all(Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null)
            Container(
              width: 40,
              height: 40,
              margin: const EdgeInsets.only(bottom: Spacing.sm),
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
              child: Center(child: icon),
            ),
          // adjustsFontSizeToFit
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText('$value', variant: TextVariant.title, maxLines: 1)),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
          if (sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: AppText(sub!, variant: TextVariant.small, color: tint, maxLines: 1)),
        ],
      ),
    );
    return Container(
      constraints: const BoxConstraints(minWidth: 140),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.xl), boxShadow: shadows ? Shadows.card : null),
      child: RepaintBoundary(
        child: Material(
          color: c.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.xl), side: BorderSide(color: c.cardBorder)),
          clipBehavior: Clip.antiAlias,
          child: onTap == null
              ? inner
              : InkWell(onTap: onTap, highlightColor: c.foreground.withValues(alpha: 0.06), splashColor: c.muted, child: inner),
        ),
      ),
    );
  }
}

/// Wrap grid (RN `flexBasis: 46%; flexGrow: 1; minWidth: 140`): columns from `useLayout().tileColumns` (1 on
/// 320 dp phones, 2 on phones, 3-4 on tablets), never narrower than 140 dp. Trailing tiles share their row.
class StatGrid extends StatelessWidget {
  final List<Widget> children;
  final double gap;
  const StatGrid({super.key, required this.children, this.gap = Spacing.md});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final fit = ((w + gap) / (140 + gap)).floor();
          final cols = min(max(1, min(4, fit)), layoutOf(context).tileColumns);
          final n = children.length;
          double widthAt(int i) {
            final inRow = (n - (i - i % cols)).clamp(1, cols);
            return (w - gap * (inRow - 1)) / inRow;
          }

          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [for (var i = 0; i < n; i++) SizedBox(width: widthAt(i), child: children[i])],
          );
        },
      );
}

/// Tappable list row with optional leading icon, trailing chevron.
class ListRow extends ConsumerWidget {
  final String title;
  final String? subtitle;
  final Widget? left;
  final Widget? right;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool? chevron;
  final Widget? badge;
  final EdgeInsets? padding;
  const ListRow({super.key, required this.title, this.subtitle, this.left, this.right, this.onTap, this.onLongPress, this.chevron, this.badge, this.padding});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final showChevron = chevron ?? onTap != null;
    final content = Container(
      constraints: const BoxConstraints(minHeight: kTouchTarget + 12),
      padding: padding ?? const EdgeInsets.all(Spacing.md),
      child: Row(
        spacing: Spacing.md,
        children: [
          if (left != null)
            Container(width: 40, height: 40, decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.md)), child: Center(child: left)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                AppText(title, variant: TextVariant.subheading, maxLines: 2),
                if (subtitle != null) AppText(subtitle!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                if (badge != null) Padding(padding: const EdgeInsets.only(top: 2), child: badge),
              ],
            ),
          ),
          ?right,
          if (showChevron) Icon(LucideIcons.chevronRight, size: 18, color: c.mutedForeground),
        ],
      ),
    );
    return RepaintBoundary(
      child: Material(
        color: c.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg), side: BorderSide(color: c.cardBorder)),
        clipBehavior: Clip.antiAlias,
        child: onTap == null && onLongPress == null
            ? content
            : InkWell(onTap: onTap, onLongPress: onLongPress, highlightColor: c.muted, splashColor: c.muted, child: content),
      ),
    );
  }
}
