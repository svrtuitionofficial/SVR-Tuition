import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../hooks/use_layout.dart';
import '../theme/theme.dart';

/// Screen wrapper: safe-area aware, keyboard aware, pull-to-refresh, consistent padding.
/// Top inset is handled by the AppBar, so only bottom padding is added here. The child is typically a
/// `Column(spacing: Spacing.md, crossAxisAlignment: stretch, ...)`.
class AppScreen extends HookConsumerWidget {
  final Widget child;

  /// Scrollable content (default). Use `scroll: false` when the screen renders its own ListView.
  final bool scroll;

  /// Return the refresh future so the pull spinner stays until the data has actually reloaded.
  final Future<void> Function()? onRefresh;
  final bool refreshing;
  final bool padded;

  /// Extra bottom inset (e.g. when a sticky footer is rendered).
  final double bottomInset;
  final EdgeInsets? contentPadding;
  final ScrollController? controller;
  final bool keyboard;
  final Color? backgroundColor;

  const AppScreen({
    super.key,
    required this.child,
    this.scroll = true,
    this.onRefresh,
    this.refreshing = false,
    this.padded = true,
    this.bottomInset = 0,
    this.contentPadding,
    this.controller,
    this.keyboard = true,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final layout = useLayout();
    final insets = MediaQuery.paddingOf(context);
    final safeBottom = insets.bottom;
    final keyboardInset = keyboard ? MediaQuery.viewInsetsOf(context).bottom : 0.0;
    // Landscape tablets / unfolded foldables: a cutout or the 3-button bar can sit on a side edge.
    EdgeInsets clearSides(EdgeInsets p) => insets.left == 0 && insets.right == 0 ? p : p.copyWith(left: p.left + insets.left, right: p.right + insets.right);
    final maxWidth = layout.contentMaxWidth ?? double.infinity;

    // Tablets / unfolded foldables: cap line length and center instead of stretching cards edge to edge.
    Widget wide(Widget w) => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(width: double.infinity, child: w),
      ),
    );

    Widget body;
    if (scroll) {
      final base = clearSides(contentPadding ?? (padded ? const EdgeInsets.all(Spacing.lg) : EdgeInsets.zero));
      final padding = base.copyWith(bottom: Spacing.xxl + safeBottom + bottomInset + keyboardInset);
      body = SingleChildScrollView(
        controller: controller,
        // Platform physics (iOS bounce, Android clamp + stretch overscroll): native feel on both, and on Android the
        // pull-to-refresh drag no longer fights a bounce overscroll.
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: padding,
        child: wide(child),
      );
      if (onRefresh != null) {
        body = RefreshIndicator.adaptive(onRefresh: onRefresh!, color: c.primary, backgroundColor: c.card, child: body);
      }
    } else {
      body = Padding(
        padding: clearSides(contentPadding ?? (padded ? const EdgeInsets.all(Spacing.lg) : EdgeInsets.zero).copyWith(bottom: (padded ? Spacing.lg : 0) + bottomInset)),
        child: wide(child),
      );
    }
    return ColoredBox(color: backgroundColor ?? c.background, child: body);
  }
}
