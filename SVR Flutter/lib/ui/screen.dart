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
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final keyboardInset = keyboard ? MediaQuery.viewInsetsOf(context).bottom : 0.0;
    final maxWidth = layout.contentMaxWidth ?? double.infinity;

    // Tablets / unfolded foldables: cap line length and center instead of stretching cards edge to edge.
    Widget wide(Widget w) => Center(
          child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: SizedBox(width: double.infinity, child: w)),
        );

    Widget body;
    if (scroll) {
      final base = contentPadding ?? (padded ? const EdgeInsets.all(Spacing.lg) : EdgeInsets.zero);
      final padding = base.copyWith(bottom: Spacing.xxl + safeBottom + bottomInset + keyboardInset);
      body = SingleChildScrollView(
        controller: controller,
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: padding,
        child: wide(child),
      );
      if (onRefresh != null) {
        body = RefreshIndicator(
          onRefresh: onRefresh!,
          color: c.primary,
          backgroundColor: c.card,
          child: body,
        );
      }
    } else {
      body = Padding(
        padding: contentPadding ?? (padded ? const EdgeInsets.all(Spacing.lg) : EdgeInsets.zero).copyWith(bottom: (padded ? Spacing.lg : 0) + bottomInset),
        child: wide(child),
      );
    }
    // Landscape notch / camera cut-out sits on a side edge: keep content off it (portrait insets are 0 here).
    return ColoredBox(color: backgroundColor ?? c.background, child: SafeArea(top: false, bottom: false, child: body));
  }
}
