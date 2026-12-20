import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../lib/device_profile.dart';
import '../lib/device_tier.dart';
import '../lib/haptics.dart';

bool? _reducedMotionOverride;

/// Honour the OS "reduce motion" setting: animations collapse to their end state. Live from the platform;
/// `setReducedMotion(true)` forces it (tests / settings).
bool get prefersReducedMotion => _reducedMotionOverride ?? WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;

void setReducedMotion(bool? value) => _reducedMotionOverride = value;

/// Hook flavour: also reacts to `MediaQuery.disableAnimations` from the widget tree.
bool useReducedMotion() => MediaQuery.disableAnimationsOf(useContext()) || prefersReducedMotion;

/// Live [PerfBudget] for plain hooks (no `ref`). Widgets use `ref.watch(perfProvider)` directly.
PerfBudget usePerf() {
  final container = ProviderScope.containerOf(useContext());
  final budget = useState(container.read(perfProvider));
  useEffect(() {
    final sub = container.listen<PerfBudget>(perfProvider, (_, b) => budget.value = b);
    return sub.close;
  }, [container]);
  return budget.value;
}

/// Duration/delay budget scaled by device tier (low-end phones get shorter, less staggered motion).
int ms(int base) => (base * motionScale).round();

/// Smooth Apple/Material deceleration curve (cubic-bezier(0.16, 1, 0.3, 1)).
const fluidCurve = Cubic(0.16, 1, 0.3, 1);

enum RevealDirection { up, down, left, right, none }

// Rows of lazily built lists unmount off-screen and mount again on scroll-back: an entrance keyed with
// [Reveal.once] plays once, not every time the row re-enters the viewport. Revisiting later animates again.
final _revealedAt = <Object, int>{};
const _revealMemoryMs = 5 * 60 * 1000;

bool _alreadyRevealed(Object key) {
  final now = DateTime.now().millisecondsSinceEpoch;
  // Insertion-ordered LRU. A large scroll should never scan every key for each row.
  final seen = _revealedAt.remove(key);
  if (_revealedAt.length >= 600) _revealedAt.remove(_revealedAt.keys.first);
  _revealedAt[key] = now;
  return seen != null && now - seen < _revealMemoryMs;
}

/// Organic fade + subtle scale + directional slide on mount.
class Reveal extends HookConsumerWidget {
  final Widget child;
  final int delay;
  final double from;
  final double scaleFrom;
  final RevealDirection direction;
  final int? duration;
  /// Stable identity (e.g. `'hw-$id'`) for rows inside builder lists: skip the entrance when this row was
  /// revealed moments ago and is only scrolling back into view.
  final Object? once;

  const Reveal({
    super.key,
    required this.child,
    this.delay = 0,
    this.from = 12,
    this.scaleFrom = 0.98,
    this.direction = RevealDirection.up,
    this.duration,
    this.once,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perf = ref.watch(perfProvider.select((p) => (motionScale: p.motionScale)));
    final repeat = useMemoized(() => once != null && _alreadyRevealed(once!), [once]);
    final instant = useReducedMotion() || repeat || perf.motionScale == 0;
    int scaled(int base) => (base * perf.motionScale).round();
    final controller = useAnimationController(
      duration: Duration(milliseconds: scaled(duration ?? 300)),
      initialValue: instant ? 1 : 0,
    );
    useEffect(() {
      if (instant) {
        controller.value = 1;
        return null;
      }
      if (controller.isCompleted) return null;
      if (delay <= 0) {
        controller.forward();
        return null;
      }
      final timer = Timer(Duration(milliseconds: scaled(delay)), () {
        if (!controller.isCompleted) controller.forward();
      });
      return timer.cancel;
    }, [controller, delay, instant]);

    final curved = useMemoized(() => CurvedAnimation(parent: controller, curve: fluidCurve), [controller]);
    useEffect(() => curved.dispose, [curved]);

    if (instant) return child;

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: curved,
        builder: (context, staticChild) {
          final t = curved.value.clamp(0.0, 1.0);
          final offset = switch (direction) {
            RevealDirection.up => Offset(0, from * (1 - t)),
            RevealDirection.down => Offset(0, -from * (1 - t)),
            RevealDirection.left => Offset(from * (1 - t), 0),
            RevealDirection.right => Offset(-from * (1 - t), 0),
            RevealDirection.none => Offset.zero,
          };
          return _RevealPaint(
            opacity: t,
            offset: offset,
            scale: scaleFrom < 1 ? scaleFrom + (1 - scaleFrom) * t : 1.0,
            child: staticChild,
          );
        },
        child: child,
      ),
    );
  }
}

class _RevealPaint extends SingleChildRenderObjectWidget {
  final double opacity;
  final Offset offset;
  final double scale;
  const _RevealPaint({required this.opacity, required this.offset, required this.scale, super.child});

  @override
  _RenderReveal createRenderObject(BuildContext context) => _RenderReveal()..set(opacity, offset, scale);

  @override
  void updateRenderObject(BuildContext context, _RenderReveal renderObject) => renderObject.set(opacity, offset, scale);
}

/// Opacity + translate + centre-scale while animating; at rest it paints the child straight through with no
/// layer at all (an OpacityLayer stays composited even at 1.0).
class _RenderReveal extends RenderProxyBox {
  double _opacity = 1;
  Offset _offset = Offset.zero;
  double _scale = 1;

  bool get _animating => _opacity < 1 || _offset != Offset.zero || _scale != 1;

  void set(double opacity, Offset offset, double scale) {
    if (opacity == _opacity && offset == _offset && scale == _scale) return;
    final was = _animating;
    _opacity = opacity;
    _offset = offset;
    _scale = scale;
    if (was != _animating) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  Matrix4 get _transform {
    final c = size.center(Offset.zero);
    return Matrix4.translationValues(_offset.dx + c.dx, _offset.dy + c.dy, 0)
      ..scaleByDouble(_scale, _scale, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _animating;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    if (!_animating) {
      layer = null;
      context.paintChild(child, offset);
      return;
    }
    final alpha = Color.getAlphaFromOpacity(_opacity);
    if (alpha == 0) {
      layer = null;
      return;
    }
    layer = context.pushOpacity(
      offset,
      alpha,
      (ctx, o) => ctx.pushTransform(true, o, _transform, (ctx2, o2) => ctx2.paintChild(child, o2)),
      oldLayer: layer as OpacityLayer?,
    );
  }

  // ponytail: hit tests ignore the ≤12px entrance offset for its ~300ms; taps land where the row will rest.
  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_animating) transform.multiply(_transform);
  }
}

/// Staggers sibling children by incrementing delay per item. Renders as a Column; use `Stagger.wrap(...)`
/// to get the wrapped widgets for an existing Column / ListView instead.
class Stagger extends StatelessWidget {
  final List<Widget> children;
  final int step;
  final int initialDelay;
  final double from;
  final double scaleFrom;
  final double spacing;
  final CrossAxisAlignment crossAxisAlignment;

  const Stagger({
    super.key,
    required this.children,
    this.step = 45,
    this.initialDelay = 0,
    this.from = 10,
    this.scaleFrom = 0.98,
    this.spacing = 0,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
  });

  /// Past the tier's budget items mount plainly: a 40-row stagger is 40 animation nodes on a 2 GB phone.
  static List<Widget> wrap(List<Widget> children, {int step = 45, int initialDelay = 0, double from = 10, double scaleFrom = 0.98}) => [
        for (var i = 0; i < children.length; i++)
          i < staggerLimit
              ? Reveal(key: children[i].key ?? ValueKey('stagger-$i'), delay: initialDelay + i * step, from: from, scaleFrom: scaleFrom, child: children[i])
              : children[i],
      ];

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAxisAlignment,
        spacing: spacing,
        children: wrap(children, step: step, initialDelay: initialDelay, from: from, scaleFrom: scaleFrom),
      );
}

/// Pressable with a fluid spring scale-down on press and tactile haptic response.
class Tap extends HookConsumerWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool haptic;
  final bool enabled;
  final String? semanticsLabel;
  final HitTestBehavior behavior;
  /// Android: paint a Material ink splash (RN `android_ripple`) inside the scaled child, clipped to [borderRadius].
  final bool ripple;
  final BorderRadius? borderRadius;

  const Tap({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.scale = 0.97,
    this.haptic = true,
    this.enabled = true,
    this.semanticsLabel,
    this.behavior = HitTestBehavior.opaque,
    this.ripple = false,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perf = ref.watch(perfProvider.select((p) => (motionScale: p.motionScale, ripples: p.ripples, haptics: p.haptics)));
    final reduced = useReducedMotion() || perf.motionScale == 0;
    final pressed = useState(false);
    final active = enabled && onTap != null;
    final down = pressed.value && !reduced;
    final ink = ripple && perf.ripples;
    void fire() {
      if (haptic && perf.haptics) haptics.lightClick();
      onTap!();
    }

    // Scale only: an AnimatedOpacity press-dim is a composited repaint boundary even at rest (alpha 255),
    // i.e. one extra layer per Tap on every card, tile and chip.
    final body = AnimatedScale(
      scale: down ? scale : 1,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      child: ink
          ? Material(
              type: MaterialType.transparency,
              borderRadius: borderRadius,
              clipBehavior: borderRadius == null ? Clip.none : Clip.antiAlias,
              child: InkWell(
                borderRadius: borderRadius,
                onTap: active ? fire : null,
                onLongPress: active ? onLongPress : null,
                onHighlightChanged: active ? (v) => pressed.value = v : null,
                highlightColor: Colors.transparent,
                child: child,
              ),
            )
          : child,
    );
    return Semantics(
      button: true,
      label: semanticsLabel,
      enabled: active,
      child: ink
          ? body
          : GestureDetector(
              behavior: behavior,
              onTapDown: active ? (_) => pressed.value = true : null,
              onTapUp: active ? (_) => pressed.value = false : null,
              onTapCancel: active ? () => pressed.value = false : null,
              onTap: active ? fire : null,
              onLongPress: active ? onLongPress : null,
              child: body,
            ),
    );
  }
}

/// One CurvedAnimation per controller. `useAnimation(CurvedAnimation(...))` written inline hands the hook a
/// new listenable identity every build, so it unsubscribed and re-subscribed on every frame of the animation
/// and never disposed the previous curve.
double useCurved(AnimationController controller, Curve curve) {
  final curved = useMemoized(() => CurvedAnimation(parent: controller, curve: curve), [controller, curve]);
  useEffect(() => curved.dispose, [curved]);
  return useAnimation(curved);
}

/// Subtle breathing pulse animation (ideal for live alerts, online dots, badge indicators).
/// Static (no ticker at all) when the budget has no decorative motion or the OS asks for reduced motion.
class Pulse extends HookConsumerWidget {
  final Widget child;
  final double minScale, maxScale, minOpacity, maxOpacity;
  final int duration;

  const Pulse({
    super.key,
    required this.child,
    this.minScale = 0.92,
    this.maxScale = 1.08,
    this.minOpacity = 0.75,
    this.maxOpacity = 1,
    this.duration = 1800,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final decorativeMotion = ref.watch(perfProvider.select((p) => p.decorativeMotion));
    if (useReducedMotion() || !decorativeMotion) return child;
    return _PulseLoop(minScale: minScale, maxScale: maxScale, minOpacity: minOpacity, maxOpacity: maxOpacity, duration: duration, child: child);
  }
}

class _PulseLoop extends HookWidget {
  final Widget child;
  final double minScale, maxScale, minOpacity, maxOpacity;
  final int duration;
  const _PulseLoop({required this.child, required this.minScale, required this.maxScale, required this.minOpacity, required this.maxOpacity, required this.duration});

  @override
  Widget build(BuildContext context) {
    final controller = useAnimationController(duration: Duration(milliseconds: duration ~/ 2));
    useEffect(() {
      controller.repeat(reverse: true);
      return controller.stop;
    }, [controller, duration]);
    final t = useCurved(controller, Curves.easeInOut);
    return Transform.scale(
      scale: minScale + (maxScale - minScale) * t,
      child: Opacity(opacity: minOpacity + (maxOpacity - minOpacity) * t, child: child),
    );
  }
}

/// Animates 0 → target once on mount / whenever target changes (dashboard stat numbers).
/// Returns the untouched [target] (possibly fractional, like RN `useState(skip ? target : 0)`) when skipped,
/// else the rounded in-flight value.
num useCountUp(num target, {int duration = 650}) {
  final perf = usePerf();
  // Lite phones and reduce-motion users see the number directly.
  final skip = useReducedMotion() || perf.motionScale == 0 || perf.level == PerfLevel.lite;
  final controller = useAnimationController(duration: Duration(milliseconds: (duration * perf.motionScale).round()));
  useEffect(() {
    if (skip) {
      controller.value = 1;
    } else {
      controller.forward(from: 0);
    }
    return null;
  }, [target, duration, skip]);
  final t = useCurved(controller, fluidCurve);
  return skip ? target : (t * target).round();
}
