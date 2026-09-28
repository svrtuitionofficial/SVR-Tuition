import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/achievements.dart';
import '../../lib/badges.dart';
import '../../lib/date_utils.dart';
import '../../lib/leaderboard.dart';
import '../../lib/student_streak.dart';
import '../../models/profile.dart' show UserRole;
import '../../theme/theme.dart';
import '../../ui/ui.dart';

({IconData icon, Color color}) badgeLook(BadgeKind k) => switch (k) {
      BadgeKind.batchTopper => (icon: LucideIcons.crown, color: Palette.amber[500]!),
      BadgeKind.top3 => (icon: LucideIcons.medal, color: Palette.orange[500]!),
      BadgeKind.quizChampion => (icon: LucideIcons.trophy, color: Palette.violet[500]!),
      BadgeKind.perfectScore => (icon: LucideIcons.star, color: Palette.emerald[500]!),
      BadgeKind.mostImproved => (icon: LucideIcons.trendingUp, color: Palette.blue[500]!),
      BadgeKind.attendanceStar => (icon: LucideIcons.calendarCheck, color: Palette.cyan[600]!),
      BadgeKind.homeworkStreak => (icon: LucideIcons.flame, color: Palette.rose[500]!),
      BadgeKind.studyStreak7 => (icon: LucideIcons.zap, color: Palette.orange[500]!),
      BadgeKind.studyStreak30 => (icon: LucideIcons.rocket, color: Palette.violet[600]!),
      BadgeKind.weeklyGoal => (icon: LucideIcons.target, color: Palette.teal[600]!),
    };

/// Earned badges as wrapping pills (icon, title, one-line detail). Static: no animation, no shadow.
class BadgeChips extends StatelessWidget {
  final List<EarnedBadge> badges;
  const BadgeChips({super.key, required this.badges});

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [for (final b in badges) BadgeChip(badge: b)],
      );
}

class BadgeChip extends StatelessWidget {
  final EarnedBadge badge;
  const BadgeChip({super.key, required this.badge});

  @override
  Widget build(BuildContext context) {
    final look = badgeLook(badge.kind);
    return Semantics(
      container: true,
      label: '${badge.title} badge: ${badge.detail}',
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: kTouchTarget),
          padding: const EdgeInsets.fromLTRB(6, 6, Spacing.md, 6),
          decoration: BoxDecoration(
            color: look.color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(Radii.full),
            border: Border.all(color: look.color.withValues(alpha: 0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Spacing.sm,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: look.color.withValues(alpha: 0.18), shape: BoxShape.circle),
                child: Icon(look.icon, size: 16, color: look.color),
              ),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(badge.title, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    AppText(badge.detail, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

List<StudentBoard> _decodeBoards(Object? j) => [
      for (final e in (j as List?) ?? const [])
        StudentBoard((e as Map)['batch'] as String? ?? 'Batch', Board.fromJson(Map<String, dynamic>.from(e['board'] as Map))),
    ];

/// Progress-screen badges: this month's leaderboard badges across the student's batches plus attendance and
/// homework-streak badges from data the screen already loaded. Before the leaderboard migration runs only the
/// attendance / homework badges can appear; a failed board fetch degrades the same way.
/// Study-streak badges ride on the dashboard's cached streak read (same cache key); the weekly-goal badge only
/// for the student themself (the goal lives on their phone). A student's newly earned badges are reported to
/// linked parents once each (lib/lib/achievements.dart).
class StudentBadgesSection extends HookConsumerWidget {
  final String studentId;
  /// Current on-time homework streak; null while loading.
  final int? homeworkStreak;
  /// `attendance.select('date, status')` rows; null while loading.
  final List<Map<String, dynamic>>? attendance;
  const StudentBadgesSection({super.key, required this.studentId, this.homeworkStreak, this.attendance});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(roleProvider);
    final today = getTodayIST();
    final boards = useAsyncData<List<StudentBoard>>(
      () => fetchStudentBoards(studentId, today),
      cacheKey: 'badge-boards:$studentId:${today.substring(0, 7)}',
      keys: [studentId, today.substring(0, 7)],
      enabled: studentId.isNotEmpty,
      encode: (v) => [for (final b in v) {'batch': b.batchName, 'board': b.board.toJson()}],
      decode: _decodeBoards,
    );
    final activeDays = useAsyncData<List<String>>(
      () => fetchActiveDays(studentId, today),
      cacheKey: studyStreakCacheKey(studentId),
      keys: [studentId, today],
      enabled: studentId.isNotEmpty,
      decode: (j) => (j as List).whereType<String>().toList(),
    );
    final self = role == UserRole.student;
    final streak = useMemoized(
      () => activeDays.data == null ? null : computeStreak(activeDays.data!, today, weeklyGoal: self ? readWeeklyGoal(studentId) : defaultWeeklyGoal),
      [activeDays.data, studentId, today, self],
    );
    final badges = useMemoized(
      () => computeBadges(
        studentId: studentId,
        boards: [for (final b in boards.data ?? const <StudentBoard>[]) (batch: b.batchName, board: b.board)],
        attendance: attendance == null ? null : monthAttendance(attendance!, today),
        homeworkStreak: homeworkStreak ?? 0,
        studyStreak: streak?.current ?? 0,
        week: self && streak != null ? (active: streak.weekActive, goal: streak.weeklyGoal) : null,
      ),
      [boards.data, attendance, homeworkStreak, studentId, today, streak, self],
    );
    useEffect(() {
      if (self && badges.isNotEmpty) reportAchievements(studentId, badges: badges, todayIso: today);
      return null;
    }, [badges, self]);
    final path = switch (role) {
      UserRole.student => '/student/leaderboard',
      UserRole.parent => '/parent/leaderboard?studentId=$studentId',
      _ => null,
    };
    final c = ref.watch(colorsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        SectionHeader(
          title: 'Badges',
          subtitle: 'Earned this month',
          right: path == null
              ? null
              : AppButton(
                  title: 'Leaderboard',
                  variant: ButtonVariant.ghost,
                  size: ButtonSize.sm,
                  icon: Icon(LucideIcons.trophy, size: 16, color: c.primary),
                  onPressed: () => context.push(path),
                ),
        ),
        if (badges.isNotEmpty)
          BadgeChips(badges: badges)
        else if (boards.loading)
          const SkeletonCard(lines: 1)
        else
          AppCard(
            child: AppText(
              'No badges yet this month. Top a test, ace a quiz, attend every class or hand in $homeworkStreakForBadge homework on time in a row to earn one.',
              variant: TextVariant.caption,
              tone: TextTone.muted,
            ),
          ),
      ],
    );
  }
}
