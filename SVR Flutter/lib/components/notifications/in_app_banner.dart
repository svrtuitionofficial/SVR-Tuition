import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../lib/push.dart' show ForegroundPush;
import '../../navigation/router.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

OverlayEntry? _current;
Timer? _hide;

void _remove() {
  _hide?.cancel();
  _hide = null;
  _current?.remove();
  _current = null;
}

({IconData icon, Color color}) _channelStyle(String channel) => switch (channel) {
  'chat' => (icon: LucideIcons.messageSquare, color: Palette.rose[500]!),
  'attendance' => (icon: LucideIcons.userCheck, color: Palette.teal[500]!),
  'academic' => (icon: LucideIcons.bookOpen, color: Palette.violet[500]!),
  'fees' => (icon: LucideIcons.indianRupee, color: Palette.orange[500]!),
  _ => (icon: LucideIcons.bell, color: Palette.indigo[500]!),
};

/// Heads-up card for a push that arrived while the app is open (replaces the duplicate system notification).
/// One at a time; tap opens the push's link through the normal deep-link routing, swipe up or wait to hide.
/// Skipped when the user is already on the screen the push links to.
void showInAppBanner(ForegroundPush push) {
  final nav = rootNavigatorKey.currentState;
  final ctx = rootNavigatorKey.currentContext;
  if (nav == null || ctx == null || (push.title == null && push.body == null)) return;
  final url = push.url;
  if (url != null && url.isNotEmpty) {
    try {
      final here = GoRouter.of(ctx).routerDelegate.currentConfiguration.uri.path;
      if (Uri.parse(url.startsWith('/') ? url : '/$url').path == here) return;
    } catch (_) {}
  }
  _remove();
  final entry = OverlayEntry(
    builder: (_) => _Banner(push: push, onClose: _remove),
  );
  _current = entry;
  nav.overlay?.insert(entry);
  haptics.lightClick();
  _hide = Timer(const Duration(milliseconds: 4500), _remove);
}

class _Banner extends ConsumerStatefulWidget {
  final ForegroundPush push;
  final VoidCallback onClose;
  const _Banner({required this.push, required this.onClose});

  @override
  ConsumerState<_Banner> createState() => _BannerState();
}

class _BannerState extends ConsumerState<_Banner> with SingleTickerProviderStateMixin {
  late final AnimationController _in;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    final scale = perfBudget.motionScale;
    _in = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (260 * scale).round()),
      value: scale == 0 || perfBudget.level == PerfLevel.lite ? 1 : 0,
    )..forward();
    _slide = Tween(begin: const Offset(0, -0.4), end: Offset.zero).animate(CurvedAnimation(parent: _in, curve: Curves.easeOutCubic));
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  void _open() {
    widget.onClose();
    openWebPath(ref, widget.push.url);
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(colorsProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final style = _channelStyle(widget.push.channel);
    final top = MediaQuery.paddingOf(context).top + Spacing.sm;
    final card = Material(
      type: MaterialType.transparency,
      child: Semantics(
        liveRegion: true,
        button: true,
        label: 'Notification: ${widget.push.title ?? ''}. ${widget.push.body ?? ''}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _open,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -100) widget.onClose();
          },
          child: Container(
            constraints: const BoxConstraints(maxWidth: 560, minHeight: 56),
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: BorderRadius.circular(Radii.xl),
              border: Border.all(color: c.cardBorder),
              boxShadow: shadows ? const [BoxShadow(color: Color(0x290f172a), blurRadius: 18, offset: Offset(0, 6))] : null,
            ),
            child: Row(
              spacing: Spacing.md,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: style.color, borderRadius: BorderRadius.circular(Radii.md)),
                  child: Icon(style.icon, size: 18, color: Palette.white),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      if (widget.push.title != null) AppText(widget.push.title!, variant: TextVariant.label, fontWeight: FontWeight.w800, maxLines: 1),
                      if (widget.push.body != null) AppText(widget.push.body!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                    ],
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Dismiss notification',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onClose,
                    child: SizedBox.square(
                      dimension: kTouchTarget,
                      child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Positioned(
      top: top,
      left: Spacing.md,
      right: Spacing.md,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: FadeTransition(
            opacity: _in,
            child: SlideTransition(position: _slide, child: card),
          ),
        ),
      ),
    );
  }
}
