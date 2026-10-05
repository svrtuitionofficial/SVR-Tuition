import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../lib/date_utils.dart';
import '../../../models/analytics_daily.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

enum TrendMetric { attendance, collections, students, enrollments }

extension TrendMetricInfo on TrendMetric {
  String get label => switch (this) {
        TrendMetric.attendance => 'Attendance',
        TrendMetric.collections => 'Collections',
        TrendMetric.students => 'Active students',
        TrendMetric.enrollments => 'Enrollments',
      };

  num valueOf(AnalyticsDaily r) => switch (this) {
        TrendMetric.attendance => r.attendanceRate ?? 0,
        TrendMetric.collections => r.paymentsCollected,
        TrendMetric.students => r.activeStudents,
        TrendMetric.enrollments => r.newEnrollments,
      };

  String format(num v) => switch (this) {
        TrendMetric.attendance => '${v.toStringAsFixed(1)}%',
        TrendMetric.collections => formatRupees(v),
        _ => '${v.round()}',
      };

  Color get color => switch (this) {
        TrendMetric.attendance => Palette.green[600]!,
        TrendMetric.collections => Palette.emerald[600]!,
        TrendMetric.students => Palette.cyan[600]!,
        TrendMetric.enrollments => Palette.indigo[600]!,
      };
}

/// Top of the y axis: attendance is always out of 100; other metrics use the period's peak (never 0).
num trendAxisMax(TrendMetric m, List<num> values) => m == TrendMetric.attendance ? 100 : math.max<num>(1, values.fold<num>(0, math.max));

/// Bar index under [dx] for [count] equal-width bars across [width].
int trendIndexAt(double dx, double width, int count) => count == 0 || width <= 0 ? 0 : (dx / width * count).floor().clamp(0, count - 1);

/// Daily bars for one metric (oldest → newest). Tap or drag across to read a day; static paint in its own
/// layer (no animation), so it costs nothing on lite devices.
class TrendChart extends HookConsumerWidget {
  final List<AnalyticsDaily> rows;
  final TrendMetric metric;
  final double height;
  const TrendChart({super.key, required this.rows, required this.metric, this.height = 150});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final dark = ref.watch(isDarkProvider);
    final values = useMemoized(() => [for (final r in rows) metric.valueOf(r)], [rows, metric]);
    final selected = useState(rows.length - 1);
    if (rows.isEmpty) return const AppText('No trend data yet.', variant: TextVariant.small, tone: TextTone.muted);
    final i = selected.value.clamp(0, rows.length - 1);
    final max = trendAxisMax(metric, values);
    final avg = values.fold<num>(0, (a, b) => a + b) / values.length;
    final color = dark ? Color.lerp(metric.color, Palette.white, 0.25)! : metric.color;
    String day(String d) => formatDisplayDate(d, 'd MMM');
    const tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(formatDisplayDate(rows[i].date, 'EEE, d MMM'), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                  FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText(metric.format(values[i]), variant: TextVariant.title, color: color, maxLines: 1, style: tabular)),
                ],
              ),
            ),
            Flexible(child: AppText('Avg ${metric.format(avg)}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, textAlign: TextAlign.end, style: tabular)),
          ],
        ),
        Semantics(
          label: '${metric.label} for ${rows.length} days, average ${metric.format(avg)}, latest ${metric.format(values.last)}',
          child: LayoutBuilder(
            builder: (context, box) {
              void pick(Offset p) {
                final next = trendIndexAt(p.dx, box.maxWidth, rows.length);
                if (next != selected.value) selected.value = next;
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => pick(d.localPosition),
                onHorizontalDragUpdate: (d) => pick(d.localPosition),
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size(box.maxWidth, height),
                    painter: TrendBarsPainter(values: values, max: max, selected: i, color: color, grid: c.border),
                  ),
                ),
              );
            },
          ),
        ),
        Row(
          children: [
            Expanded(child: AppText(day(rows.first.date), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
            Expanded(child: AppText(day(rows.last.date), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, textAlign: TextAlign.end)),
          ],
        ),
      ],
    );
  }
}

class TrendBarsPainter extends CustomPainter {
  final List<num> values;
  final num max;
  final int selected;
  final Color color, grid;
  const TrendBarsPainter({required this.values, required this.max, required this.selected, required this.color, required this.grid});

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final f in const [0.0, 0.5, 1.0]) {
      final y = (size.height - 1) * (1 - f) + 0.5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    if (values.isEmpty) return;
    final slot = size.width / values.length;
    final gap = math.min(4.0, slot * 0.25);
    final dim = Paint()..color = color.withValues(alpha: 0.4);
    final on = Paint()..color = color;
    for (var k = 0; k < values.length; k++) {
      final h = (values[k] / max).clamp(0, 1) * (size.height - 2);
      if (h <= 0) continue;
      final rect = Rect.fromLTWH(k * slot + gap / 2, size.height - h, slot - gap, h);
      canvas.drawRRect(RRect.fromRectAndCorners(rect, topLeft: const Radius.circular(3), topRight: const Radius.circular(3)), k == selected ? on : dim);
    }
  }

  @override
  bool shouldRepaint(TrendBarsPainter old) => !identical(old.values, values) || old.max != max || old.selected != selected || old.color != color || old.grid != grid;
}
