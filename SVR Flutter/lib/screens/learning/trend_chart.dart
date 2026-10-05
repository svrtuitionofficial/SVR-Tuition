import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../theme/theme.dart';

class TrendSeries {
  final List<double> values; // 0..100, oldest first
  final Color color;
  final bool dashed;
  const TrendSeries(this.values, this.color, {this.dashed = false});
}

/// Percentage line chart (0–100) — one CustomPaint in its own RepaintBoundary.
class TrendChart extends ConsumerWidget {
  final List<TrendSeries> series;
  final double height;
  const TrendChart({super.key, required this.series, this.height = 170});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final n = series.isEmpty ? 0 : series.map((s) => s.values.length).reduce((a, b) => a > b ? a : b);
    return Semantics(
      label: series.isEmpty || series.first.values.isEmpty ? 'No scores yet' : 'Score trend over $n exams, latest ${series.first.values.last.round()}%',
      child: RepaintBoundary(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _TrendPainter(series: series, grid: c.border, label: c.mutedForeground, dot: c.card)),
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<TrendSeries> series;
  final Color grid;
  final Color label;
  final Color dot;
  _TrendPainter({required this.series, required this.grid, required this.label, required this.dot});

  @override
  void paint(Canvas canvas, Size size) {
    const left = 30.0, top = 8.0, bottom = 8.0, right = 8.0;
    final w = size.width - left - right, h = size.height - top - bottom;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final v in const [0, 50, 100]) {
      final y = top + h * (1 - v / 100);
      canvas.drawLine(Offset(left, y), Offset(size.width - right, y), gridPaint);
      tp.text = TextSpan(text: '$v', style: TextStyle(fontSize: 10, color: label));
      tp.layout();
      tp.paint(canvas, Offset(left - tp.width - 6, y - tp.height / 2));
    }
    final n = series.isEmpty ? 0 : series.map((s) => s.values.length).reduce((a, b) => a > b ? a : b);
    if (n == 0) return;
    double x(int i) => n == 1 ? left + w / 2 : left + w * i / (n - 1);
    double y(double v) => top + h * (1 - v.clamp(0, 100) / 100);

    for (final s in series) {
      if (s.values.isEmpty) continue;
      final p = Paint()
        ..color = s.color
        ..strokeWidth = s.dashed ? 1.5 : 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final offset = n - s.values.length; // align the newest points on the right
      final pts = [for (var i = 0; i < s.values.length; i++) Offset(x(i + offset), y(s.values[i]))];
      if (s.dashed) {
        for (var i = 0; i < pts.length - 1; i++) {
          _dash(canvas, pts[i], pts[i + 1], p);
        }
      } else {
        final path = Path()..moveTo(pts.first.dx, pts.first.dy);
        for (final o in pts.skip(1)) {
          path.lineTo(o.dx, o.dy);
        }
        canvas.drawPath(path, p);
        final fill = Paint()..color = dot;
        final ring = Paint()
          ..color = s.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2;
        for (final o in pts) {
          canvas.drawCircle(o, 3.5, fill);
          canvas.drawCircle(o, 3.5, ring);
        }
      }
    }
  }

  void _dash(Canvas canvas, Offset a, Offset b, Paint p) {
    const dash = 4.0, gap = 4.0;
    final d = (b - a).distance;
    if (d == 0) return;
    final dir = (b - a) / d;
    for (var t = 0.0; t < d; t += dash + gap) {
      canvas.drawLine(a + dir * t, a + dir * (t + dash > d ? d : t + dash), p);
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.series != series || old.grid != grid || old.label != label || old.dot != dot;
}
