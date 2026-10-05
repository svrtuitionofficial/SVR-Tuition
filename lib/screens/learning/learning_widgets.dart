import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/date_utils.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'learning_logic.dart';

/// Today as a UTC calendar day in IST (what planned dates are compared against).
DateTime todayIST() => parseDay(getTodayIST())!;

String shortDate(String? day) => day == null || day.isEmpty ? '' : formatDisplayDateIST(day, 'd MMM');

class LearningProgressBar extends ConsumerWidget {
  final double value; // 0..1
  final Color? color;
  final double height;
  const LearningProgressBar({super.key, required this.value, this.color, this.height = 8});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final v = value.isNaN ? 0.0 : value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.full),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: c.muted),
            FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: v, child: ColoredBox(color: color ?? c.primary)),
          ],
        ),
      ),
    );
  }
}

/// Status badge for one chapter (covered / behind / overdue / in progress / upcoming / not planned).
AppBadge chapterBadge(SyllabusChapter ch, DateTime today) {
  switch (chapterState(ch, today)) {
    case ChapterState.covered:
      return AppBadge(label: 'Covered ${shortDate(ch.coveredAt)}', tone: BadgeTone.success);
    case ChapterState.coveredLate:
      return AppBadge(label: 'Covered late · ${shortDate(ch.coveredAt)}', tone: BadgeTone.success);
    case ChapterState.behind:
      return AppBadge(label: 'Behind · ${daysLate(ch, today)}d', tone: BadgeTone.warning);
    case ChapterState.overdue:
      return AppBadge(label: 'Overdue · ${daysLate(ch, today)}d', tone: BadgeTone.destructive);
    case ChapterState.inProgress:
      return AppBadge(label: ch.plannedEnd == null ? 'In progress' : 'Due ${shortDate(ch.plannedEnd)}', tone: BadgeTone.info);
    case ChapterState.upcoming:
      return AppBadge(label: 'Starts ${shortDate(ch.plannedStart ?? ch.plannedEnd)}', tone: BadgeTone.neutral);
    case ChapterState.unplanned:
      return const AppBadge(label: 'Not planned', tone: BadgeTone.neutral);
  }
}

Color coverageColor(SyllabusSummary s) =>
    s.overdue > 0 ? Palette.rose[500]! : s.behind > 0 ? Palette.amber[500]! : Palette.emerald[500]!;

/// Batch coverage: name, % bar, covered/total and behind badges. Used by the overview and Insights.
class SyllabusCoverageCard extends ConsumerWidget {
  final String title;
  final String? subtitle;
  final SyllabusSummary summary;
  final VoidCallback? onTap;
  final Widget? footer;
  const SyllabusCoverageCard({super.key, required this.title, this.subtitle, required this.summary, this.onTap, this.footer});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = summary;
    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(title, variant: TextVariant.subheading, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (subtitle != null) AppText(subtitle!, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              AppText('${s.percent}%', variant: TextVariant.heading, color: s.total == 0 ? c.mutedForeground : coverageColor(s)),
              if (onTap != null) Icon(LucideIcons.chevronRight, size: 18, color: c.mutedForeground),
            ],
          ),
          LearningProgressBar(value: s.total == 0 ? 0 : s.covered / s.total, color: coverageColor(s)),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              AppBadge(label: s.total == 0 ? 'No chapters yet' : '${s.covered}/${s.total} covered', tone: BadgeTone.neutral),
              if (s.overdue > 0) AppBadge(label: '${s.overdue} overdue', tone: BadgeTone.destructive),
              if (s.behind - s.overdue > 0) AppBadge(label: '${s.behind - s.overdue} behind', tone: BadgeTone.warning),
              if (s.total > 0 && s.behind == 0) const AppBadge(label: 'On schedule', tone: BadgeTone.success),
            ],
          ),
          ?footer,
        ],
      ),
    );
  }
}

/// "Weak / strong chapter" row with a coloured % bar.
class MasteryBarRow extends ConsumerWidget {
  final String title;
  final double pct;
  const MasteryBarRow({super.key, required this.title, required this.pct});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText(title, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
              AppText('${pct.round()}%', variant: TextVariant.label, color: masteryColor(pct)),
            ],
          ),
          LearningProgressBar(value: pct / 100, color: masteryColor(pct), height: 6),
        ],
      );
}

/// Small coloured square + label for legends.
class LegendDot extends ConsumerWidget {
  final Color color;
  final String label;
  final bool outlined;
  const LegendDot({super.key, required this.color, required this.label, this.outlined = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: outlined ? null : color, border: Border.all(color: outlined ? color : c.border), borderRadius: BorderRadius.circular(3)),
        ),
        Flexible(child: AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}
