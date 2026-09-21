import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Balanced 3D vector art for the Homework hero (~84x72, RN `HomeworkHeroIllustration` SVG, viewBox 110x95).
class HomeworkHeroIllustration extends StatelessWidget {
  const HomeworkHeroIllustration({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(width: 84, height: 72, child: CustomPaint(painter: _Painter()));
}

class _Painter extends CustomPainter {
  const _Painter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 110, size.height / 95);

    // Ambient background glow
    canvas.drawCircle(const Offset(55, 48), 42, Paint()..color = const Color(0xFFF59E0B).withValues(alpha: 0.12));

    // Rotated back book
    canvas.save();
    canvas.translate(18, 14);
    canvas.rotate(10 * math.pi / 180);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 64, 74), const Radius.circular(10)),
      Paint()
        ..shader = ui.Gradient.linear(const Offset(20, 10), const Offset(90, 80), [const Color(0xFFFDE68A).withValues(alpha: 0.45), const Color(0xFFF59E0B).withValues(alpha: 0.45)]),
    );
    canvas.restore();

    // Front notebook
    canvas.save();
    canvas.translate(10, 10);
    final page = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 66, 76), const Radius.circular(10));
    canvas.drawRRect(page, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawRRect(
      page,
      Paint()
        ..color = const Color(0xFFE2E8F0)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 10, 76), const Radius.circular(5)), Paint()..color = const Color(0xFFF59E0B));
    void line(double y, double w, Color color) => canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(16, y, w, 3.5), const Radius.circular(1.75)), Paint()..color = color);
    line(16, 22, const Color(0xFFF59E0B).withValues(alpha: 0.75));
    line(26, 40, const Color(0xFFCBD5E1));
    line(36, 36, const Color(0xFFE2E8F0));
    line(46, 28, const Color(0xFFE2E8F0));
    canvas.restore();

    // Checklist floating badge
    canvas.save();
    canvas.translate(16, 56);
    canvas.drawCircle(const Offset(13, 13), 13, Paint()..color = const Color(0xFF10B981));
    canvas.drawPath(
      Path()
        ..moveTo(8, 13)
        ..lineTo(11.5, 16.5)
        ..lineTo(18, 10),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();

    // Floating 3D pencil
    canvas.save();
    canvas.translate(74, 20);
    canvas.rotate(38 * math.pi / 180);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 9, 42), const Radius.circular(3.5)),
      Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(10, 45), [const Color(0xFF818CF8), const Color(0xFF4F46E5)]),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(4.5, -8)
        ..lineTo(9, 0)
        ..close(),
      Paint()..color = const Color(0xFFF43F5E),
    );
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(0, 34, 9, 8), const Radius.circular(1)), Paint()..color = const Color(0xFFE2E8F0));
    canvas.restore();

    // Sparkles
    final amber = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawCircle(const Offset(94, 14), 2.5, amber);
    canvas.drawPath(
      Path()
        ..moveTo(102, 52)
        ..lineTo(103.5, 55)
        ..lineTo(106.5, 56)
        ..lineTo(103.5, 57)
        ..lineTo(102, 60)
        ..lineTo(100.5, 57)
        ..lineTo(97.5, 56)
        ..lineTo(100.5, 55)
        ..close(),
      amber,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Painter oldDelegate) => false;
}
