import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../hooks/use_layout.dart';
import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';

/// A query parameter of the route this widget is on (`?q=` from global search), null when absent or when
/// there is no router above (widget tests).
String? routeQueryParam(BuildContext context, String name) {
  try {
    final v = GoRouterState.of(context).uri.queryParameters[name];
    return v == null || v.isEmpty ? null : v;
  } catch (_) {
    return null;
  }
}

/// Scrolling body of an admin list screen: fixed [header] widgets, then [itemCount] lazily built rows (or one
/// [placeholder] — skeleton / error / empty), then [footer] (a `PagedFooter`). Pull-to-refresh, budget
/// `cacheExtent`, no keep-alives, and the tablet reading width `AppScreen` uses.
class AdminListView extends ConsumerWidget {
  final List<Widget> header;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Widget? placeholder;
  final Widget? footer;
  final Future<void> Function() onRefresh;
  final double gap;
  const AdminListView({
    super.key,
    required this.header,
    required this.itemCount,
    required this.itemBuilder,
    required this.onRefresh,
    this.placeholder,
    this.footer,
    this.gap = Spacing.sm,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final cacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));
    final layout = layoutOf(context);
    final hpad = math.max(Spacing.lg, (layout.width - (layout.contentMaxWidth ?? layout.width)) / 2);
    final bottom = Spacing.xxl + MediaQuery.paddingOf(context).bottom;
    final h = header.length;
    final body = placeholder != null ? 1 : itemCount + (footer != null ? 1 : 0);
    return ColoredBox(
      color: c.background,
      child: RefreshIndicator(
        onRefresh: onRefresh,
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.lg, hpad, bottom),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
          addAutomaticKeepAlives: false,
          itemCount: h + body,
          itemBuilder: (context, index) {
            if (index < h) {
              return Padding(
                padding: const EdgeInsets.only(bottom: Spacing.md),
                child: header[index],
              );
            }
            final i = index - h;
            if (placeholder != null) return placeholder;
            if (i == itemCount) return footer;
            return Padding(
              padding: EdgeInsets.only(bottom: gap),
              child: itemBuilder(context, i),
            );
          },
        ),
      ),
    );
  }
}
