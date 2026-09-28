/// Paging for lists whose tab counts, stats and display order need every row.
///
/// A narrow index (two to four tiny columns per row, read to the end and cached) gives the numbers and the
/// order; the full rows load one page of ids at a time. Tabs, filters and search only re-slice the index, so
/// every row stays reachable and every count stays exact.
library;

import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../hooks/use_paged_query.dart';

/// PostgREST answers at most 1000 rows per request. Reads [page] (`query.order(…).range(from, to)`) to the
/// end; anything under [chunk] rows is still a single request.
Future<List<Map<String, dynamic>>> fetchAllRows(Future<List<Map<String, dynamic>>> Function(int from, int to) page, {int chunk = 1000}) async {
  final out = <Map<String, dynamic>>[];
  for (var from = 0; ; from += chunk) {
    final rows = await page(from, from + chunk - 1);
    out.addAll(rows);
    if (rows.length < chunk) return out;
  }
}

/// [ids] in slices of at most [size]: a few hundred UUIDs in one `in.(…)` filter is a URL the gateway rejects.
List<List<String>> idChunks(List<String> ids, [int size = 200]) => [for (var i = 0; i < ids.length; i += size) ids.sublist(i, math.min(i + size, ids.length))];

/// The next [size] rows of [ids] that were not asked for yet, in the order of [ids].
///
/// [attempted] (owned by the caller, emptied for a first page) remembers every id already requested, so:
///  * a row the server no longer returns (deleted since the index was read) neither ends the list early —
///    the page keeps reading ids until it is full — nor is asked for again on every later page;
///  * an index that re-orders while pages are loaded (a submission moves a card to another section) cannot
///    skip rows the way an offset or a cursor would.
/// A failed request gives its ids back, so "Retry" asks for the same page.
Future<List<T>> pageByIds<T>(
  List<String> ids,
  int size,
  Future<List<T>> Function(List<String> ids) hydrate,
  String Function(T row) idOf,
  Set<String> attempted,
) async {
  final out = <T>[];
  while (out.length < size) {
    final slice = <String>[];
    for (final id in ids) {
      if (slice.length == size - out.length) break;
      if (attempted.add(id)) slice.add(id);
    }
    if (slice.isEmpty) break;
    final Map<String, T> rows;
    try {
      rows = {for (final r in await hydrate(slice)) idOf(r): r};
    } catch (_) {
      attempted.removeAll(slice);
      rethrow;
    }
    for (final id in slice) {
      final row = rows[id];
      if (row != null) out.add(row);
    }
  }
  return out;
}

/// Same for any order of the same ids: a re-ordered index keeps the loaded pages, a changed one starts again.
int idSetSignature(List<String> ids) {
  var xor = 0, sum = 0;
  for (final id in ids) {
    final h = id.hashCode;
    xor ^= h;
    sum = (sum + h) & 0x3fffffff;
  }
  return Object.hash(ids.length, xor, sum);
}

/// [usePagedQuery] over an id list the caller already filtered and ordered from its index. The first page is
/// cached under [cacheKey] (instant repaint per tab). `items` are always in the current order of [ids] and
/// never hold a row that left [ids].
PagedData<T> usePagedByIds<T>(
  List<String> ids,
  Future<List<T>> Function(List<String> ids) hydrate, {
  required String Function(T row) idOf,
  String? cacheKey,
  List<Object?> keys = const [],
  bool enabled = true,
  int? pageSize,
  T Function(Object? json)? decodeItem,
  Object? Function(T item)? encodeItem,
}) {
  final attempted = useRef(<String>{});
  final shown = useRef<List<T>>(const []);
  final signature = useMemoized(() => idSetSignature(ids), [ids]);
  // The query (id set + cache key + keys) whose first page has come back or failed. Until then an enabled,
  // non-empty list is loading: the hook underneath only starts its fetch after the frame that enabled it, and
  // after a cache read when the tab changed.
  final settled = useRef<int?>(null);
  final wanted = Object.hash(signature, cacheKey, Object.hashAll(keys));
  final paged = usePagedQuery<T>(
    (page) {
      // A new set per first page: a `loadMore` still in flight keeps (and may fill) the one it started with.
      // Later pages never ask again for a row already on screen (a first page painted from the cache).
      attempted.value = page.isFirst ? {} : (attempted.value..addAll(shown.value.map(idOf)));
      final rows = pageByIds(ids, page.size, hydrate, idOf, attempted.value);
      return page.isFirst ? rows.whenComplete(() => settled.value = wanted) : rows;
    },
    cacheKey: cacheKey,
    keys: [...keys, signature],
    enabled: enabled,
    pageSize: pageSize,
    idOf: idOf,
    decodeItem: decodeItem,
    encodeItem: encodeItem,
  );
  final items = useMemoized(() {
    final at = {for (final (i, id) in ids.indexed) id: i};
    return [
      for (final r in paged.items)
        if (at.containsKey(idOf(r))) r,
    ]..sort((a, b) => at[idOf(a)]! - at[idOf(b)]!);
  }, [paged.items, ids]);
  shown.value = items;
  return PagedData<T>(
    items: items,
    loading: paged.loading || (enabled && ids.isNotEmpty && paged.items.isEmpty && paged.error == null && settled.value != wanted),
    refreshing: paged.refreshing,
    loadingMore: paged.loadingMore,
    // Every id was asked for: nothing is left even when the last page happened to be a full one.
    hasMore: paged.hasMore && attempted.value.length < ids.length,
    error: paged.error,
    moreError: paged.moreError,
    fromCache: paged.fromCache,
    loadMore: paged.loadMore,
    refresh: paged.refresh,
    refetch: paged.refetch,
    update: paged.update,
  );
}
