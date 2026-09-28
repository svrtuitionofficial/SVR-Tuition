import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lib/device_profile.dart';
import '../theme/theme.dart';
import 'motion.dart';
import 'text.dart';

enum ToastKind { success, error, info }

class ToastItem {
  final int id;
  final ToastKind kind;
  final String title;
  final String? description;
  const ToastItem(this.id, this.kind, this.title, this.description);
}

/// Replaces `sonner` toasts (position top-center, rich colors). Max 3 on screen; errors linger 5s, others 3.5s.
class ToastNotifier extends Notifier<List<ToastItem>> {
  int _counter = 0;

  @override
  List<ToastItem> build() => const [];

  void show(ToastKind kind, String title, [String? description]) {
    final id = ++_counter;
    final keep = state.length > 2 ? state.sublist(state.length - 2) : state;
    state = [...keep, ToastItem(id, kind, title, description)];
    Timer(Duration(milliseconds: kind == ToastKind.error ? 5000 : 3500), () => dismiss(id));
  }

  void dismiss(int id) => state = state.where((t) => t.id != id).toList();
}

final toastItemsProvider = NotifierProvider<ToastNotifier, List<ToastItem>>(ToastNotifier.new);

class ToastApi {
  final ToastNotifier _n;
  const ToastApi(this._n);
  void show(ToastKind kind, String title, [String? description]) => _n.show(kind, title, description);
  void success(String title, [String? description]) => _n.show(ToastKind.success, title, description);
  void error(String title, [String? description]) => _n.show(ToastKind.error, title, description);
  void info(String title, [String? description]) => _n.show(ToastKind.info, title, description);
}

/// `ref.read(toastProvider).success('Saved')`.
final toastProvider = Provider<ToastApi>((ref) => ToastApi(ref.watch(toastItemsProvider.notifier)));

/// Place once above the router in a Stack / Overlay (app.dart). Touches pass through except on the cards.
class ToastHost extends ConsumerWidget {
  const ToastHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(toastItemsProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    // Own layer: the entry animation never invalidates the screen behind it.
    final insets = MediaQuery.paddingOf(context);
    return RepaintBoundary(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          // Side insets: a landscape cutout. Width cap: a toast is a sentence, not a 1280 dp banner.
          padding: EdgeInsets.only(top: insets.top + Spacing.sm, left: insets.left + Spacing.lg, right: insets.right + Spacing.lg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            // Short windows (split screen, landscape phone, keyboard up): the stack is clipped to the window with
            // the newest toast in view, instead of overflowing it. Never scrolls, so drags still reach the page.
            child: SingleChildScrollView(
              reverse: true,
              physics: const NeverScrollableScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: Spacing.sm,
                children: [
                  for (final t in items) _ToastCard(key: ValueKey(t.id), item: t, onDismiss: () => ref.read(toastItemsProvider.notifier).dismiss(t.id)),
                ],
              ),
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
    final perf = ref.watch(perfProvider.select((p) => (motionScale: p.motionScale, shadows: p.shadows, lite: p.level == PerfLevel.lite)));
    final instant = useReducedMotion() || perf.motionScale == 0;
    final controller = useAnimationController(duration: Duration(milliseconds: (420 * perf.motionScale).round()), initialValue: instant ? 1 : 0);
    useEffect(() {
      if (!instant) controller.forward();
      return null;
    }, [controller, instant]);
    final t = useCurved(controller, fluidCurve);

    final (bg, fg, border) = switch (item.kind) {
      ToastKind.success => (isDark ? const Color(0xff052e1c) : Palette.emerald[50]!, isDark ? Palette.emerald[400]! : Palette.emerald[700]!, isDark ? const Color(0xff065f46) : Palette.emerald[200]!),
      ToastKind.error => (isDark ? const Color(0xff3b0a12) : Palette.rose[50]!, isDark ? Palette.rose[400]! : Palette.rose[700]!, isDark ? const Color(0xff9f1239) : Palette.rose[200]!),
      ToastKind.info => (isDark ? const Color(0xff0c2a3a) : Palette.cyan[50]!, isDark ? Palette.cyan[300]! : Palette.cyan[700]!, isDark ? const Color(0xff155e75) : Palette.cyan[200]!),
    };
    final icon = switch (item.kind) {
      ToastKind.success => LucideIcons.circleCheck,
      ToastKind.error => LucideIcons.circleAlert,
      ToastKind.info => LucideIcons.info,
    };

    final card = Transform.translate(
      offset: Offset(0, -20 * (1 - t)),
      child: Container(
        padding: const EdgeInsets.only(left: Spacing.md, top: Spacing.xs, bottom: Spacing.xs),
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(Radii.lg),
          boxShadow: perf.shadows ? Shadows.raised : null,
        ),
        child: Row(
          spacing: Spacing.md,
          children: [
            Icon(icon, size: 20, color: fg),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Capped: an error passed straight through (a stack trace, an HTML page) must not cover the screen.
                    AppText(item.title, variant: TextVariant.label, color: fg, maxLines: 3),
                    if (item.description != null) AppText(item.description!, variant: TextVariant.small, color: fg.withValues(alpha: 0.85), maxLines: 4),
                  ],
                ),
              ),
            ),
            Semantics(
              button: true,
              label: 'Dismiss',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDismiss,
                child: SizedBox(width: 44, height: 44, child: Center(child: Icon(LucideIcons.x, size: 16, color: fg))),
              ),
            ),
          ],
        ),
      ),
    );
    // Lite: slide only. The fade is an offscreen layer for the whole card on every frame of the entrance.
    return Semantics(liveRegion: true, child: perf.lite || t >= 1 ? card : Opacity(opacity: t.clamp(0, 1), child: card));
  }
}
