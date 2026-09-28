import 'package:flutter/material.dart';

import '../core/retry.dart';
import '../hooks/use_paged_query.dart';
import '../theme/theme.dart';
import 'button.dart';
import 'text.dart';

/// Last row of a [usePagedQuery] list: spinner while a page loads, retry on failure, nothing at the end.
///
/// [auto] (default) is for `ListView.builder`/`SliverList` footers (`itemCount: items.length + 1`): the footer is
/// only built once it scrolls within `cacheExtent`, so building it is the "near the end" signal and the next page
/// loads before the user reaches it. Inside a card/Column (every child built at once) pass `auto: false` to get
/// a "Show more" button instead, or every page would load immediately.
class PagedFooter extends StatelessWidget {
  final PagedData<Object?> data;
  final bool auto;
  const PagedFooter({super.key, required this.data, this.auto = true});

  @override
  Widget build(BuildContext context) {
    if (data.moreError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: Spacing.sm,
          children: [
            AppText(errorMessage(data.moreError, 'Could not load more.'), variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
            AppButton(title: 'Retry', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: data.loadMore),
          ],
        ),
      );
    }
    if (data.loadingMore || (auto && data.hasMore)) {
      if (auto && data.hasMore && !data.loadingMore) WidgetsBinding.instance.addPostFrameCallback((_) => data.loadMore());
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Spacing.lg),
        child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator.adaptive(strokeWidth: 2.2))),
      );
    }
    if (!data.hasMore) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.md),
      child: AppButton(title: 'Show more', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: data.loadMore),
    );
  }
}
