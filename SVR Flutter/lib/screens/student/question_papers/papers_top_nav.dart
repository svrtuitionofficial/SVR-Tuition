import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

enum PapersTab { questionPapers, testPapers }

/// Top row shared by Test Papers / Question Papers: back "nav pill" + segmented switcher between the two screens.
class PapersTopNav extends ConsumerWidget {
  final PapersTab active;
  final String backLabel;
  final VoidCallback onBack;
  const PapersTopNav({super.key, required this.active, this.backLabel = 'Papers Hub', required this.onBack});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);

    Widget item({required bool isActive, required IconData icon, required String label, required Color tint, required Color border, VoidCallback? onTap}) {
      final child = Container(
        padding: EdgeInsets.symmetric(horizontal: isActive ? 10 : 9, vertical: 5),
        decoration: isActive
            ? BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: border), boxShadow: shadows ? Shadows.card : null)
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Icon(icon, size: 13, color: isActive ? tint : c.mutedForeground),
            Flexible(child: AppText(label, fontSize: 11, fontWeight: isActive ? FontWeight.w800 : FontWeight.w600, color: isActive ? tint : c.mutedForeground, maxLines: 1)),
          ],
        ),
      );
      return isActive ? child : Tap(onTap: onTap, semanticsLabel: label, child: child);
    }

    final qpActive = active == PapersTab.questionPapers;
    // Back pill + segmented switcher do not fit one 320 dp line: the switcher wraps underneath.
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.xs),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [
          Tap(
            onTap: onBack,
            semanticsLabel: backLabel,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(Radii.xl),
                border: Border.all(color: isDark ? c.cardBorder : Palette.slate[200]!),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(LucideIcons.arrowLeft, size: 14, color: c.foreground),
                  Flexible(child: AppText(backLabel, fontSize: 12, fontWeight: FontWeight.w800, color: c.foreground, maxLines: 1)),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
              borderRadius: BorderRadius.circular(Radii.xl),
              border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                item(
                  isActive: qpActive,
                  icon: LucideIcons.folderOpen,
                  label: 'Question Papers',
                  tint: Palette.blue[isDark ? 400 : 600]!,
                  border: isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!,
                  onTap: () => context.pushReplacement('/student/question-papers'),
                ),
                item(
                  isActive: !qpActive,
                  icon: LucideIcons.layers,
                  label: 'Test Papers',
                  tint: Palette.purple[isDark ? 400 : 600]!,
                  border: isDark ? const Color.fromRGBO(147, 51, 234, 0.3) : Palette.purple[200]!,
                  onTap: () => context.pushReplacement('/student/test-papers'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
