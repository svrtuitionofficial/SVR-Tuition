import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../lib/device_tier.dart';
import 'use_async_data.dart';

/// One page request. Use either the inclusive offset range (`query.range(page.from, page.to)`) or, for feeds
/// where rows are inserted at the top (notifications, chat, activity), the keyset cursor [after] — the last
/// item already shown — e.g. `.lt('created_at', page.after!.createdAt).limit(page.size)`, so an insert
/// between two loads cannot shift the next page.
class PageRequest<T> {
  final int from;
  final int size;
  final T? after;
  const PageRequest({required this.from, required this.size, this.after});
  int get to => from + size - 1;
  bool get isFirst => from == 0;
}

/// Returned by [usePagedQuery].
class PagedData<T> {
  /// First page (cached, stale-while-revalidate) followed by every page loaded since.
  final List<T> items;
  final bool loading;
  final bool refreshing;
  final bool loadingMore;
  final bool hasMore;
  /// First-page error (nothing to show). A failed [loadMore] sets [moreError] instead and keeps [items].
  final Object? error;
  final Object? moreError;
  final bool fromCache;
  final Future<void> Function() loadMore;
  /// Pull-to-refresh: reloads the first page; later pages are dropped and load again on scroll.
  final Future<void> Function() refresh;
  final Future<void> Function() refetch;
  /// Optimistic edit across every loaded item (mark read, delete, status change).
  final void Function(List<T> Function(List<T> items) edit) update;

  const PagedData({
    required this.items,
    required this.loading,
    required this.refreshing,
    required this.loadingMore,
    required this.hasMore,
    required this.error,
    required this.moreError,
    required this.fromCache,
    required this.loadMore,
    required this.refresh,
    required this.refetch,
    required this.update,
  });

  bool get isEmpty => items.isEmpty;
}

/// Server-side paging on top of [useAsyncData]: the first page gets its offline cache, in-flight dedupe and
/// visible-route refocus; later pages are fetched on demand ([loadMore], or [PagedFooter] at the end of a
/// `ListView.builder`) and kept in memory only. Page size follows the device budget (20 / 40 / 60 / 80) unless
/// [pageSize] is given. [idOf] drops rows a later page repeats (offset paging while rows are inserted).
/// [decodeItem]/[encodeItem] make the first page cacheable when [T] is a model class.
PagedData<T> usePagedQuery<T>(
  Future<List<T>> Function(PageRequest<T> page) fetchPage, {
  String? cacheKey,
  List<Object?> keys = const [],
  bool enabled = true,
  bool refetchOnFocus = true,
  int? pageSize,
  Object Function(T item)? idOf,
  T Function(Object? json)? decodeItem,
  Object? Function(T item)? encodeItem,
}) {
  final size = pageSize ?? listPageSize;
  final ctx = useContext();
  final fetchRef = useRef(fetchPage);
  fetchRef.value = fetchPage;
  final extra = useState<List<T>>(const []);
  final exhausted = useState(false);
  final loadingMore = useState(false);
  final moreError = useState<Object?>(null);
  // The list object a first-page network fetch returned, and the one the extra pages were loaded after. A new
  // network page (not a cache hydrate, not an optimistic edit) or a new query invalidates the extra pages.
  final fetched = useRef<List<T>?>(null);
  final adopted = useRef<List<T>?>(null);
  final signature = useRef<int?>(null);
  final epoch = useRef(0);
  final dropExtra = useRef(false);
  // Whether the last network first page came back full. Kept apart from the list's current length, so an
  // optimistic removal (approve, dismiss) from a full first page does not end the paging.
  final firstFull = useRef<bool?>(null);

  final first = useAsyncData<List<T>>(
    () async {
      final page = await fetchRef.value(PageRequest<T>(from: 0, size: size));
      fetched.value = page;
      firstFull.value = page.length >= size;
      return page;
    },
    cacheKey: cacheKey,
    keys: [...keys, size],
    enabled: enabled,
    refetchOnFocus: refetchOnFocus,
    decode: decodeItem == null ? null : (json) => [for (final e in json as List) decodeItem(e)],
    encode: encodeItem == null ? null : (items) => [for (final e in items) encodeItem(e)],
  );
  final firstPage = first.data;

  final sig = Object.hashAll([cacheKey, ...keys, size]);
  final newQuery = signature.value != null && signature.value != sig;
  signature.value = sig;
  if (newQuery) firstFull.value = null;
  final newPage = firstPage != null && identical(firstPage, fetched.value) && !identical(firstPage, adopted.value);
  if (newPage) adopted.value = firstPage;
  if (newQuery || newPage) {
    epoch.value++;
    if (extra.value.isNotEmpty || exhausted.value || moreError.value != null) {
      // Hidden from this frame already; the state itself is cleared after it (no setState during build).
      dropExtra.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        dropExtra.value = false;
        if (!ctx.mounted) return;
        extra.value = const [];
        exhausted.value = false;
        moreError.value = null;
      });
    }
  }
  final more = dropExtra.value ? const <Never>[] : extra.value;

  final items = useMemoized(() {
    final head = firstPage ?? const [];
    if (more.isEmpty) return head;
    if (idOf == null) return [...head, ...more];
    final seen = {for (final e in head) idOf(e)};
    return [...head, for (final e in more) if (seen.add(idOf(e))) e];
  }, [firstPage, more]);

  final done = exhausted.value && !dropExtra.value;
  final hasMore = firstPage != null && !done && (more.isNotEmpty || (firstFull.value ?? firstPage.length >= size));

  // loadMore may run from a closure built a frame earlier (footer post-frame callback, a button): read the
  // offset from the latest build, so a stale closure can never request (and append) the same page twice.
  final latest = useRef((head: firstPage, more: more, hasMore: hasMore, last: items.isEmpty ? null : items.last));
  latest.value = (head: firstPage, more: more, hasMore: hasMore, last: items.isEmpty ? null : items.last);

  Future<void> loadMore() async {
    final now = latest.value;
    final head = now.head;
    if (!now.hasMore || head == null || loadingMore.value) return;
    final at = epoch.value;
    final from = head.length + now.more.length;
    loadingMore.value = true;
    moreError.value = null;
    try {
      final page = await fetchRef.value(PageRequest<T>(from: from, size: size, after: now.last));
      if (!ctx.mounted || at != epoch.value) return;
      extra.value = [...extra.value, ...page];
      exhausted.value = page.length < size;
    } catch (e) {
      if (ctx.mounted && at == epoch.value) moreError.value = e;
    } finally {
      if (ctx.mounted) loadingMore.value = false;
    }
  }

  void update(List<T> Function(List<T> items) edit) {
    final head = firstPage ?? const [];
    final edited = edit([...head, ...more]);
    // Split the edited list back: the first page keeps its length (so the cache still holds one page).
    final headCount = head.length.clamp(0, edited.length);
    first.setData((_) => edited.sublist(0, headCount));
    extra.value = edited.sublist(headCount);
  }

  return PagedData<T>(
    items: items,
    loading: first.loading,
    refreshing: first.refreshing,
    loadingMore: loadingMore.value,
    hasMore: hasMore,
    error: first.error,
    moreError: moreError.value,
    fromCache: first.fromCache,
    loadMore: loadMore,
    refresh: first.refresh,
    refetch: first.refetch,
    update: update,
  );
}
