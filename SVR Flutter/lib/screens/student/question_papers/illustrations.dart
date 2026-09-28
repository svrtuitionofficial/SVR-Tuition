/// 3D "realistic" vector illustrations from the RN papers screens (react-native-svg → CustomPainter).
/// Every painter draws in a 64×64 (or 48×48) user space and is scaled to the widget size.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';

export '../homework/homework_shared.dart' show AmbientOrb;

// ---- minimal absolute-command SVG path parser (M L H V C Z) ----
final _tok = RegExp(r'[MLHVCZ]|-?\d*\.?\d+');

// The same few constant paths are drawn by every folder and file row: parse each once per process, not on
// every paint of every row.
final _parsed = <(String, PathFillType), Path>{};

Path svgPath(String d, {PathFillType fill = PathFillType.nonZero}) => _parsed[(d, fill)] ??= _parsePath(d, fill);

Path _parsePath(String d, PathFillType fill) {
  final p = Path()..fillType = fill;
  final t = _tok.allMatches(d).map((m) => m.group(0)!).toList();
  var i = 0;
  var cmd = '';
  var x = 0.0, y = 0.0;
  double n() => double.parse(t[i++]);
  while (i < t.length) {
    final s = t[i];
    if (s.length == 1 && 'MLHVCZ'.contains(s)) {
      cmd = s;
      i++;
      if (cmd == 'Z') p.close();
      continue;
    }
    switch (cmd) {
      case 'M':
        p.moveTo(x = n(), y = n());
        cmd = 'L';
      case 'L':
        p.lineTo(x = n(), y = n());
      case 'H':
        p.lineTo(x = n(), y);
      case 'V':
        p.lineTo(x, y = n());
      case 'C':
        final x1 = n(), y1 = n(), x2 = n(), y2 = n();
        p.cubicTo(x1, y1, x2, y2, x = n(), y = n());
      default:
        i++;
    }
  }
  return p;
}

Paint _grad(Offset a, Offset b, List<Color> colors, [List<double>? stops]) => Paint()..shader = ui.Gradient.linear(a, b, colors, stops);
Paint _fill(Color c, [double opacity = 1]) => Paint()..color = opacity == 1 ? c : c.withValues(alpha: opacity);
Paint _stroke(Color c, double w, {double opacity = 1, bool round = false}) => Paint()
  ..color = opacity == 1 ? c : c.withValues(alpha: opacity)
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = round ? StrokeCap.round : StrokeCap.butt
  ..strokeJoin = round ? StrokeJoin.round : StrokeJoin.miter;
RRect _rr(double x, double y, double w, double h, double r) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));

const _folderBack = 'M10 18C10 14.6863 12.6863 12 16 12H26.5C28.2 12 29.8 12.7 30.9 13.9L34.1 17.5C35.2 18.7 36.8 19.4 38.5 19.4H48C51.3137 19.4 54 22.0863 54 25.4V46C54 49.3137 51.3137 52 48 52H16C12.6863 52 10 49.3137 10 46V18Z';
const _folderFront = 'M8 26C8 22.6863 10.6863 20 14 20H50C53.3137 20 56 22.6863 56 26V46C56 49.3137 53.3137 52 50 52H14C10.6863 52 8 49.3137 8 46V26Z';
const _fileBody = 'M16 8C13.7909 8 12 9.79086 12 12V52C12 54.2091 13.7909 56 16 56H48C50.2091 56 52 54.2091 52 52V22L38 8H16Z';

abstract class _Svg extends CustomPainter {
  final double viewBox;
  const _Svg([this.viewBox = 64]);
  void draw(Canvas c);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / viewBox, size.height / viewBox);
    draw(canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => old.runtimeType != runtimeType;
}

/// PapersHub hero: paper stack with floating gradient check badge (48×48).
class _PaperStack extends _Svg {
  const _PaperStack() : super(48);
  @override
  void draw(Canvas c) {
    void sheet(double deg, Offset origin, double x, double y, double opacity) {
      c.save();
      c.translate(origin.dx, origin.dy);
      c.rotate(deg * math.pi / 180);
      c.translate(-origin.dx, -origin.dy);
      c.drawRRect(_rr(x, y, 28, 34, 5), _fill(Palette.white, opacity));
      c.restore();
    }

    sheet(-6, const Offset(10, 8), 10, 8, 0.25);
    sheet(3, const Offset(11, 7), 11, 7, 0.5);
    c.drawRRect(_rr(10, 7, 28, 34, 5), _fill(Palette.white));
    c.drawRRect(_rr(10, 7, 28, 34, 5), _stroke(const Color(0xffe0e7ff), 1.5));
    c.drawRRect(_rr(15, 14, 10, 3, 1.5), _fill(const Color(0xff4f46e5)));
    c.drawRRect(_rr(15, 20, 18, 2.5, 1.25), _fill(const Color(0xff818cf8)));
    c.drawRRect(_rr(15, 25, 15, 2.5, 1.25), _fill(const Color(0xffa5b4fc)));
    c.drawRRect(_rr(15, 30, 12, 2.5, 1.25), _fill(const Color(0xffc7d2fe)));
    c.drawCircle(const Offset(34, 34), 8, _grad(const Offset(26, 26), const Offset(42, 42), const [Color(0xff6366f1), Color(0xffa855f7)]));
    c.drawPath(svgPath('M31.5 34 L33.5 36 L37 32'), _stroke(Palette.white, 2, round: true));
  }
}

/// Blue root folder (hub action card + question papers mini folder).
class _Folder extends _Svg {
  final bool withBadge;
  const _Folder({required this.withBadge});
  @override
  void draw(Canvas c) {
    c.drawPath(svgPath(_folderBack), _grad(const Offset(10, 12), const Offset(54, 52), const [Color(0xff1e40af), Color(0xff1d4ed8)]));
    c.drawRRect(_rr(16, 18, 32, 22, 3), _fill(Palette.white, 0.92));
    if (withBadge) {
      c.drawRRect(_rr(20, 23, 14, 2.5, 1.25), _fill(const Color(0xff3b82f6)));
      c.drawRRect(_rr(20, 28, 24, 2, 1), _fill(const Color(0xff93c5fd)));
      c.drawRRect(_rr(20, 32, 18, 2, 1), _fill(const Color(0xffbfdbfe)));
    }
    c.drawPath(svgPath(_folderFront), _grad(const Offset(8, 20), const Offset(56, 52), const [Color(0xff3b82f6), Color(0xff2563eb), Color(0xff1d4ed8)], const [0, 0.5, 1]));
    c.drawPath(svgPath('M12 24H52'), _stroke(Palette.white, 1.5, opacity: 0.4, round: true));
    if (withBadge) {
      c.drawCircle(const Offset(44, 42), 7.5, _fill(const Color(0xff1d4ed8)));
      c.drawPath(svgPath('M41 42 H47 M44 39 V45'), _stroke(Palette.white, 1.8, round: true));
    }
  }
}

/// Amber subfolder.
class _Subfolder extends _Svg {
  const _Subfolder();
  @override
  void draw(Canvas c) {
    c.drawPath(svgPath(_folderBack), _grad(const Offset(10, 12), const Offset(54, 52), const [Color(0xffb45309), Color(0xffd97706)]));
    c.drawRRect(_rr(16, 16, 32, 22, 3), _grad(const Offset(16, 14), const Offset(48, 38), const [Palette.white, Color(0xfffef3c7)]));
    c.drawRRect(_rr(20, 20, 14, 2.5, 1.25), _fill(const Color(0xffd97706), 0.45));
    c.drawRRect(_rr(20, 25, 22, 2, 1), _fill(const Color(0xffd97706), 0.3));
    c.drawPath(svgPath(_folderFront), _grad(const Offset(8, 22), const Offset(56, 52), const [Color(0xfff59e0b), Color(0xffd97706), Color(0xffb45309)], const [0, 0.5, 1]));
    c.drawPath(svgPath('M12 24H52'), _stroke(Palette.white, 1.5, opacity: 0.55, round: true));
  }
}

/// Purple exam clipboard with green grade stamp.
class _Clipboard extends _Svg {
  const _Clipboard();
  @override
  void draw(Canvas c) {
    c.drawRRect(_rr(12, 10, 40, 48, 8), _grad(const Offset(12, 10), const Offset(52, 58), const [Color(0xff6d28d9), Color(0xff4c1d95)]));
    c.drawRRect(_rr(24, 6, 16, 8, 3), _grad(const Offset(24, 6), const Offset(40, 14), const [Color(0xffe2e8f0), Color(0xff94a3b8)]));
    c.drawRRect(_rr(24, 6, 16, 8, 3), _stroke(const Color(0xff94a3b8), 1));
    c.drawCircle(const Offset(32, 10), 2, _fill(const Color(0xff475569)));
    c.drawRRect(_rr(16, 15, 32, 38, 4), _fill(Palette.white));
    c.drawRRect(_rr(20, 21, 12, 3, 1.5), _fill(const Color(0xff7c3aed)));
    c.drawRRect(_rr(34, 21, 10, 3, 1.5), _fill(const Color(0xffc4b5fd)));
    c.drawCircle(const Offset(23, 29), 2.5, _fill(const Color(0xff10b981)));
    c.drawRRect(_rr(28, 28, 16, 2, 1), _fill(const Color(0xff94a3b8)));
    c.drawCircle(const Offset(23, 36), 2.5, _fill(const Color(0xff10b981)));
    c.drawRRect(_rr(28, 35, 14, 2, 1), _fill(const Color(0xff94a3b8)));
    c.drawCircle(const Offset(23, 43), 2.5, _fill(const Color(0xffcbd5e1)));
    c.drawRRect(_rr(28, 42, 12, 2, 1), _fill(const Color(0xffcbd5e1)));
    c.drawCircle(const Offset(44, 44), 8.5, _grad(const Offset(35, 35), const Offset(53, 53), const [Color(0xff10b981), Color(0xff059669)]));
    c.drawPath(svgPath('M41 44 L43.5 46.5 L47.5 42.5'), _stroke(Palette.white, 2, round: true));
  }
}

/// Semantic file icon by mime type (pdf / image / sheet / doc / generic).
class _File3D extends _Svg {
  final String mime;
  const _File3D(this.mime);
  @override
  void draw(Canvas c) {
    final m = mime.toLowerCase();
    if (m.contains('pdf')) {
      c.drawPath(svgPath(_fileBody), _grad(const Offset(14, 8), const Offset(50, 56), const [Color(0xfff43f5e), Color(0xffbe123c)]));
      c.drawPath(svgPath('M38 8V20C38 21.1046 38.8954 22 40 22H52L38 8Z'), _grad(const Offset(38, 8), const Offset(50, 20), const [Color(0xffffe4e6), Color(0xfffda4af)]));
      c.drawRRect(_rr(20, 26, 18, 2.5, 1.25), _fill(Palette.white, 0.8));
      c.drawRRect(_rr(20, 32, 24, 2.5, 1.25), _fill(Palette.white, 0.6));
      c.drawRRect(_rr(18, 39, 28, 11, 3), _fill(Palette.white));
      c.drawPath(
        svgPath(
          'M22 47V42H24.5C25.3 42 26 42.6 26 43.4C26 44.2 25.3 44.8 24.5 44.8H23.5V47H22ZM23.5 43.8H24.5C24.7 43.8 25 43.6 25 43.4C25 43.2 24.7 43 24.5 43H23.5V43.8ZM27.5 47V42H29.5C31 42 32 43 32 44.5C32 46 31 47 29.5 47H27.5ZM29 46H29.5C30.2 46 30.6 45.4 30.6 44.5C30.6 43.6 30.2 43 29.5 43H29V46ZM33.5 47V42H37V43H35V44H36.8V45H35V47H33.5Z',
          fill: PathFillType.evenOdd,
        ),
        _fill(const Color(0xffbe123c)),
      );
      return;
    }
    if (m.startsWith('image')) {
      c.drawRRect(_rr(12, 10, 40, 44, 8), _grad(const Offset(12, 10), const Offset(52, 54), const [Color(0xff10b981), Color(0xff047857)]));
      c.drawRRect(_rr(16, 14, 32, 36, 5), _fill(const Color(0xff065f46), 0.4));
      c.drawCircle(const Offset(24, 22), 4, _fill(const Color(0xfffde68a)));
      c.drawPath(svgPath('M18 42L28 29L35 37L40 31L46 42H18Z'), _fill(const Color(0xffa7f3d0)));
      return;
    }
    if (m.contains('sheet') || m.contains('excel')) {
      c.drawPath(svgPath(_fileBody), _grad(const Offset(14, 8), const Offset(50, 56), const [Color(0xff059669), Color(0xff065f46)]));
      c.drawRRect(_rr(38, 8, 14, 14, 2), _fill(const Color(0xffa7f3d0), 0.4));
      c.drawRRect(_rr(20, 24, 24, 22, 3), _fill(Palette.white, 0.92));
      c.drawLine(const Offset(20, 31), const Offset(44, 31), _stroke(const Color(0xff059669), 1.5));
      c.drawLine(const Offset(20, 38), const Offset(44, 38), _stroke(const Color(0xff059669), 1, opacity: 0.5));
      c.drawLine(const Offset(31, 24), const Offset(31, 46), _stroke(const Color(0xff059669), 1, opacity: 0.5));
      return;
    }
    if (m.contains('word') || m.contains('document')) {
      c.drawPath(svgPath(_fileBody), _grad(const Offset(14, 8), const Offset(50, 56), const [Color(0xff2563eb), Color(0xff1e40af)]));
      c.drawRRect(_rr(38, 8, 14, 14, 2), _fill(const Color(0xff93c5fd), 0.4));
      for (final (y, w) in const [(26.0, 16.0), (32.0, 24.0), (38.0, 20.0), (44.0, 14.0)]) {
        c.drawRRect(_rr(20, y, w, 2.5, 1.25), _fill(Palette.white, 0.85));
      }
      return;
    }
    c.drawPath(svgPath(_fileBody), _grad(const Offset(14, 8), const Offset(50, 56), const [Color(0xff6366f1), Color(0xff4338ca)]));
    c.drawRRect(_rr(38, 8, 14, 14, 2), _fill(const Color(0xffc7d2fe), 0.4));
    c.drawRRect(_rr(20, 28, 18, 2.5, 1.25), _fill(Palette.white, 0.85));
    c.drawRRect(_rr(20, 35, 24, 2.5, 1.25), _fill(Palette.white, 0.7));
    c.drawRRect(_rr(20, 42, 16, 2.5, 1.25), _fill(Palette.white, 0.5));
  }

  @override
  bool shouldRepaint(covariant _File3D old) => old.mime != mime;
}

// Static vector art: rasterise once, never repaint with the card around it.
Widget _box(double size, CustomPainter p) => SizedBox(width: size, height: size, child: RepaintBoundary(child: CustomPaint(painter: p)));

/// `PaperStackIllustration` inner SVG (46px).
Widget paperStackSvg([double size = 46]) => _box(size, const _PaperStack());

/// `FolderIllustration` inner SVG (with content lines + plus badge, 38px).
Widget folderBadgeSvg([double size = 38]) => _box(size, const _Folder(withBadge: true));

/// `MiniFolderSvg` (question papers root folder).
Widget miniFolderSvg([double size = 30]) => _box(size, const _Folder(withBadge: false));

/// `SubfolderVectorSvg`.
Widget subfolderSvg([double size = 32]) => _box(size, const _Subfolder());

/// `MiniClipboardSvg` / `TestPapersIllustration` inner SVG.
Widget clipboardSvg([double size = 30]) => _box(size, const _Clipboard());

/// `File3DVectorSvg`.
Widget file3DSvg(String mimeType, [double size = 30]) => _box(size, _File3D(mimeType));

/// Bordered, clipped, shadowed card that hosts [AmbientOrb]s behind [child] (RN `position: relative; overflow: hidden` cards).
/// Shadow follows the device budget (lite = border only); its own repaint boundary since it is a list row.
class GlowCard extends ConsumerWidget {
  final Widget child;
  final List<Widget> orbs;
  final Color color;
  final Color borderColor;
  final EdgeInsets padding;
  final double radius;
  final List<BoxShadow>? shadow;
  final EdgeInsets? margin;
  final bool dashed;
  const GlowCard({
    super.key,
    required this.child,
    this.orbs = const [],
    required this.color,
    required this.borderColor,
    this.padding = const EdgeInsets.all(Spacing.md),
    this.radius = Radii.xxl,
    this.shadow = Shadows.card,
    this.margin,
    this.dashed = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    return RepaintBoundary(
      child: Container(
        margin: margin,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius),
          border: dashed ? null : Border.all(color: borderColor),
          boxShadow: shadows ? shadow : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(
          foregroundPainter: dashed ? _DashedBorder(borderColor, radius) : null,
          child: Stack(children: [...orbs, Padding(padding: padding, child: child)]),
        ),
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedBorder(this.color, this.radius);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = _stroke(color, 1);
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.5));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 5), paint);
        d += 9;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color || old.radius != radius;
}
