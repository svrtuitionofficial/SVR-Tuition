import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../theme/theme.dart';
import 'motion.dart';
import 'text.dart';

enum BadgeTone { neutral, primary, success, warning, destructive, info, violet, indigo }

({Color bg, Color fg}) badgeColors(BadgeTone tone, bool isDark) {
  if (isDark) {
    return switch (tone) {
      BadgeTone.neutral => (bg: Palette.slate[800]!, fg: Palette.slate[200]!),
      BadgeTone.primary => (bg: const Color.fromRGBO(59, 130, 246, 0.2), fg: Palette.blue[300]!),
      BadgeTone.success => (bg: const Color.fromRGBO(16, 185, 129, 0.2), fg: Palette.emerald[400]!),
      BadgeTone.warning => (bg: const Color.fromRGBO(245, 158, 11, 0.2), fg: Palette.amber[400]!),
      BadgeTone.destructive => (bg: const Color.fromRGBO(244, 63, 94, 0.2), fg: Palette.rose[400]!),
      BadgeTone.info => (bg: const Color.fromRGBO(6, 182, 212, 0.2), fg: Palette.cyan[300]!),
      BadgeTone.violet => (bg: const Color.fromRGBO(139, 92, 246, 0.2), fg: const Color(0xffc4b5fd)),
      BadgeTone.indigo => (bg: const Color.fromRGBO(99, 102, 241, 0.2), fg: Palette.indigo[200]!),
    };
  }
  return switch (tone) {
    BadgeTone.neutral => (bg: Palette.slate[100]!, fg: Palette.slate[700]!),
    BadgeTone.primary => (bg: Palette.blue[50]!, fg: Palette.blue[700]!),
    BadgeTone.success => (bg: Palette.emerald[50]!, fg: Palette.emerald[700]!),
    BadgeTone.warning => (bg: Palette.amber[50]!, fg: Palette.amber[700]!),
    BadgeTone.destructive => (bg: Palette.rose[50]!, fg: Palette.rose[700]!),
    BadgeTone.info => (bg: Palette.cyan[50]!, fg: Palette.cyan[700]!),
    BadgeTone.violet => (bg: Palette.violet[50]!, fg: Palette.violet[600]!),
    BadgeTone.indigo => (bg: Palette.indigo[50]!, fg: Palette.indigo[700]!),
  };
}

class AppBadge extends ConsumerWidget {
  final String label;
  final BadgeTone tone;
  final Widget? icon;
  const AppBadge({super.key, required this.label, this.tone = BadgeTone.neutral, this.icon});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final col = badgeColors(tone, ref.watch(isDarkProvider));
    // alignSelf: flex-start — size to content even inside a stretched Column.
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(color: col.bg, borderRadius: BorderRadius.circular(Radii.full)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            ?icon,
            // Flexible + ellipsis: a long label (a batch name, a suspension reason) must shrink inside a
            // constrained row rather than overflow it.
            Flexible(child: AppText(label, variant: TextVariant.small, color: col.fg, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
    );
  }
}

/// Selectable filter pill (Homework tabs, Results categories).
class AppChip extends ConsumerWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;
  final IconData? icon;
  final bool outline;
  const AppChip({super.key, required this.label, required this.selected, required this.onTap, this.color, this.icon, this.outline = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final active = color ?? c.primary;
    final fg = selected ? Palette.white : outline ? c.foreground : c.mutedForeground;
    return Semantics(
      selected: selected,
      child: Tap(
        onTap: onTap,
        scale: 0.94,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: selected ? active : outline ? c.card : c.muted,
            borderRadius: BorderRadius.circular(Radii.full),
            border: outline ? Border.all(color: selected ? active : c.cardBorder) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 6,
            children: [
              if (icon != null) Icon(icon, size: 16, color: fg),
              AppText(label, variant: outline ? TextVariant.label : TextVariant.small, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}
