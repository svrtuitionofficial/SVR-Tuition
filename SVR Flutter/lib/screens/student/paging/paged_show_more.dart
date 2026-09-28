import 'package:flutter/widgets.dart';

import '../../../hooks/use_paged_query.dart';
import '../../../lib/device_tier.dart' show listPageSize;
import '../../../ui/ui.dart';

/// "Show 20 more (35 left)" for a server-paged list inside a card or a scroll column — the wording the
/// windowed lists always had, with the spinner and the retry of [PagedFooter] while a page is on its way.
/// [total] is the row count the index knows for this list.
class PagedShowMore extends StatelessWidget {
  final PagedData<Object?> data;
  final int total;
  const PagedShowMore({super.key, required this.data, required this.total});

  @override
  Widget build(BuildContext context) {
    if (data.loadingMore || data.moreError != null) return PagedFooter(data: data, auto: false);
    if (!data.hasMore) return const SizedBox.shrink();
    return ShowMore(remaining: total - data.items.length, pageSize: listPageSize, onTap: data.loadMore);
  }
}
