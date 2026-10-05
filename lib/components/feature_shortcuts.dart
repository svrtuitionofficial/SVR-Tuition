import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../lib/haptics.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';

typedef FeatureShortcut = ({String label, String sub, IconData icon, Color color, String path});

/// Horizontal strip of feature cards on a dashboard (wraps into a grid on wide windows).
class FeatureShortcuts extends ConsumerWidget {
  final String title;
  final List<FeatureShortcut> items;
  const FeatureShortcuts({super.key, required this.title, required this.items});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    Widget card(FeatureShortcut f) => Tap(
          onTap: () {
            haptics.lightClick();
            context.push(f.path);
          },
          child: Container(
            width: 148,
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: f.color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Radii.md)),
                  child: Icon(f.icon, size: 18, color: f.color),
                ),
                AppText(f.label, variant: TextVariant.label, maxLines: 1),
                AppText(f.sub, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
              ],
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        AppText(title, variant: TextVariant.heading),
        LayoutBuilder(
          builder: (_, box) => box.maxWidth >= 640
              ? Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [for (final f in items) card(f)])
              : SizedBox(
                  // Icon + padding fixed; the three text lines grow with the user's text size.
                  height: 70 + 62 * MediaQuery.textScalerOf(context).scale(14) / 14,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(width: Spacing.sm),
                    itemBuilder: (_, i) => card(items[i]),
                  ),
                ),
        ),
      ],
    );
  }
}
