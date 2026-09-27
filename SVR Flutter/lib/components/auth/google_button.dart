import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Port of web components/auth/google-sign-in-button.tsx. Session change is handled by AuthProvider.
class GoogleButton extends HookConsumerWidget {
  final String label;
  final bool disabled;
  const GoogleButton({super.key, this.label = 'Continue with Google', this.disabled = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final loading = useState(false);
    final error = useState<String?>(null);
    final pressed = useState(false);
    final isDisabled = disabled || loading.value;

    Future<void> onPress() async {
      loading.value = true;
      error.value = null;
      final r = await ref.read(authProvider.notifier).signInWithGoogle();
      if (!context.mounted) return;
      if (r.error != null) error.value = r.error;
      loading.value = false;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        if (error.value != null) AppText(error.value!, variant: TextVariant.small, tone: TextTone.destructive, textAlign: TextAlign.center),
        Semantics(
          button: true,
          enabled: !isDisabled,
          child: Opacity(
            opacity: isDisabled ? 0.6 : pressed.value ? 0.85 : 1,
            child: Material(
              color: c.card,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg), side: BorderSide(color: c.inputBorder)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: isDisabled ? null : onPress,
                onHighlightChanged: (v) => pressed.value = v,
                child: SizedBox(
                  height: kTouchTarget,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: Spacing.md,
                    children: loading.value
                        ? [
                            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.primary)),
                            const AppText('Connecting to Google...', variant: TextVariant.label),
                          ]
                        : [const _GoogleMark(), AppText(label, variant: TextVariant.label)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) => const RepaintBoundary(child: CustomPaint(size: Size(20, 20), painter: _GoogleMarkPainter()));
}

/// The four-colour "G" (paths from the RN SVG, viewBox 0 0 24 24).
class _GoogleMarkPainter extends CustomPainter {
  const _GoogleMarkPainter();

  static final _paths = <(Color, Path)>[
    (const Color(0xff4285F4), _p('M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z')),
    (const Color(0xff34A853), _p('M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z')),
    (const Color(0xffFBBC05), _p('M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.06H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.94l2.85-2.22.81-.63z')),
    (const Color(0xffEA4335), _p('M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.06l3.66 2.84c.87-2.6 3.3-4.52 6.16-4.52z')),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    for (final (color, path) in _paths) {
      canvas.drawPath(path, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_GoogleMarkPainter oldDelegate) => false;
}

/// Minimal SVG path-data parser: M/m, L/l, H/h, V/v, C/c, S/s, Z (all the RN Google mark uses).
Path _p(String d) {
  final path = Path();
  final tokens = RegExp(r'[MmLlHhVvCcSsZz]|-?\d*\.?\d+').allMatches(d).map((m) => m.group(0)!).toList();
  var i = 0;
  var cmd = '';
  double cx = 0, cy = 0, sx = 0, sy = 0, px = 0, py = 0;
  double next() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    final t = tokens[i];
    if (RegExp(r'[A-Za-z]').hasMatch(t)) {
      cmd = t;
      i++;
      if (cmd == 'Z' || cmd == 'z') {
        path.close();
        cx = sx;
        cy = sy;
        continue;
      }
    }
    final rel = cmd == cmd.toLowerCase();
    switch (cmd.toUpperCase()) {
      case 'M':
        final x = next(), y = next();
        cx = rel ? cx + x : x;
        cy = rel ? cy + y : y;
        sx = cx;
        sy = cy;
        path.moveTo(cx, cy);
        cmd = rel ? 'l' : 'L';
      case 'L':
        final x = next(), y = next();
        cx = rel ? cx + x : x;
        cy = rel ? cy + y : y;
        path.lineTo(cx, cy);
      case 'H':
        final x = next();
        cx = rel ? cx + x : x;
        path.lineTo(cx, cy);
      case 'V':
        final y = next();
        cy = rel ? cy + y : y;
        path.lineTo(cx, cy);
      case 'C':
        final x1 = next(), y1 = next(), x2 = next(), y2 = next(), x = next(), y = next();
        final ax1 = rel ? cx + x1 : x1, ay1 = rel ? cy + y1 : y1;
        final ax2 = rel ? cx + x2 : x2, ay2 = rel ? cy + y2 : y2;
        cx = rel ? cx + x : x;
        cy = rel ? cy + y : y;
        path.cubicTo(ax1, ay1, ax2, ay2, cx, cy);
        px = ax2;
        py = ay2;
      case 'S':
        final x2 = next(), y2 = next(), x = next(), y = next();
        final ax1 = 2 * cx - px, ay1 = 2 * cy - py;
        final ax2 = rel ? cx + x2 : x2, ay2 = rel ? cy + y2 : y2;
        cx = rel ? cx + x : x;
        cy = rel ? cy + y : y;
        path.cubicTo(ax1, ay1, ax2, ay2, cx, cy);
        px = ax2;
        py = ay2;
      default:
        i++;
    }
    if (cmd.toUpperCase() != 'C' && cmd.toUpperCase() != 'S') {
      px = cx;
      py = cy;
    }
  }
  return path;
}
