import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../components/badges/badge_chips.dart';
import '../../../lib/badges.dart';
import '../../../lib/student_streak.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

/// Body of the dashboard's study-streak card: current / best streak, this week vs the weekly goal (3–7, stepper),
/// streak badges, and what to do next when there is no streak yet. [streak] null = still loading (fixed-height
/// placeholder, so nothing below jumps).
class StudyStreakBody extends ConsumerWidget {
  final StudyStreak? streak;
  final ValueChanged<int> onGoalChanged;
  const StudyStreakBody({super.key, required this.streak, required this.onGoalChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final s = streak;
    if (s == null) return const Column(spacing: Spacing.sm, children: [Skeleton(height: 52), Skeleton(height: 12), Skeleton(height: 40)]);
    final flame = Palette.orange[isDark ? 400 : 500]!;
    final badges = computeBadges(studentId: '', studyStreak: s.current, week: (active: s.weekActive, goal: s.weeklyGoal));
    final hint = s.current == 0
        ? 'Start a streak today: hand in homework, submit a test paper, take a quiz or attend class.'
        : !s.activeToday
        ? 'Do one thing today to keep your ${s.current}-day streak going.'
        : s.goalMet
        ? 'Weekly goal met. Keep the streak alive!'
        : '${s.weeklyGoal - s.weekActive} more active day${s.weeklyGoal - s.weekActive == 1 ? '' : 's'} to hit this week\'s goal.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Row(
          spacing: Spacing.md,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: flame.withValues(alpha: isDark ? 0.2 : 0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: flame.withValues(alpha: 0.3)),
              ),
              child: RepaintBoundary(
                child: s.activeToday
                    ? Pulse(child: Icon(LucideIcons.flame, size: 26, color: flame))
                    : Icon(LucideIcons.flame, size: 26, color: s.current > 0 ? flame : c.mutedForeground),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText('${s.current} day${s.current == 1 ? '' : 's'}', fontSize: 24, fontWeight: FontWeight.w900, maxLines: 1),
                  AppText('Current streak · Best ${s.best}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                ],
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Spacing.sm,
              runSpacing: Spacing.xs,
              children: [
                AppText('This week: ${s.weekActive}/${s.weeklyGoal} days', variant: TextVariant.label, fontWeight: FontWeight.w700),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIconButton(
                      icon: Icon(LucideIcons.minus, size: 16, color: c.foreground),
                      accessibilityLabel: 'Lower weekly goal',
                      onPressed: s.weeklyGoal > minWeeklyGoal ? () => onGoalChanged(s.weeklyGoal - 1) : null,
                    ),
                    AppText('Goal ${s.weeklyGoal}', variant: TextVariant.small, fontWeight: FontWeight.w800),
                    AppIconButton(
                      icon: Icon(LucideIcons.plus, size: 16, color: c.foreground),
                      accessibilityLabel: 'Raise weekly goal',
                      onPressed: s.weeklyGoal < maxWeeklyGoal ? () => onGoalChanged(s.weeklyGoal + 1) : null,
                    ),
                  ],
                ),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.full),
              child: LinearProgressIndicator(
                value: (s.weekActive / s.weeklyGoal).clamp(0, 1).toDouble(),
                minHeight: 9,
                backgroundColor: c.muted,
                color: s.goalMet ? Palette.emerald[500] : flame,
              ),
            ),
          ],
        ),
        AppText(hint, variant: TextVariant.caption, tone: TextTone.muted),
        if (badges.isNotEmpty) BadgeChips(badges: badges),
        if (s.current == 0)
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              title: 'Take a practice quiz',
              size: ButtonSize.sm,
              variant: ButtonVariant.outline,
              icon: Icon(LucideIcons.listChecks, size: 14, color: c.primary),
              onPressed: () => context.push('/student/quizzes'),
            ),
          ),
      ],
    );
  }
}
