import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

// Hand-ported react-native-svg illustrations (no flutter_svg dependency): same paths, gradients and
// transforms as the RN source, drawn in the SVG viewBox coordinate space and scaled to the widget size.

Paint _fill(Color c, [double opacity = 1]) => Paint()..color = opacity == 1 ? c : c.withValues(alpha: opacity);

Paint _gradient(Offset a, Offset b, Color from, Color to, [double opacity = 1]) {
  final p = Paint()..shader = ui.Gradient.linear(a, b, [from, to]);
  if (opacity != 1) p.color = Color.fromRGBO(255, 255, 255, opacity); // shader alpha is multiplied by paint alpha
  return p;
}

RRect _rrect(double x, double y, double w, double h, double rx) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(rx));

Path _poly(List<Offset> pts) {
  final p = Path()..moveTo(pts.first.dx, pts.first.dy);
  for (final o in pts.skip(1)) {
    p.lineTo(o.dx, o.dy);
  }
  return p..close();
}

/// SVG `transform="translate(x, y) rotate(deg)"`.
void _group(Canvas canvas, double tx, double ty, double deg, void Function() draw) {
  canvas.save();
  canvas.translate(tx, ty);
  canvas.rotate(deg * math.pi / 180);
  draw();
  canvas.restore();
}

/// 3D vector art for the empty chat state (viewBox 0 0 130 100, rendered 110×85).
class EmptyChat3DVector extends StatelessWidget {
  const EmptyChat3DVector({super.key});

  @override
  Widget build(BuildContext context) => const RepaintBoundary(child: SizedBox(width: 110, height: 85, child: CustomPaint(painter: _EmptyChatPainter())));
}

class _EmptyChatPainter extends CustomPainter {
  const _EmptyChatPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 130, size.height / 100);
    canvas.drawCircle(const Offset(65, 50), 42, _fill(const Color(0xff6366F1), 0.1));

    _group(canvas, 15, 20, -6, () {
      canvas.drawRRect(_rrect(0, 0, 62, 42, 16), _gradient(const Offset(10, 10), const Offset(80, 70), const Color(0xff818CF8), const Color(0xff4F46E5)));
      canvas.drawPath(_poly(const [Offset(14, 42), Offset(8, 50), Offset(22, 42)]), _fill(const Color(0xff4F46E5)));
      canvas.drawRRect(_rrect(12, 13, 38, 4, 2), _fill(const Color(0xffFFFFFF), 0.9));
      canvas.drawRRect(_rrect(12, 22, 26, 4, 2), _fill(const Color(0xffFFFFFF), 0.7));
    });

    _group(canvas, 52, 36, 4, () {
      canvas.drawRRect(_rrect(0, 0, 64, 44, 16), _gradient(const Offset(45, 35), const Offset(110, 90), const Color(0xff38BDF8), const Color(0xff0284C7)));
      canvas.drawPath(_poly(const [Offset(48, 44), Offset(54, 52), Offset(40, 44)]), _fill(const Color(0xff0284C7)));
      canvas.drawRRect(_rrect(14, 14, 36, 4, 2), _fill(const Color(0xffFFFFFF), 0.9));
      canvas.drawRRect(_rrect(14, 23, 24, 4, 2), _fill(const Color(0xffFFFFFF), 0.7));
      canvas.drawCircle(const Offset(48, 24), 8, _fill(const Color(0xffFFFFFF)));
      canvas.drawPath(
        _poly(const [Offset(48, 19), Offset(49.5, 22.5), Offset(53, 24), Offset(49.5, 25.5), Offset(48, 29), Offset(46.5, 25.5), Offset(43, 24), Offset(46.5, 22.5)]),
        _fill(const Color(0xff0284C7)),
      );
    });

    canvas.drawPath(_poly(const [Offset(25, 10), Offset(27, 4), Offset(29, 10), Offset(35, 12), Offset(29, 14), Offset(27, 20), Offset(25, 14), Offset(19, 12)]), _fill(const Color(0xffF59E0B)));
    canvas.drawCircle(const Offset(108, 22), 3, _fill(const Color(0xff10B981)));
  }

  @override
  bool shouldRepaint(_EmptyChatPainter oldDelegate) => false;
}

/// Sleek 3D messenger vector for the chat-list hero (viewBox 0 0 110 95, rendered 80×68).
class MessengerHeroIllustration extends StatelessWidget {
  const MessengerHeroIllustration({super.key});

  @override
  Widget build(BuildContext context) => const RepaintBoundary(child: SizedBox(width: 80, height: 68, child: CustomPaint(painter: _MessengerHeroPainter())));
}

class _MessengerHeroPainter extends CustomPainter {
  const _MessengerHeroPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 110, size.height / 95);
    canvas.drawCircle(const Offset(60, 50), 38, _fill(const Color(0xff6366F1), 0.12));

    // Left/Back speech bubble
    _group(canvas, 8, 26, -6, () {
      canvas.drawRRect(_rrect(0, 0, 52, 36, 14), _gradient(const Offset(35, 40), const Offset(95, 85), const Color(0xff34D399), const Color(0xff059669), 0.9));
      canvas.drawPath(_poly(const [Offset(12, 36), Offset(6, 43), Offset(18, 36)]), _fill(const Color(0xff059669)));
      canvas.drawRRect(_rrect(10, 11, 32, 4, 2), _fill(const Color(0xffFFFFFF), 0.85));
      canvas.drawRRect(_rrect(10, 19, 22, 4, 2), _fill(const Color(0xffFFFFFF), 0.65));
    });

    // Right/Front speech bubble
    _group(canvas, 42, 38, 0, () {
      canvas.drawRRect(_rrect(0, 0, 58, 40, 15), _gradient(const Offset(10, 15), const Offset(70, 65), const Color(0xff818CF8), const Color(0xff4F46E5)));
      canvas.drawPath(_poly(const [Offset(42, 40), Offset(48, 47), Offset(36, 40)]), _fill(const Color(0xff4F46E5)));
      canvas.drawRRect(_rrect(12, 12, 34, 4, 2), _fill(const Color(0xffFFFFFF), 0.95));
      canvas.drawRRect(_rrect(12, 20, 24, 4, 2), _fill(const Color(0xffFFFFFF), 0.75));
      canvas.drawCircle(const Offset(44, 22), 7, _fill(const Color(0xffFFFFFF)));
      final tick = Path()
        ..moveTo(41, 22)
        ..lineTo(43, 24)
        ..lineTo(47, 20);
      canvas.drawPath(
        tick,
        Paint()
          ..color = const Color(0xff4F46E5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    });

    // Floating origami paper airplane
    _group(canvas, 56, 4, 12, () {
      canvas.drawPath(_poly(const [Offset(30, 0), Offset(0, 18), Offset(12, 20)]), _gradient(const Offset(50, 10), const Offset(85, 45), const Color(0xffFFFFFF), const Color(0xffE0E7FF)));
      canvas.drawPath(_poly(const [Offset(30, 0), Offset(12, 20), Offset(16, 28), Offset(19, 22)]), _fill(const Color(0xffC7D2FE)));
      canvas.drawPath(_poly(const [Offset(30, 0), Offset(19, 22)]), _fill(const Color(0xffA5B4FC)));
    });

    canvas.drawPath(_poly(const [Offset(22, 14), Offset(24, 8), Offset(26, 14), Offset(32, 16), Offset(26, 18), Offset(24, 24), Offset(22, 18), Offset(16, 16)]), _fill(const Color(0xffF59E0B)));
    canvas.drawCircle(const Offset(96, 28), 2.5, _fill(const Color(0xff38BDF8)));
  }

  @override
  bool shouldRepaint(_MessengerHeroPainter oldDelegate) => false;
}
