import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../lib/device_profile.dart';
import '../theme/theme.dart';
import 'motion.dart';

// One ticker per visible group. Painting the pulse bypasses per-frame widget builds.
class _PulseScope extends InheritedWidget {
  final Animation<double>? animation;
  const _PulseScope({required this.animation, required super.child});

  @override
  bool updateShouldNotify(_PulseScope oldWidget) => oldWidget.animation != animation;
}

class _SkeletonGroup extends HookConsumerWidget {
  final Widget child;
  const _SkeletonGroup({required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reduced = useReducedMotion();
    final animate = ref.watch(perfProvider.select((p) => p.decorativeMotion)) && !reduced;
    if (context.dependOnInheritedWidgetOfExactType<_PulseScope>() != null) return child;
    if (!animate) return _PulseScope(animation: null, child: child);
    return _PulsingGroup(child: child);
  }
}

class _PulsingGroup extends HookWidget {
  final Widget child;
  const _PulsingGroup({required this.child});

  @override
  Widget build(BuildContext context) {
    final controller = useAnimationController(duration: const Duration(milliseconds: 800));
    useEffect(() {
      controller.repeat(reverse: true);
      return controller.stop;
    }, [controller]);
    return RepaintBoundary(
      child: _PulseScope(animation: controller, child: child),
    );
  }
}

class _BlockPainter extends CustomPainter {
  final Animation<double>? pulse;
  final Color color;
  final double radius;
  _BlockPainter(this.pulse, this.color, this.radius) : super(repaint: pulse);

  @override
  void paint(Canvas canvas, Size size) {
    final alpha = 0.45 + 0.45 * Curves.easeInOut.transform(pulse?.value ?? 0);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)), Paint()..color = color.withValues(alpha: color.a * alpha));
  }

  @override
  bool shouldRepaint(_BlockPainter old) => pulse != old.pulse || color != old.color || radius != old.radius;
}

/// Pulsing placeholder block. [width] null = full width; [widthFactor] = RN percentage width.
class Skeleton extends ConsumerWidget {
  final double? width;
  final double? widthFactor;
  final double height;
  final double radius;
  const Skeleton({super.key, this.width, this.widthFactor, this.height = 16, this.radius = Radii.sm});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = context.dependOnInheritedWidgetOfExactType<_PulseScope>();
    if (scope == null) {
      return _SkeletonGroup(
        child: Skeleton(width: width, widthFactor: widthFactor, height: height, radius: radius),
      );
    }
    final color = ref.watch(colorsProvider).muted;
    final box = SizedBox(
      width: width ?? (widthFactor == null ? double.infinity : null),
      height: height,
      child: CustomPaint(painter: _BlockPainter(scope.animation, color, radius)),
    );
    if (widthFactor == null) return box;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) {
          return Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 140, child: box),
          );
        }
        return Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(widthFactor: widthFactor, child: box),
        );
      },
    );
  }
}

class _SkeletonBox extends ConsumerWidget {
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  const _SkeletonBox({required this.child, this.padding = const EdgeInsets.all(Spacing.lg), this.radius = Radii.xl});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: c.card,
        border: Border.all(color: c.cardBorder),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }
}

class SkeletonCard extends StatelessWidget {
  final int lines;
  const SkeletonCard({super.key, this.lines = 3});

  @override
  Widget build(BuildContext context) => _SkeletonGroup(
    child: _SkeletonBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Skeleton(widthFactor: 0.55, height: 18),
          for (var i = 0; i < lines; i++)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Skeleton(widthFactor: i.isOdd ? 0.75 : 0.9),
            ),
        ],
      ),
    ),
  );
}

class SkeletonList extends StatelessWidget {
  final int count;
  final int lines;
  const SkeletonList({super.key, this.count = 4, this.lines = 2});

  @override
  Widget build(BuildContext context) => _SkeletonGroup(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [for (var i = 0; i < count; i++) SkeletonCard(lines: lines)],
    ),
  );
}

/// Specialized skeleton layout for Student Attendance Screen.
class SkeletonAttendance extends StatelessWidget {
  const SkeletonAttendance({super.key});

  @override
  Widget build(BuildContext context) => _SkeletonGroup(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // Banner
        _SkeletonBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.md,
            children: [
              const Skeleton(widthFactor: 0.4, height: 14),
              const Skeleton(widthFactor: 0.65, height: 22),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: Row(
                  spacing: Spacing.lg,
                  children: [
                    const Skeleton(width: 96, height: 96, radius: 48),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Spacing.sm,
                        children: const [Skeleton(widthFactor: 0.8, height: 20), Skeleton(widthFactor: 0.6, height: 14)],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Grid tiles
        Row(
          spacing: Spacing.sm,
          children: [
            for (var i = 0; i < 4; i++)
              const Expanded(
                child: _SkeletonBox(
                  padding: EdgeInsets.all(Spacing.md),
                  radius: Radii.lg,
                  child: Column(spacing: 6, children: [Skeleton(width: 32, height: 22), Skeleton(width: 44, height: 12)]),
                ),
              ),
          ],
        ),
        // Search and filter
        const Skeleton(height: 46, radius: Radii.lg),
        const Row(
          spacing: Spacing.sm,
          children: [
            Skeleton(width: 72, height: 36, radius: Radii.full),
            Skeleton(width: 76, height: 36, radius: Radii.full),
            Skeleton(width: 68, height: 36, radius: Radii.full),
          ],
        ),
        // Rows
        for (var i = 0; i < 3; i++)
          const _SkeletonBox(
            padding: EdgeInsets.all(Spacing.md),
            radius: Radii.lg,
            child: Row(
              spacing: Spacing.md,
              children: [
                Skeleton(width: 40, height: 40, radius: Radii.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [Skeleton(widthFactor: 0.6, height: 16), Skeleton(widthFactor: 0.4, height: 12)],
                  ),
                ),
                Skeleton(width: 64, height: 24, radius: Radii.full),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Specialized skeleton layout for Student Payments Screen.
class SkeletonPayments extends StatelessWidget {
  const SkeletonPayments({super.key});

  @override
  Widget build(BuildContext context) => _SkeletonGroup(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // 3 summary cards
        Row(
          spacing: Spacing.sm,
          children: [
            for (var i = 0; i < 3; i++)
              const Expanded(
                child: _SkeletonBox(
                  padding: EdgeInsets.all(Spacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      Skeleton(width: 28, height: 28, radius: 14),
                      Padding(padding: EdgeInsets.only(top: 4), child: Skeleton(widthFactor: 0.5, height: 12)),
                      Skeleton(widthFactor: 0.85, height: 18),
                    ],
                  ),
                ),
              ),
          ],
        ),
        // Year filter
        const Skeleton(height: 48, radius: Radii.lg),
        // Receipt cards
        for (var i = 0; i < 3; i++)
          const _SkeletonBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: Skeleton(widthFactor: 0.45, height: 18)),
                    SizedBox(width: Spacing.sm),
                    Skeleton(width: 70, height: 22, radius: Radii.full),
                  ],
                ),
                Skeleton(widthFactor: 0.35, height: 14),
                Skeleton(widthFactor: 0.6, height: 14),
              ],
            ),
          ),
      ],
    ),
  );
}
