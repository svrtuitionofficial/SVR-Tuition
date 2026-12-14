import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lib/device_profile.dart';
import '../shell/prompt_coordinator.dart';
import '../theme/theme.dart';
import 'motion.dart';

enum ToastKind { success, error, info }

class ToastItem {
  final int id;
  final ToastKind kind;
  final String title;
  final String? description;
  const ToastItem(this.id, this.kind, this.title, this.description);
}

/// Replaces `sonner` toasts (position top-center, rich dark cards with themed accent badges).
/// Max 2 on screen; errors linger 5s, others 3.5s.
class ToastNotifier extends Notifier<List<ToastItem>> {
  int _counter = 0;

  @override
  List<ToastItem> build() {
    ref.onDispose(_cancelTimers);
    return const [];
  }

  final _timers = <int, Timer>{};

  void _cancelTimers() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }

  void show(ToastKind kind, String title, [String? description]) {
    final id = ++_counter;
    if (state.length > 1) _timers.remove(state.first.id)?.cancel();
    final keep = state.length > 1 ? state.sublist(state.length - 1) : state;
    state = [...keep, ToastItem(id, kind, title, description)];
    _timers[id] = Timer(Duration(milliseconds: kind == ToastKind.error ? 5000 : 3500), () => dismiss(id));
  }

  void dismiss(int id) {
    _timers.remove(id)?.cancel();
    state = state.where((t) => t.id != id).toList();
  }

  void dismissAll() {
    _cancelTimers();
    state = const [];
  }
}

final toastItemsProvider = NotifierProvider<ToastNotifier, List<ToastItem>>(ToastNotifier.new);

class ToastApi {
  final ToastNotifier _n;
  const ToastApi(this._n);
  void show(ToastKind kind, String title, [String? description]) => _n.show(kind, title, description);
  void success(String title, [String? description]) => _n.show(ToastKind.success, title, description);
  void error(String title, [String? description]) => _n.show(ToastKind.error, title, description);
  void info(String title, [String? description]) => _n.show(ToastKind.info, title, description);
  void dismissAll() => _n.dismissAll();
}

/// `ref.read(toastProvider).success('Saved')`.
final toastProvider = Provider<ToastApi>((ref) => ToastApi(ref.watch(toastItemsProvider.notifier)));

/// Place once above the router in a Stack / Overlay (app.dart). Touches pass through except on the cards.
class ToastHost extends ConsumerWidget {
  const ToastHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // If a modal sheet is actively capturing user attention, do not render toasts above its backdrop.
    final activePrompt = ref.watch(promptCoordinatorProvider);
    if (activePrompt == ActivePrompt.biometricSheet) return const SizedBox.shrink();

    final items = ref.watch(toastItemsProvider);
    if (items.isEmpty) return const SizedBox.shrink();

    final insets = MediaQuery.paddingOf(context);
    // Own layer: the entry animation never invalidates the screen behind it.
    return RepaintBoundary(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(
            top: insets.top + Spacing.md,
            left: Spacing.lg,
            right: Spacing.lg,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: Spacing.sm,
              children: [
                for (final t in items)
                  _ToastCard(
                    key: ValueKey(t.id),
                    item: t,
                    onDismiss: () => ref.read(toastItemsProvider.notifier).dismiss(t.id),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToastCard extends HookConsumerWidget {
  final ToastItem item;
  final VoidCallback onDismiss;
  const _ToastCard({super.key, required this.item, required this.onDismiss});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final perf = ref.watch(perfProvider.select((p) => (motionScale: p.motionScale, shadows: p.shadows)));
    final instant = useReducedMotion() || perf.motionScale == 0;
    final controller = useAnimationController(
      duration: Duration(milliseconds: (380 * perf.motionScale).round()),
      initialValue: instant ? 1 : 0,
    );
    useEffect(() {
      if (!instant) controller.forward();
      return null;
    }, [controller, instant]);
    final t = useCurved(controller, fluidCurve);

    final (accentColor, iconData) = switch (item.kind) {
      ToastKind.success => (isDark ? (Palette.emerald[400] ?? const Color(0xFF34D399)) : (Palette.emerald[600] ?? const Color(0xFF059669)), LucideIcons.check),
      ToastKind.error => (isDark ? (Palette.rose[400] ?? const Color(0xFFFB7185)) : (Palette.rose[600] ?? const Color(0xFFE11D48)), LucideIcons.circleAlert),
      ToastKind.info => (isDark ? (Palette.cyan[400] ?? const Color(0xFF22D3EE)) : (Palette.cyan[600] ?? const Color(0xFF0891B2)), LucideIcons.info),
    };

    final iconBg = switch (item.kind) {
      ToastKind.success => isDark ? const Color(0xFF064E3B).withValues(alpha: 0.5) : (Palette.emerald[100] ?? const Color(0xFFD1FAE5)),
      ToastKind.error => isDark ? const Color(0xFF7F1D1D).withValues(alpha: 0.5) : (Palette.rose[100] ?? const Color(0xFFFFE4E6)),
      ToastKind.info => isDark ? const Color(0xFF164E63).withValues(alpha: 0.5) : (Palette.cyan[100] ?? const Color(0xFFCFFAFE)),
    };

    final cardBg = isDark ? const Color(0xFF131D31) : Palette.white;
    final cardBorder = isDark
        ? (item.kind == ToastKind.success
            ? (Palette.emerald[500] ?? const Color(0xFF10B981)).withValues(alpha: 0.3)
            : item.kind == ToastKind.error
                ? (Palette.rose[500] ?? const Color(0xFFF43F5E)).withValues(alpha: 0.3)
                : const Color(0xFF24324D))
        : (item.kind == ToastKind.success
            ? (Palette.emerald[300] ?? const Color(0xFF6EE7B7))
            : item.kind == ToastKind.error
                ? (Palette.rose[300] ?? const Color(0xFFFDA4AF))
                : (Palette.slate[200] ?? const Color(0xFFE2E8F0)));

    return Dismissible(
      key: ValueKey(item.id),
      direction: DismissDirection.up,
      onDismissed: (_) => onDismiss(),
      child: Semantics(
        liveRegion: true,
        child: Opacity(
          opacity: t.clamp(0, 1),
          child: Transform.translate(
            offset: Offset(0, -16 * (1 - t)),
            child: Material(
              type: MaterialType.transparency,
              textStyle: const TextStyle(decoration: TextDecoration.none),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm + 2),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(Radii.xl),
                  border: Border.all(color: cardBorder, width: 1.2),
                  boxShadow: perf.shadows
                      ? [
                          BoxShadow(
                            color: isDark ? const Color(0x66000000) : const Color(0x1F0F172A),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  spacing: Spacing.md,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: iconBg,
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(color: accentColor.withValues(alpha: 0.3), width: 1),
                      ),
                      child: Center(
                        child: Icon(iconData, size: 17, color: accentColor),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style: TextStyle(
                              fontSize: FontSizes.sm,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Palette.white : Palette.slate[900],
                              decoration: TextDecoration.none,
                            ),
                          ),
                          if (item.description != null && item.description!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                item.description!,
                                style: TextStyle(
                                  fontSize: FontSizes.xs,
                                  fontWeight: FontWeight.w400,
                                  color: isDark ? Palette.slate[300] : Palette.slate[600],
                                  height: 1.3,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Semantics(
                      button: true,
                      label: 'Dismiss',
                      child: InkWell(
                        onTap: onDismiss,
                        borderRadius: BorderRadius.circular(Radii.full),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            LucideIcons.x,
                            size: 15,
                            color: isDark ? Palette.slate[400] : Palette.slate[500],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
