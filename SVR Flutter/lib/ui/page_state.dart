import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/retry.dart';
import '../lib/device_profile.dart';
import '../theme/theme.dart';
import 'button.dart';
import 'motion.dart';
import 'text.dart';

class LoadingState extends HookConsumerWidget {
  final String label;
  const LoadingState({super.key, this.label = 'Loading…'});

  /// Added under the spinner once a load has run for [slowAfter]: on a 2G link (requests are capped at 30 s)
  /// the user should read "slow", not "frozen".
  static const slowHint = 'Still loading. Your connection seems slow.';
  static const slowAfter = Duration(seconds: 8);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final slow = useState(false);
    useEffect(() {
      final timer = Timer(slowAfter, () => slow.value = true);
      return timer.cancel;
    }, const []);
    final isDark = ref.watch(isDarkProvider);
    final perf = ref.watch(perfProvider.select((p) => (decorativeMotion: p.decorativeMotion, shadows: p.shadows)));
    // The breathing halo is decorative: static frame on lite / reduce-motion (no ticker running).
    final reduced = useReducedMotion() || !perf.decorativeMotion;
    final controller = useAnimationController(duration: const Duration(milliseconds: 900));
    useEffect(() {
      if (reduced) return null;
      controller.repeat(reverse: true);
      return controller.stop;
    }, [controller, reduced]);
    final curved = useMemoized(() => CurvedAnimation(parent: controller, curve: Curves.easeInOut), [controller]);
    useEffect(() => curved.dispose, [curved]);

    return Semantics(
      label: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 220),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(Spacing.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Own layer: the spinner repaints every frame; only the halo rebuilds per tick (alpha in the colour,
                // no Opacity layer), not the whole loading state.
                RepaintBoundary(
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        AnimatedBuilder(
                          animation: curved,
                          builder: (_, _) => Transform.scale(
                            scale: 0.95 + 0.15 * curved.value,
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: c.primary.withValues(alpha: c.primary.a * (0.12 + 0.16 * curved.value)),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: isDark ? c.card : Palette.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[100]!),
                            boxShadow: perf.shadows ? Shadows.card : null,
                          ),
                          child: Center(
                            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: c.primary)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.md),
                  child: AppText(
                    label,
                    variant: TextVariant.caption,
                    tone: TextTone.muted,
                    style: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.2),
                  ),
                ),
                if (slow.value)
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.xs),
                    child: Semantics(liveRegion: true, child: const AppText(slowHint, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedBorderPainter(this.color, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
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
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color || old.radius != radius;
}

/// Dashed-border card shared by Empty / Error states.
class _StateBox extends ConsumerWidget {
  final List<Widget> children;
  const _StateBox({required this.children});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return RepaintBoundary(
      child: CustomPaint(
        painter: _DashedBorderPainter(c.border, Radii.xl),
        child: Container(
          padding: const EdgeInsets.all(Spacing.xxl),
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.xl)),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

Widget _iconWrap(Color bg, Widget icon) => Container(
  width: 56,
  height: 56,
  margin: const EdgeInsets.only(bottom: Spacing.md),
  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
  child: Center(child: icon),
);

class EmptyState extends ConsumerWidget {
  final String title;
  final String? description;
  final Widget? icon;
  final VoidCallback? action;
  final String? actionLabel;
  const EmptyState({super.key, required this.title, this.description, this.icon, this.action, this.actionLabel});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Reveal(
      from: 10,
      scaleFrom: 0.97,
      child: _StateBox(
        children: [
          _iconWrap(c.muted, icon ?? Icon(LucideIcons.inbox, size: 26, color: c.mutedForeground)),
          AppText(title, variant: TextVariant.subheading, textAlign: TextAlign.center, fontWeight: FontWeight.w700),
          if (description != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: AppText(description!, variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
            ),
          if (action != null && actionLabel != null)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.md),
              child: AppButton(title: actionLabel, variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: action),
            ),
        ],
      ),
    );
  }
}

class ErrorState extends ConsumerWidget {
  final Object? error;
  final VoidCallback? onRetry;
  final String? title;
  const ErrorState({super.key, this.error, this.onRetry, this.title});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final offline = isNetworkError(error);
    final message = error == null
        ? 'Something went wrong.'
        : error is String
        ? error as String
        : errorMessage(error);
    return Reveal(
      from: 10,
      scaleFrom: 0.97,
      child: _StateBox(
        children: [
          _iconWrap(
            offline ? const Color.fromRGBO(245, 158, 11, 0.15) : const Color.fromRGBO(244, 63, 94, 0.12),
            offline ? Icon(LucideIcons.wifiOff, size: 26, color: c.warning) : Icon(LucideIcons.triangleAlert, size: 26, color: c.destructive),
          ),
          AppText(
            title ?? (offline ? 'You appear to be offline' : 'Unable to load'),
            variant: TextVariant.subheading,
            textAlign: TextAlign.center,
            fontWeight: FontWeight.w700,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: AppText(
              offline ? 'Check your internet connection and try again.' : message,
              variant: TextVariant.caption,
              tone: TextTone.muted,
              textAlign: TextAlign.center,
            ),
          ),
          if (onRetry != null)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.md),
              child: AppButton(
                title: 'Try again',
                variant: ButtonVariant.outline,
                size: ButtonSize.sm,
                onPressed: onRetry,
                icon: Icon(LucideIcons.refreshCw, size: 16, color: c.foreground),
              ),
            ),
        ],
      ),
    );
  }
}

/// Renders loading / error / empty / content in the standard order.
class DataState<T> extends StatelessWidget {
  final bool loading;
  final Object? error;
  final T? data;
  final bool Function(T data)? isEmpty;
  final Widget? empty;
  final VoidCallback? onRetry;
  final Widget Function(T data) builder;
  final Widget? loader;

  const DataState({
    super.key,
    required this.loading,
    this.error,
    required this.data,
    this.isEmpty,
    this.empty,
    this.onRetry,
    required this.builder,
    this.loader,
  });

  static bool _blank(Object? d) => d == null || (d is List && d.isEmpty);

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (loading && _blank(d)) return loader ?? const LoadingState();
    if (error != null && _blank(d)) return ErrorState(error: error, onRetry: onRetry);
    final emptyNow = d == null ? isEmpty == null : (isEmpty != null ? isEmpty!(d) : (d is List && d.isEmpty));
    if (emptyNow || d == null) return empty ?? const EmptyState(title: 'Nothing here yet');
    return builder(d);
  }
}
