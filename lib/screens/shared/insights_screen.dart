import 'package:flutter/material.dart';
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
import '../learning/trend_chart.dart';
import '../parent/components/student_selector.dart';
import '../parent/hooks/use_linked_students.dart';

/// S5 Progress Insights — /student/insights (self) and /parent/insights (linked child picker).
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
    if (ls.loading && ls.students.isEmpty) return const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 4));
    if (ls.error != null && ls.students.isEmpty) return Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(error: ls.error, onRetry: ls.refetch));
    if (ls.students.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: EmptyState(title: 'No children linked', description: 'Ask the centre to link your child to your account.', icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground)),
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
    final insights = raw == null || raw['student_id'] != studentId ? null : buildInsights(raw, todayIST());

    Widget body() {
      if (data.error != null && insights == null) {
        return isMissingSchema(data.error)
            ? SetupNeededState(migration: kLearningMigration, feature: 'Progress Insights', onRetry: data.refetch)
            : ErrorState(error: data.error, onRetry: data.refetch);
      }
      if (insights == null) return const Column(spacing: Spacing.md, children: [SkeletonCard(lines: 4), SkeletonCard(lines: 5), SkeletonCard(lines: 3)]);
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
    final d = insights;
    if (d.isEmpty) {
      return EmptyState(
        title: 'No progress data yet',
        description: 'Insights appear after the first marked test, attendance and homework.',
        icon: Icon(LucideIcons.chartLine, size: 26, color: c.mutedForeground),
      );
    }
    final p = d.prediction;
    final last = d.last;
    final trendUp = p != null && p.samples >= 2 && p.slope >= 1;
    final trendDown = p != null && p.samples >= 2 && p.slope <= -1;

    final isDark = ref.watch(isDarkProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // ---- Headline: recent level + trend + prediction
        if (d.exams.isNotEmpty)
          Reveal(
            delay: 40,
            child: Container(
              padding: const EdgeInsets.all(Spacing.lg),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? const [Color(0xff090d16), Color(0xff0f172a)]
                      : const [Color(0xff0f172a), Color(0xff1e293b)],
                ),
                borderRadius: BorderRadius.circular(Radii.xl),
                border: Border.all(
                  color: isDark ? const Color(0xff1e293b) : const Color(0xff334155),
                  width: 1,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x330f172a),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'RECENT AVERAGE',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                                color: Color(0xff94a3b8),
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _pct(d.recentAverage ?? 0),
                                style: const TextStyle(
                                  fontSize: 40,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -1.2,
                                  color: Color(0xfff8fafc),
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Last ${d.exams.length < 5 ? d.exams.length : 5} test${d.exams.length == 1 ? '' : 's'}',
                              style: const TextStyle(fontSize: 11.5, color: Color(0xff94a3b8), fontWeight: FontWeight.w500),
                            ),
                          ],
                        ),
                      ),
                      if (p != null && p.samples >= 2)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: trendUp
                                ? const Color(0xff062319)
                                : trendDown
                                    ? const Color(0xff2d1519)
                                    : const Color(0xff1e293b),
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(
                              color: trendUp
                                  ? const Color(0xff064e3b)
                                  : trendDown
                                      ? const Color(0xff4c1d24)
                                      : const Color(0xff334155),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                trendUp ? LucideIcons.trendingUp : trendDown ? LucideIcons.trendingDown : LucideIcons.minus,
                                size: 13,
                                color: trendUp ? const Color(0xff34d399) : trendDown ? const Color(0xfff43f5e) : const Color(0xff94a3b8),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                trendUp ? '+${p.slope.round()} / test' : trendDown ? '${p.slope.round()} / test' : 'Steady',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: trendUp ? const Color(0xff6ee7b7) : trendDown ? const Color(0xfffda4af) : const Color(0xffcbd5e1),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  if (p != null)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _Prediction(label: 'Next test (predicted)', range: p.next, isDark: true)),
                        const SizedBox(width: Spacing.sm),
                        Expanded(child: _Prediction(label: 'Board-level estimate', range: p.level, isDark: true)),
                      ],
                    ),
                  if (p != null)
                    Container(
                      padding: const EdgeInsets.only(top: Spacing.xs),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0xff1e293b), width: 1)),
                      ),
                      child: Row(
                        children: [
                          const Icon(LucideIcons.info, size: 12, color: Color(0xff64748b)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${p.confidence} · based on the trend of the last ${p.samples} test${p.samples == 1 ? '' : 's'}',
                              style: const TextStyle(fontSize: 11, color: Color(0xff94a3b8), fontWeight: FontWeight.w400),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),

        // ---- What to do next
        Reveal(
          delay: 80,
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                CardHeader(
                  title: 'What to do next',
                  right: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: c.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.sparkles, size: 12, color: c.primary),
                        const SizedBox(width: 4),
                        AppText('${d.tips.length} Actions', variant: TextVariant.caption, color: c.primary, fontWeight: FontWeight.w700),
                      ],
                    ),
                  ),
                ),
                for (var i = 0; i < d.tips.length; i++) ...[
                  () {
                    final tip = d.tips[i];
                    final isAttendance = tip.toLowerCase().contains('attendance');
                    final isScore = tip.toLowerCase().contains('score') || tip.toLowerCase().contains('point') || tip.toLowerCase().contains('exam') || tip.toLowerCase().contains('paper');
                    final isHw = tip.toLowerCase().contains('homework');
                    final icon = isAttendance
                        ? LucideIcons.calendarClock
                        : isScore
                            ? LucideIcons.target
                            : isHw
                                ? LucideIcons.bookOpenCheck
                                : LucideIcons.lightbulb;
                    final iconColor = isAttendance
                        ? Palette.amber[600]!
                        : isScore
                            ? Palette.rose[600]!
                            : isHw
                                ? Palette.indigo[600]!
                                : c.primary;
                    final iconBg = iconColor.withValues(alpha: 0.12);

                    return Container(
                      padding: const EdgeInsets.all(Spacing.md),
                      decoration: BoxDecoration(
                        color: c.muted.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(Radii.lg),
                        border: Border.all(color: c.border.withValues(alpha: 0.6)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
                            child: Icon(icon, size: 16, color: iconColor),
                          ),
                          const SizedBox(width: Spacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: iconColor.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(Radii.sm),
                                  ),
                                  child: Text(
                                    'ACTION ${i + 1}',
                                    style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: iconColor),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                AppText(tip, variant: TextVariant.body, style: const TextStyle(height: 1.35)),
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
          ),
        ),

        // ---- Trend chart
        if (d.exams.length >= 2)
          Reveal(
            delay: 120,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  const CardHeader(title: 'Score trend', subtitle: 'Percentage in each test vs class average'),
                  TrendChart(series: [
                    TrendSeries([for (final e in d.exams) e.avgPct], c.mutedForeground, dashed: true),
                    TrendSeries([for (final e in d.exams) e.pct], c.primary),
                  ]),
                  Wrap(spacing: Spacing.md, runSpacing: 4, children: [LegendDot(color: c.primary, label: 'Score'), LegendDot(color: c.mutedForeground, label: 'Class average', outlined: true)]),
                ],
              ),
            ),
          ),

        // ---- Standing in class
        if (last != null)
          Reveal(
            delay: 160,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  CardHeader(title: 'Standing in class', subtitle: '${last.name} · ${shortDate(last.date)}'),
                  StatGrid(children: [
                    StatTile(label: 'Rank', value: '#${last.rank}', sub: 'of ${last.classSize}', icon: Icon(LucideIcons.medal, size: 18, color: Palette.amber[600]), color: Palette.amber[600]),
                    StatTile(
                      label: 'Gap to topper',
                      value: last.topPct - last.pct <= 0.5 ? 'Topper' : '−${(last.topPct - last.pct).round()} pts',
                      sub: 'Top score ${_pct(last.topPct)}',
                      icon: Icon(LucideIcons.crown, size: 18, color: Palette.violet[600]),
                      color: Palette.violet[600],
                    ),
                    StatTile(
                      label: 'vs class average',
                      value: '${last.pct - last.avgPct >= 0 ? '+' : '−'}${(last.pct - last.avgPct).abs().round()} pts',
                      sub: 'Average ${_pct(last.avgPct)}',
                      icon: Icon(LucideIcons.users, size: 18, color: c.primary),
                    ),
                  ]),
                  if (d.exams.length >= 2) ...[
                    const AppText('Rank in recent tests', variant: TextVariant.label),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final e in d.exams.reversed.take(8).toList().reversed)
                          AppBadge(label: '#${e.rank}/${e.classSize}', tone: e.rank <= 3 ? BadgeTone.success : e.rank * 2 <= e.classSize ? BadgeTone.info : BadgeTone.neutral),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

        // ---- Strengths & weak chapters
        if (d.mastery.isNotEmpty)
          Reveal(
            delay: 200,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  const CardHeader(title: 'Chapters', subtitle: 'From tagged tests, quizzes and mock tests'),
                  if (d.weak.isNotEmpty) ...[
                    AppText('Needs work', variant: TextVariant.label, color: Palette.rose[600]),
                    for (final m in d.weak.take(4)) MasteryBarRow(title: m.title, pct: m.pct),
                  ],
                  if (d.strong.isNotEmpty) ...[
                    AppText('Strengths', variant: TextVariant.label, color: Palette.emerald[600]),
                    for (final m in d.strong.take(4)) MasteryBarRow(title: m.title, pct: m.pct),
                  ],
                  if (d.weak.isEmpty && d.strong.isEmpty) ...[
                    for (final m in d.mastery.take(5)) MasteryBarRow(title: m.title, pct: m.pct),
                  ],
                ],
              ),
            ),
          ),

        // ---- Attendance + homework
        if (d.attendance.isNotEmpty || d.hwDue > 0)
          Reveal(
            delay: 240,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  const CardHeader(title: 'Habits'),
                  if (d.attendance.isNotEmpty) _AttendanceBars(months: d.attendance),
                  if (d.hwDue > 0)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 6,
                      children: [
                        Row(
                          spacing: Spacing.sm,
                          children: [
                            const Expanded(child: AppText('Homework on time (90 days)', variant: TextVariant.label)),
                            AppText(_pct(d.hwOnTimeRate!), variant: TextVariant.label, color: d.hwOnTimeRate! >= 70 ? Palette.emerald[600] : Palette.amber[600]),
                          ],
                        ),
                        LearningProgressBar(value: d.hwOnTimeRate! / 100, color: d.hwOnTimeRate! >= 70 ? Palette.emerald[500] : Palette.amber[500]),
                        AppText('${d.hwOnTime} on time · ${d.hwLate} late · ${d.hwMissed} not submitted, of ${d.hwDue}', variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                ],
              ),
            ),
          ),

        // ---- Syllabus coverage
        for (final cov in d.coverage)
          if (cov.summary.total > 0)
            Reveal(
              delay: 260,
              child: SyllabusCoverageCard(
                key: ValueKey(cov.batchId),
                title: 'Syllabus · ${cov.name}',
                summary: cov.summary,
                footer: cov.next.isEmpty ? null : AppText('Coming up: ${cov.next.join(' · ')}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ),

        // ---- Recent tests
        if (d.exams.isNotEmpty)
          Reveal(
            delay: 280,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.xs,
                children: [
                  const CardHeader(title: 'Recent tests'),
                  for (final e in d.exams.reversed.take(8))
                    Padding(
                      key: ValueKey(e.id),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 2,
                              children: [
                                AppText(e.name, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                                AppText('${shortDate(e.date)} · ${fmtNum(e.score)}/${fmtNum(e.total)} · rank ${e.rank}/${e.classSize}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                          AppText(_pct(e.pct), variant: TextVariant.subheading, color: e.pct >= 60 ? Palette.emerald[600] : e.pct >= 40 ? Palette.amber[600] : Palette.rose[600]),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Prediction extends ConsumerWidget {
  final String label;
  final ScoreRange range;
  final bool isDark;
  const _Prediction({required this.label, required this.range, this.isDark = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xff1e293b).withValues(alpha: 0.6) : c.surface,
        border: Border.all(color: isDark ? const Color(0xff334155) : c.border),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          AppText(label, variant: TextVariant.caption, color: isDark ? const Color(0xff94a3b8) : c.mutedForeground, maxLines: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${range.low.round()}–${range.high.round()}%',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: isDark ? Colors.white : c.foreground,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

class _AttendanceBars extends ConsumerWidget {
  final List<({String month, double pct, int total})> months;
  const _AttendanceBars({required this.months});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final latest = months.last.pct;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Row(
          spacing: Spacing.sm,
          children: [
            const Expanded(child: AppText('Attendance by month', variant: TextVariant.label)),
            AppText('${latest.round()}% this month', variant: TextVariant.label, color: latest >= 75 ? Palette.emerald[600] : Palette.rose[600]),
          ],
        ),
        SizedBox(
          height: 96,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: Spacing.sm,
            children: [
              for (final m in months)
                Expanded(
                  child: Semantics(
                    label: '${m.month}: ${m.pct.round()}% of ${m.total} classes',
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 4,
                      children: [
                        Flexible(
                          child: FractionallySizedBox(
                            heightFactor: (m.pct / 100).clamp(0.04, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                color: m.pct >= 75 ? Palette.emerald[500] : m.pct >= 60 ? Palette.amber[500] : Palette.rose[500],
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                        Text(
                          _months[(int.tryParse(m.month.length >= 7 ? m.month.substring(5, 7) : '') ?? 1).clamp(1, 12) - 1],
                          style: TextStyle(fontSize: 10, color: c.mutedForeground),
                          maxLines: 1,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
