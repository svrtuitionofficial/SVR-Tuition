import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../learning/dashboard_cards.dart' show useStudentInsights;
import '../learning/insights_model.dart';
import '../learning/learning_data.dart';
import '../learning/learning_logic.dart';
import '../learning/learning_widgets.dart';
import '../parent/components/student_selector.dart';
import '../parent/hooks/use_linked_students.dart';

/// S5 Progress Insights — /student/insights (self) and /parent/insights (linked child picker).
/// Redesigned from scratch with production-grade executive visual hierarchy,
/// custom cubic spline area trend charts, capsule habit visualizers, and responsive benchmarks.
class InsightsScreen extends HookConsumerWidget {
  const InsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(roleProvider);
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Progress Insights'),
      body: role == UserRole.parent ? const _ParentInsights() : _InsightsBody(studentId: ref.watch(userIdProvider)),
    );
  }
}

class _ParentInsights extends HookConsumerWidget {
  const _ParentInsights();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ls = useLinkedStudents(ref);
    if (ls.loading && ls.students.isEmpty) {
      return const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 4));
    }
    if (ls.error != null && ls.students.isEmpty) {
      return Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(error: ls.error, onRetry: ls.refetch));
    }
    if (ls.students.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: EmptyState(
          title: 'No children linked',
          description: 'Ask the centre to link your child to your account.',
          icon: Icon(LucideIcons.users, size: 28, color: c.mutedForeground),
        ),
      );
    }
    return _InsightsBody(
      studentId: ls.selectedId,
      header: StudentSelector(students: ls.students, value: ls.selectedId, onChange: ls.select),
      onRefreshExtra: ls.refresh,
    );
  }
}

class _InsightsBody extends HookConsumerWidget {
  final String? studentId;
  final Widget? header;
  final Future<void> Function()? onRefreshExtra;
  const _InsightsBody({required this.studentId, this.header, this.onRefreshExtra});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = useStudentInsights(studentId);
    final raw = data.data;
    final insights = useMemoized(
      () => raw == null || raw['student_id'] != studentId ? null : buildInsights(raw, todayIST()),
      [raw, studentId],
    );

    Widget body() {
      if (data.error != null && insights == null) {
        return isMissingSchema(data.error)
            ? SetupNeededState(migration: kLearningMigration, feature: 'Progress Insights', onRetry: data.refetch)
            : ErrorState(error: data.error, onRetry: data.refetch);
      }
      if (insights == null) {
        return const Column(
          spacing: Spacing.md,
          children: [SkeletonCard(lines: 4), SkeletonCard(lines: 5), SkeletonCard(lines: 3)],
        );
      }
      return InsightsView(insights: insights);
    }

    return AppScreen(
      onRefresh: () async {
        await Future.wait([data.refresh(), ?onRefreshExtra?.call()]);
      },
      refreshing: data.refreshing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [?header, body()],
      ),
    );
  }
}

String _pct(double v) => '${v.round()}%';

class InsightsView extends ConsumerWidget {
  final Insights insights;
  const InsightsView({super.key, required this.insights});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final d = insights;

    if (d.isEmpty) {
      return Container(
        margin: const EdgeInsets.only(top: Spacing.xl),
        padding: const EdgeInsets.all(Spacing.xl),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.xxl),
          border: Border.all(color: c.cardBorder),
        ),
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: c.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(LucideIcons.chartLine, size: 28, color: c.primary),
            ),
            const SizedBox(height: Spacing.md),
            const AppText('No progress data yet', variant: TextVariant.heading),
            const SizedBox(height: Spacing.xs),
            AppText(
              'Comprehensive analytics, score forecasts and habit trends will appear after the first marked tests, homework and attendance records.',
              variant: TextVariant.body,
              tone: TextTone.muted,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.lg,
      children: [
        // 1. Executive Performance Hero Card
        if (d.exams.isNotEmpty)
          RepaintBoundary(child: _ExecutiveHeroCard(insights: d, isDark: isDark)),

        // 2. Action Plan (What to do next)
        if (d.tips.isNotEmpty)
          RepaintBoundary(child: _ActionPlanCard(tips: d.tips)),

        // 3. Score Trajectory & Benchmark Chart
        if (d.exams.length >= 2)
          RepaintBoundary(child: _ScoreTrendCard(exams: d.exams)),

        // 4. Class Benchmark & Standing
        if (d.last != null)
          RepaintBoundary(child: _ClassStandingCard(insights: d)),

        // 5. Academic Habits (Attendance & Homework)
        if (d.attendance.isNotEmpty || d.hwDue > 0)
          RepaintBoundary(child: _HabitsCard(insights: d)),

        // 6. Chapter Mastery & Focus Areas
        if (d.mastery.isNotEmpty)
          RepaintBoundary(child: _ChapterMasteryCard(insights: d)),

        // 7. Syllabus Coverage
        for (final cov in d.coverage)
          if (cov.summary.total > 0)
            RepaintBoundary(
              child: SyllabusCoverageCard(
                key: ValueKey(cov.batchId),
                title: 'Syllabus · ${cov.name}',
                summary: cov.summary,
                footer: cov.next.isEmpty
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(top: Spacing.xs),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(LucideIcons.compass, size: 13, color: c.mutedForeground),
                            const SizedBox(width: 6),
                            Expanded(
                              child: AppText(
                                'Upcoming: ${cov.next.join(' · ')}',
                                variant: TextVariant.small,
                                tone: TextTone.muted,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),

        // 8. Recent Tests Log
        if (d.exams.isNotEmpty)
          RepaintBoundary(child: _RecentTestsCard(exams: d.exams)),
      ],
    );
  }
}

// =====================================================================================================================
// 1. EXECUTIVE PERFORMANCE HERO CARD
// =====================================================================================================================

class _ExecutiveHeroCard extends ConsumerWidget {
  final Insights insights;
  final bool isDark;
  const _ExecutiveHeroCard({required this.insights, required this.isDark});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = insights;
    final p = d.prediction;
    final recentAvg = d.recentAverage ?? 0;
    final trendUp = p != null && p.samples >= 2 && p.slope >= 1;
    final trendDown = p != null && p.samples >= 2 && p.slope <= -1;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xff090f1d), Color(0xff0f172a), Color(0xff162036)]
              : const [Color(0xff0b1329), Color(0xff0f172a), Color(0xff1e293b)],
        ),
        borderRadius: BorderRadius.circular(Radii.xxl),
        border: Border.all(
          color: isDark ? const Color(0xff1e293b) : const Color(0xff2d3b55),
          width: 1.2,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33090f1d),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.xxl),
        child: Stack(
          children: [
            // Ambient specular highlight
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                height: 1.5,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Color(0x6638bdf8), Color(0x33818cf8), Colors.transparent],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Spacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.lg,
                children: [
                  // Eyebrow row with trend pill
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    spacing: Spacing.sm,
                    runSpacing: Spacing.xs,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Color(0xff38bdf8),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'ACADEMIC PERFORMANCE',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: Color(0xff94a3b8),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (p != null && p.samples >= 2)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                          decoration: BoxDecoration(
                            color: trendUp
                                ? const Color(0x2610b981)
                                : trendDown
                                    ? const Color(0x26f43f5e)
                                    : const Color(0x2694a3b8),
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(
                              color: trendUp
                                  ? const Color(0x4d10b981)
                                  : trendDown
                                      ? const Color(0x4df43f5e)
                                      : const Color(0x3394a3b8),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                trendUp
                                    ? LucideIcons.trendingUp
                                    : trendDown
                                        ? LucideIcons.trendingDown
                                        : LucideIcons.minus,
                                size: 12.5,
                                color: trendUp
                                    ? const Color(0xff34d399)
                                    : trendDown
                                        ? const Color(0xfffb7185)
                                        : const Color(0xffcbd5e1),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                trendUp
                                    ? '+${p.slope.round()} pts / test'
                                    : trendDown
                                        ? '${p.slope.round()} pts / test'
                                        : 'Steady pace',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: trendUp
                                      ? const Color(0xff6ee7b7)
                                      : trendDown
                                          ? const Color(0xfffda4af)
                                          : const Color(0xffe2e8f0),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),

                  // Core Score display & Gauge Ring
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _pct(recentAvg),
                                style: const TextStyle(
                                  fontSize: 44,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -1.5,
                                  color: Color(0xffffffff),
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Recent Average Score',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xffe2e8f0),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Evaluated over last ${d.exams.length < 5 ? d.exams.length : 5} test${d.exams.length == 1 ? '' : 's'}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: Color(0xff94a3b8),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: Spacing.md),
                      _RadialScoreGauge(score: recentAvg),
                    ],
                  ),

                  // Forecast & Board estimate cards
                  if (p != null) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _ForecastPod(
                            icon: LucideIcons.target,
                            iconColor: const Color(0xff38bdf8),
                            title: 'Next test (predicted)',
                            range: p.next,
                          ),
                        ),
                        const SizedBox(width: Spacing.sm),
                        Expanded(
                          child: _ForecastPod(
                            icon: LucideIcons.graduationCap,
                            iconColor: const Color(0xffa78bfa),
                            title: 'Board-level estimate',
                            range: p.level,
                          ),
                        ),
                      ],
                    ),

                    // Reliability info badge
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0x261e293b),
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(color: const Color(0x33334155)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(
                            p.confidence.startsWith('High')
                                ? LucideIcons.shieldCheck
                                : LucideIcons.info,
                            size: 13,
                            color: const Color(0xff94a3b8),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${p.confidence} · based on trend of last ${p.samples} test${p.samples == 1 ? '' : 's'}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xffcbd5e1),
                                fontWeight: FontWeight.w400,
                                height: 1.3,
                              ),
                              maxLines: 2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RadialScoreGauge extends StatelessWidget {
  final double score;
  const _RadialScoreGauge({required this.score});

  @override
  Widget build(BuildContext context) {
    final pct = (score / 100).clamp(0.0, 1.0);
    return SizedBox(
      width: 76,
      height: 76,
      child: Stack(
        alignment: Alignment.center,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              size: const Size(76, 76),
              painter: _ScoreArcPainter(pct: pct),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                pct >= 0.75
                    ? LucideIcons.award
                    : pct >= 0.50
                        ? LucideIcons.star
                        : LucideIcons.compass,
                size: 20,
                color: pct >= 0.75
                    ? const Color(0xff34d399)
                    : pct >= 0.50
                        ? const Color(0xff38bdf8)
                        : const Color(0xfff59e0b),
              ),
              const SizedBox(height: 2),
              Text(
                '${(pct * 100).round()}%',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: Color(0xfff8fafc),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScoreArcPainter extends CustomPainter {
  final double pct;
  const _ScoreArcPainter({required this.pct});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - 8) / 2;
    const startAngle = -math.pi / 2;
    final sweepAngle = 2 * math.pi * pct;

    final trackPaint = Paint()
      ..color = const Color(0x33334155)
      ..strokeWidth = 6.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final progressPaint = Paint()
      ..shader = const SweepGradient(
        colors: [Color(0xff38bdf8), Color(0xff818cf8), Color(0xff34d399)],
        stops: [0.0, 0.6, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius))
      ..strokeWidth = 6.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    if (pct > 0.01) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScoreArcPainter old) => old.pct != pct;
}

class _ForecastPod extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final ScoreRange range;
  const _ForecastPod({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.range,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: const Color(0x1a1e293b),
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: const Color(0x3338bdf8).withValues(alpha: 0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: iconColor),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xff94a3b8),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${range.low.round()}–${range.high.round()}%',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: Color(0xfff8fafc),
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          // Small visual range gauge
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.full),
            child: Container(
              height: 4,
              color: const Color(0x33334155),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: (range.high / 100).clamp(0.05, 1.0),
                child: Container(
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(Radii.full),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =====================================================================================================================
// 2. ACTION PLAN (WHAT TO DO NEXT)
// =====================================================================================================================

class _ActionPlanCard extends ConsumerWidget {
  final List<String> tips;
  const _ActionPlanCard({required this.tips});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(
            title: 'What to do next',
            subtitle: 'Recommended focus areas to boost upcoming performance',
            right: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: c.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(Radii.full),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.sparkles, size: 13, color: c.primary),
                  const SizedBox(width: 5),
                  AppText(
                    '${tips.length} Actions',
                    variant: TextVariant.small,
                    color: c.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ],
              ),
            ),
          ),
          for (var i = 0; i < tips.length; i++) ...[
            () {
              final tip = tips[i];
              final isAttendance = tip.toLowerCase().contains('attendance');
              final isScore = tip.toLowerCase().contains('score') ||
                  tip.toLowerCase().contains('point') ||
                  tip.toLowerCase().contains('exam') ||
                  tip.toLowerCase().contains('paper');
              final isHw = tip.toLowerCase().contains('homework');

              final icon = isAttendance
                  ? LucideIcons.calendarClock
                  : isScore
                      ? LucideIcons.target
                      : isHw
                          ? LucideIcons.bookOpenCheck
                          : LucideIcons.lightbulb;

              final badgeLabel = isAttendance
                  ? 'ATTENDANCE PRIORITY'
                  : isScore
                      ? 'SCORE VELOCITY'
                      : isHw
                          ? 'ASSIGNMENTS'
                          : 'STRATEGY';

              final accentColor = isAttendance
                  ? Palette.amber[600]!
                  : isScore
                      ? Palette.rose[600]!
                      : isHw
                          ? Palette.indigo[600]!
                          : c.primary;

              return Container(
                padding: const EdgeInsets.all(Spacing.md),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(Radii.lg),
                  border: Border.all(color: accentColor.withValues(alpha: 0.16)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(Radii.md),
                      ),
                      child: Icon(icon, size: 18, color: accentColor),
                    ),
                    const SizedBox(width: Spacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(Radii.sm),
                            ),
                            child: Text(
                              badgeLabel,
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                                color: accentColor,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          AppText(
                            tip,
                            variant: TextVariant.body,
                            style: const TextStyle(height: 1.4, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }(),
          ],
        ],
      ),
    );
  }
}

// =====================================================================================================================
// 3. SCORE TRAJECTORY & BENCHMARK CHART
// =====================================================================================================================

class _ScoreTrendCard extends ConsumerWidget {
  final List<InsightExam> exams;
  const _ScoreTrendCard({required this.exams});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final last = exams.last;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(
            title: 'Score trend',
            subtitle: 'Percentage in each test vs class average',
            right: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(Radii.full),
                border: Border.all(color: c.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Latest: ${_pct(last.pct)}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: c.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Semantics(
            label: 'Score trend over ${exams.length} exams, latest ${_pct(last.pct)}',
            child: RepaintBoundary(
              child: SizedBox(
                height: 195,
                width: double.infinity,
                child: CustomPaint(
                  painter: _ModernTrendPainter(
                    exams: exams,
                    primaryColor: c.primary,
                    avgColor: c.mutedForeground,
                    gridColor: c.border.withValues(alpha: 0.6),
                    labelColor: c.mutedForeground,
                    cardColor: c.card,
                  ),
                ),
              ),
            ),
          ),
          Wrap(
            spacing: Spacing.lg,
            runSpacing: 6,
            children: [
              _LegendItem(
                color: c.primary,
                label: 'Student Score',
                isLine: true,
              ),
              _LegendItem(
                color: c.mutedForeground,
                label: 'Class Average',
                isDashed: true,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;
  final bool isLine;
  final bool isDashed;
  const _LegendItem({
    required this.color,
    required this.label,
    this.isLine = false,
    this.isDashed = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isDashed)
          Container(
            width: 18,
            height: 2.5,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(Radii.full),
            ),
          )
        else
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
              Container(
                width: 10,
                height: 2.5,
                color: color,
              ),
            ],
          ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
        ),
      ],
    );
  }
}

class _ModernTrendPainter extends CustomPainter {
  final List<InsightExam> exams;
  final Color primaryColor;
  final Color avgColor;
  final Color gridColor;
  final Color labelColor;
  final Color cardColor;

  _ModernTrendPainter({
    required this.exams,
    required this.primaryColor,
    required this.avgColor,
    required this.gridColor,
    required this.labelColor,
    required this.cardColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const left = 32.0;
    const right = 16.0;
    const top = 18.0;
    const bottom = 30.0;

    final w = size.width - left - right;
    final h = size.height - top - bottom;
    final n = exams.length;

    // Y Grid lines (0, 50, 100)
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final v in const [0, 50, 100]) {
      final y = top + h * (1 - v / 100);
      canvas.drawLine(Offset(left, y), Offset(size.width - right, y), gridPaint);

      tp.text = TextSpan(
        text: '$v',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: labelColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      tp.layout();
      tp.paint(canvas, Offset(left - tp.width - 6, y - tp.height / 2));
    }

    if (n == 0) return;

    double x(int i) => n == 1 ? left + w / 2 : left + w * i / (n - 1);
    double y(double val) => top + h * (1 - val.clamp(0, 100) / 100);

    final scorePts = [for (var i = 0; i < n; i++) Offset(x(i), y(exams[i].pct))];
    final avgPts = [for (var i = 0; i < n; i++) Offset(x(i), y(exams[i].avgPct))];

    // 1. Draw class average line (dashed)
    final avgLinePaint = Paint()
      ..color = avgColor.withValues(alpha: 0.8)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < avgPts.length - 1; i++) {
      _drawDashedLine(canvas, avgPts[i], avgPts[i + 1], avgLinePaint);
    }

    // 2. Gradient area under student score curve
    final areaPath = Path()..moveTo(scorePts.first.dx, top + h);
    areaPath.lineTo(scorePts.first.dx, scorePts.first.dy);

    for (var i = 0; i < scorePts.length - 1; i++) {
      final p0 = scorePts[i];
      final p1 = scorePts[i + 1];
      final cx = (p0.dx + p1.dx) / 2;
      areaPath.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }
    areaPath.lineTo(scorePts.last.dx, top + h);
    areaPath.close();

    final areaPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          primaryColor.withValues(alpha: 0.28),
          primaryColor.withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(left, top, w, h))
      ..style = PaintingStyle.fill;

    canvas.drawPath(areaPath, areaPaint);

    // 3. Smooth cubic stroke for student score
    final linePath = Path()..moveTo(scorePts.first.dx, scorePts.first.dy);
    for (var i = 0; i < scorePts.length - 1; i++) {
      final p0 = scorePts[i];
      final p1 = scorePts[i + 1];
      final cx = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }

    final linePaint = Paint()
      ..color = primaryColor
      ..strokeWidth = 2.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(linePath, linePaint);

    // 4. Data points & X labels
    final fillDot = Paint()..color = cardColor;
    final strokeDot = Paint()
      ..color = primaryColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;

    for (var i = 0; i < n; i++) {
      final pt = scorePts[i];
      // Outer halo on latest
      if (i == n - 1) {
        final glow = Paint()..color = primaryColor.withValues(alpha: 0.2);
        canvas.drawCircle(pt, 8, glow);
      }
      canvas.drawCircle(pt, 4.0, fillDot);
      canvas.drawCircle(pt, 4.0, strokeDot);

      // X-axis label (date)
      final dateText = shortDate(exams[i].date);
      tp.text = TextSpan(
        text: dateText,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: i == n - 1 ? primaryColor : labelColor,
        ),
      );
      tp.layout();
      tp.paint(canvas, Offset(pt.dx - tp.width / 2, top + h + 8));
    }
    tp.dispose();
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint p) {
    const dash = 4.0;
    const gap = 4.0;
    final d = (b - a).distance;
    if (d == 0) return;
    final dir = (b - a) / d;
    for (var t = 0.0; t < d; t += dash + gap) {
      canvas.drawLine(a + dir * t, a + dir * math.min(t + dash, d), p);
    }
  }

  @override
  bool shouldRepaint(covariant _ModernTrendPainter old) =>
      old.exams != exams || old.primaryColor != primaryColor || old.avgColor != avgColor;
}

// =====================================================================================================================
// 4. CLASS STANDING & BENCHMARK
// =====================================================================================================================

class _ClassStandingCard extends ConsumerWidget {
  final Insights insights;
  const _ClassStandingCard({required this.insights});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final d = insights;
    final last = d.last;
    if (last == null) return const SizedBox.shrink();

    final isFirst = last.rank == 1;
    final diffToAvg = (last.pct - last.avgPct).round();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(
            title: 'Standing in class',
            subtitle: '${last.name} · ${shortDate(last.date)}',
            right: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
              decoration: BoxDecoration(
                color: isFirst
                    ? Palette.amber[500]!.withValues(alpha: 0.12)
                    : c.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(Radii.full),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isFirst ? LucideIcons.trophy : LucideIcons.award,
                    size: 13,
                    color: isFirst ? Palette.amber[600] : c.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Rank #${last.rank} of ${last.classSize}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isFirst ? Palette.amber[600] : c.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Triplet stat grid
          StatGrid(
            children: [
              StatTile(
                label: 'Rank',
                value: '#${last.rank}',
                sub: 'of ${last.classSize} in class',
                icon: Icon(LucideIcons.medal, size: 18, color: Palette.amber[600]),
                color: Palette.amber[600],
              ),
              StatTile(
                label: 'Gap to topper',
                value: last.topPct - last.pct <= 0.5 ? 'Topper' : '−${(last.topPct - last.pct).round()} pts',
                sub: 'Top score ${_pct(last.topPct)}',
                icon: Icon(LucideIcons.crown, size: 18, color: Palette.violet[600]),
                color: Palette.violet[600],
              ),
              StatTile(
                label: 'vs class average',
                value: '${diffToAvg >= 0 ? '+' : ''}$diffToAvg pts',
                sub: 'Class avg ${_pct(last.avgPct)}',
                icon: Icon(LucideIcons.users, size: 18, color: c.primary),
                color: diffToAvg >= 0 ? Palette.emerald[600] : Palette.rose[600],
              ),
            ],
          ),

          // Recent rank trajectory progression
          if (d.exams.length >= 2) ...[
            const SizedBox(height: Spacing.xs),
            const AppText('Rank in recent tests', variant: TextVariant.label),
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                for (final e in d.exams.reversed.take(6).toList().reversed)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: e.rank == 1
                          ? Palette.amber[500]!.withValues(alpha: 0.1)
                          : e.rank <= 3
                              ? Palette.emerald[500]!.withValues(alpha: 0.1)
                              : c.surface,
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(
                        color: e.rank == 1
                            ? Palette.amber[500]!.withValues(alpha: 0.3)
                            : e.rank <= 3
                                ? Palette.emerald[500]!.withValues(alpha: 0.3)
                                : c.border,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '#${e.rank}/${e.classSize}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: e.rank == 1
                                ? Palette.amber[600]
                                : e.rank <= 3
                                    ? Palette.emerald[600]
                                    : c.foreground,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          shortDate(e.date),
                          style: TextStyle(fontSize: 9.5, color: c.mutedForeground),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// =====================================================================================================================
// 5. ACADEMIC HABITS & ATTENDANCE
// =====================================================================================================================

class _HabitsCard extends ConsumerWidget {
  final Insights insights;
  const _HabitsCard({required this.insights});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final d = insights;
    final latestAtt = d.attendance.isNotEmpty ? d.attendance.last.pct : null;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(
            title: 'Habits',
            subtitle: 'Attendance consistency & assignment submissions',
            right: latestAtt != null
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: latestAtt >= 75
                          ? Palette.emerald[500]!.withValues(alpha: 0.12)
                          : Palette.rose[500]!.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                    child: Text(
                      '${latestAtt.round()}% this month',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: latestAtt >= 75 ? Palette.emerald[600] : Palette.rose[600],
                      ),
                    ),
                  )
                : null,
          ),

          if (d.attendance.isNotEmpty) _AttendanceCapsuleChart(months: d.attendance),

          if (d.hwDue > 0) ...[
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(Radii.lg),
                border: Border.all(color: c.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  Row(
                    children: [
                      Icon(LucideIcons.bookOpenCheck, size: 16, color: c.primary),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: AppText('Homework on time (90 days)', variant: TextVariant.label),
                      ),
                      AppText(
                        _pct(d.hwOnTimeRate ?? 0),
                        variant: TextVariant.label,
                        color: (d.hwOnTimeRate ?? 0) >= 70 ? Palette.emerald[600] : Palette.amber[600],
                      ),
                    ],
                  ),
                  LearningProgressBar(
                    value: (d.hwOnTimeRate ?? 0) / 100,
                    color: (d.hwOnTimeRate ?? 0) >= 70 ? Palette.emerald[500] : Palette.amber[500],
                    height: 8,
                  ),
                  Wrap(
                    spacing: Spacing.md,
                    runSpacing: 4,
                    children: [
                      _StatChip(label: '${d.hwOnTime} on time', color: Palette.emerald[600]!),
                      if (d.hwLate > 0) _StatChip(label: '${d.hwLate} late', color: Palette.amber[600]!),
                      if (d.hwMissed > 0) _StatChip(label: '${d.hwMissed} missed', color: Palette.rose[600]!),
                      Text('of ${d.hwDue} assigned', style: TextStyle(fontSize: 11, color: c.mutedForeground)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final Color color;
  const _StatChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
        ),
      ],
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

class _AttendanceCapsuleChart extends ConsumerWidget {
  final List<({String month, double pct, int total})> months;
  const _AttendanceCapsuleChart({required this.months});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        const AppText('Attendance by month', variant: TextVariant.label),
        SizedBox(
          height: 120,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final m in months)
                Semantics(
                  label: '${m.month}: ${m.pct.round()}% of ${m.total} classes',
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        '${m.pct.round()}%',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: m.pct >= 75
                              ? Palette.emerald[600]
                              : m.pct >= 60
                                  ? Palette.amber[600]
                                  : Palette.rose[600],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Expanded(
                        child: Container(
                          width: 32,
                          decoration: BoxDecoration(
                            color: c.muted.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(Radii.md),
                          ),
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            heightFactor: (m.pct / 100).clamp(0.06, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: m.pct >= 75
                                      ? [Palette.emerald[400]!, Palette.emerald[600]!]
                                      : m.pct >= 60
                                          ? [Palette.amber[400]!, Palette.amber[600]!]
                                          : [Palette.rose[400]!, Palette.rose[600]!],
                                ),
                                borderRadius: BorderRadius.circular(Radii.md),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _months[(int.tryParse(m.month.length >= 7 ? m.month.substring(5, 7) : '') ?? 1).clamp(1, 12) - 1],
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: c.foreground,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// =====================================================================================================================
// 6. CHAPTER MASTERY & FOCUS AREAS
// =====================================================================================================================

class _ChapterMasteryCard extends ConsumerWidget {
  final Insights insights;
  const _ChapterMasteryCard({required this.insights});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = insights;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          const CardHeader(
            title: 'Chapters',
            subtitle: 'Topic understanding from tagged tests, quizzes and mocks',
          ),
          if (d.weak.isNotEmpty) ...[
            Row(
              children: [
                Icon(LucideIcons.alertCircle, size: 14, color: Palette.rose[600]),
                const SizedBox(width: 5),
                AppText('Needs work', variant: TextVariant.label, color: Palette.rose[600]),
              ],
            ),
            for (final m in d.weak.take(4))
              _ModernMasteryRow(title: m.title, pct: m.pct),
          ],
          if (d.strong.isNotEmpty) ...[
            const SizedBox(height: Spacing.xs),
            Row(
              children: [
                Icon(LucideIcons.checkCircle2, size: 14, color: Palette.emerald[600]),
                const SizedBox(width: 5),
                AppText('Strengths', variant: TextVariant.label, color: Palette.emerald[600]),
              ],
            ),
            for (final m in d.strong.take(4))
              _ModernMasteryRow(title: m.title, pct: m.pct),
          ],
          if (d.weak.isEmpty && d.strong.isEmpty) ...[
            for (final m in d.mastery.take(5))
              _ModernMasteryRow(title: m.title, pct: m.pct),
          ],
        ],
      ),
    );
  }
}

class _ModernMasteryRow extends ConsumerWidget {
  final String title;
  final double pct;
  const _ModernMasteryRow({required this.title, required this.pct});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = masteryColor(pct) ?? Palette.emerald[500]!;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: AppText(
                  title,
                  variant: TextVariant.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(Radii.sm),
                ),
                child: Text(
                  '${pct.round()}%',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          LearningProgressBar(value: pct / 100, color: color, height: 6),
        ],
      ),
    );
  }
}

// =====================================================================================================================
// 7. RECENT TESTS PERFORMANCE LOG
// =====================================================================================================================

class _RecentTestsCard extends ConsumerWidget {
  final List<InsightExam> exams;
  const _RecentTestsCard({required this.exams});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          CardHeader(
            title: 'Recent tests',
            subtitle: 'Detailed history of completed evaluations',
            right: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(Radii.full),
                border: Border.all(color: c.border),
              ),
              child: Text(
                '${exams.length} Tests',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: c.mutedForeground,
                ),
              ),
            ),
          ),
          for (final e in exams.reversed.take(8)) ...[
            Container(
              key: ValueKey(e.id),
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: Spacing.sm),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.5), width: 0.8)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: e.pct >= 60
                          ? Palette.emerald[500]!.withValues(alpha: 0.12)
                          : e.pct >= 40
                              ? Palette.amber[500]!.withValues(alpha: 0.12)
                              : Palette.rose[500]!.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(Radii.md),
                    ),
                    child: Icon(
                      e.pct >= 90
                          ? LucideIcons.award
                          : e.pct >= 60
                              ? LucideIcons.fileCheck
                              : LucideIcons.fileText,
                      size: 18,
                      color: e.pct >= 60
                          ? Palette.emerald[600]
                          : e.pct >= 40
                              ? Palette.amber[600]
                              : Palette.rose[600],
                    ),
                  ),
                  const SizedBox(width: Spacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        AppText(
                          e.name,
                          variant: TextVariant.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Wrap(
                          spacing: 6,
                          children: [
                            Text(
                              shortDate(e.date),
                              style: TextStyle(fontSize: 11, color: c.mutedForeground),
                            ),
                            Text('·', style: TextStyle(fontSize: 11, color: c.mutedForeground)),
                            Text(
                              '${fmtNum(e.score)}/${fmtNum(e.total)} marks',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.foreground),
                            ),
                            Text('·', style: TextStyle(fontSize: 11, color: c.mutedForeground)),
                            Text(
                              'Rank #${e.rank}/${e.classSize}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: e.rank == 1 ? Palette.amber[600] : c.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                    decoration: BoxDecoration(
                      color: e.pct >= 60
                          ? Palette.emerald[500]!.withValues(alpha: 0.12)
                          : e.pct >= 40
                              ? Palette.amber[500]!.withValues(alpha: 0.12)
                              : Palette.rose[500]!.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                    child: Text(
                      _pct(e.pct),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: e.pct >= 60
                            ? Palette.emerald[600]
                            : e.pct >= 40
                                ? Palette.amber[600]
                                : Palette.rose[600],
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
