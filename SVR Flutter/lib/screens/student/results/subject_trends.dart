/// "By subject" on the student Results screen: per subject, the percentage over the last tests as a sparkline
/// and the change since the previous test. Pure grouping ([subjectTrends]) is tested on its own.
library;

import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'results_data.dart';

/// Points drawn per subject (the newest ones).
const subjectTrendPoints = 8;

class SubjectTrend {
  final String subject;

  /// Percentages, oldest → newest, at most [subjectTrendPoints].
  final List<double> points;

  /// Every graded test of the subject (the sparkline may show fewer).
  final int tests;

  /// Rounded latest − previous percentage; null with a single test.
  final int? delta;
  const SubjectTrend({required this.subject, required this.points, required this.tests, required this.delta});

  double get latest => points.last;
}

/// The subject an evaluation counts under. The index carries `batches.subject` (NOT NULL in the schema) of the
/// exam's / paper's batch; a cache written before that column was read falls back to the batch name, and a
/// row without a batch to "General".
String subjectOf(ResultItem r) {
  for (final v in [r.subject, r.batchName]) {
    final t = v?.trim() ?? '';
    if (t.isNotEmpty) return t;
  }
  return 'General';
}

/// [newestFirst] as the Results index holds it → one trend per subject, the most recently tested subject
/// first. Tests only: tuition / school exams, online quizzes and test papers with a percentage; homework and
/// ungraded rows are left out. Subjects group case-insensitively and keep the first spelling seen.
List<SubjectTrend> subjectTrends(List<ResultItem> newestFirst, {int maxPoints = subjectTrendPoints}) {
  final groups = <String, ({String label, List<double> pcts})>{};
  for (final r in newestFirst) {
    final p = r.percentage;
    if (p == null || r.category == ResultCategory.homework) continue;
    final label = subjectOf(r);
    (groups[label.toLowerCase()] ??= (label: label, pcts: <double>[])).pcts.add(p);
  }
  return [
    for (final g in groups.values)
      SubjectTrend(
        subject: g.label,
        points: g.pcts.take(maxPoints).toList().reversed.toList(),
        tests: g.pcts.length,
        delta: g.pcts.length < 2 ? null : (g.pcts[0] - g.pcts[1]).round(),
      ),
  ];
}

/// Chip copy: "↑ 8% since last test" / "↓ 3% since last test" / "No change" / "First test".
String trendDeltaLabel(int? delta) => switch (delta) {
  null => 'First test',
  0 => 'No change',
  final int d when d > 0 => '↑ $d% since last test',
  final int d => '↓ ${-d}% since last test',
};

/// Section with one card per subject; two columns once there is room (tablets).
class SubjectTrendsSection extends ConsumerWidget {
  final List<SubjectTrend> trends;
  const SubjectTrendsSection({super.key, required this.trends});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (trends.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(
          title: 'By subject',
          subtitle: 'Your last tests in each subject',
          margin: EdgeInsets.only(bottom: Spacing.sm),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final cols = box.maxWidth >= 560 ? 2 : 1;
            final w = (box.maxWidth - (cols - 1) * Spacing.sm) / cols;
            return Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                for (final t in trends)
                  SizedBox(
                    key: ValueKey(t.subject),
                    width: w,
                    child: SubjectTrendCard(trend: t),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class SubjectTrendCard extends ConsumerWidget {
  final SubjectTrend trend;
  const SubjectTrendCard({super.key, required this.trend});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final perf = ref.watch(perfProvider);
    final t = trend;
    final meta = getSubjectMeta(t.subject, isDark);
    final d = t.delta;
    final tone = d == null || d == 0
        ? c.mutedForeground
        : d > 0
        ? Palette.emerald[isDark ? 400 : 600]!
        : Palette.rose[isDark ? 400 : 600]!;
    final latest = t.latest.round();
    final spoken = d == null ? 'first test' : (d == 0 ? 'no change since last test' : '${d > 0 ? 'up' : 'down'} ${d.abs()}% since last test');
    return Semantics(
      container: true,
      label: '${t.subject}: latest $latest%, $spoken, ${t.tests} test${t.tests == 1 ? '' : 's'}',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(Radii.xl),
            border: Border.all(color: isDark ? c.cardBorder : Palette.slate[200]!),
            boxShadow: perf.shadows ? Shadows.card : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: meta.bg,
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(color: meta.border),
                    ),
                    child: Icon(meta.icon, size: 16, color: meta.color),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(t.subject, variant: TextVariant.label, fontWeight: FontWeight.w800, maxLines: 1, overflow: TextOverflow.ellipsis),
                        AppText('${t.tests} test${t.tests == 1 ? '' : 's'}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                      ],
                    ),
                  ),
                  AppText('$latest%', variant: TextVariant.heading, color: meta.color, fontWeight: FontWeight.w900),
                ],
              ),
              SizedBox(
                height: 40,
                child: Sparkline(points: t.points, color: meta.color, track: c.border),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: tone.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.full)),
                  child: AppText(
                    trendDeltaLabel(d),
                    variant: TextVariant.small,
                    color: tone,
                    fontWeight: FontWeight.w800,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 0–100 % polyline with the newest point dotted. Draws itself in once when decorative motion is on; a single
/// static frame on lite / reduced motion.
class Sparkline extends ConsumerWidget {
  final List<double> points;
  final Color color;
  final Color track;
  const Sparkline({super.key, required this.points, required this.color, required this.track});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perf = ref.watch(perfProvider);
    Widget paint(double progress) => CustomPaint(
      size: Size.infinite,
      painter: SparklinePainter(points: points, color: color, track: track, progress: progress),
    );
    final ms = (700 * perf.motionScale).round();
    return RepaintBoundary(
      child: !perf.decorativeMotion || ms == 0
          ? paint(1)
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: Duration(milliseconds: ms),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => paint(v),
            ),
    );
  }
}

class SparklinePainter extends CustomPainter {
  final List<double> points;
  final Color color, track;
  final double progress;
  const SparklinePainter({required this.points, required this.color, required this.track, this.progress = 1});

  @override
  void paint(Canvas canvas, Size size) {
    final n = points.length;
    if (n == 0 || size.width <= 8 || size.height <= 8) return;
    const pad = 5.0;
    final w = size.width - pad * 2, h = size.height - pad * 2;
    Offset at(int i) => Offset(pad + (n == 1 ? w / 2 : w * i / (n - 1)), pad + h * (1 - points[i].clamp(0, 100) / 100));

    // 50 % guide.
    canvas.drawLine(
      Offset(pad, pad + h / 2),
      Offset(size.width - pad, pad + h / 2),
      Paint()
        ..color = track
        ..strokeWidth = 1,
    );
    if (n > 1) {
      final path = Path()..moveTo(at(0).dx, at(0).dy);
      for (var i = 1; i < n; i++) {
        path.lineTo(at(i).dx, at(i).dy);
      }
      final stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      if (progress >= 1) {
        canvas.drawPath(path, stroke);
      } else {
        for (final PathMetric m in path.computeMetrics()) {
          canvas.drawPath(m.extractPath(0, m.length * progress), stroke);
        }
      }
    }
    if (progress >= 1) canvas.drawCircle(at(n - 1), 3.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(SparklinePainter old) => old.points != points || old.color != color || old.track != track || old.progress != progress;
}
