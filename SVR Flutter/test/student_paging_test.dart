// Index + id paging used by the student lists (homework, test papers, results, quizzes): every row stays
// reachable, a re-ordered index keeps the loaded pages, a row that vanished neither ends nor stalls the list.
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/hooks/use_paged_query.dart';
import 'package:svr_tuition/screens/student/paging/paged_by_ids.dart';

typedef _Row = ({String id, int rev});

void main() {
  group('fetchAllRows', () {
    test('reads 1000-row pages to the end, one request when the list is short', () async {
      final asked = <(int, int)>[];
      Future<List<Map<String, dynamic>>> page(int total, int from, int to) async {
        asked.add((from, to));
        return [
          for (var i = from; i <= to && i < total; i++) {'id': i},
        ];
      }

      expect((await fetchAllRows((f, t) => page(12, f, t))).length, 12);
      expect(asked, [(0, 999)]);

      asked.clear();
      final rows = await fetchAllRows((f, t) => page(2500, f, t));
      expect(rows.length, 2500);
      expect(rows.last['id'], 2499);
      expect(asked, [(0, 999), (1000, 1999), (2000, 2999)]);
    });

    test('an exact multiple of the page size ends on the empty page', () async {
      var calls = 0;
      final rows = await fetchAllRows((from, to) async {
        calls++;
        return [
          for (var i = from; i <= to && i < 4; i++) {'id': i},
        ];
      }, chunk: 2);
      expect(rows.length, 4);
      expect(calls, 3);
    });
  });

  group('pageByIds', () {
    final ids = [for (var i = 0; i < 10; i++) 'h$i'];

    test('pages follow the id order whatever order the server answers in', () async {
      final attempted = <String>{};
      Future<List<String>> hydrate(List<String> slice) async => slice.reversed.toList();
      expect(await pageByIds<String>(ids, 4, hydrate, (r) => r, attempted), ['h0', 'h1', 'h2', 'h3']);
      expect(await pageByIds<String>(ids, 4, hydrate, (r) => r, attempted), ['h4', 'h5', 'h6', 'h7']);
      expect(await pageByIds<String>(ids, 4, hydrate, (r) => r, attempted), ['h8', 'h9']);
      expect(await pageByIds<String>(ids, 4, hydrate, (r) => r, attempted), isEmpty);
    });

    test('a row the server no longer returns is skipped: the page fills up and the list does not end early', () async {
      final attempted = <String>{};
      final asked = <List<String>>[];
      Future<List<String>> hydrate(List<String> slice) async {
        asked.add(slice);
        return slice.where((id) => id != 'h1' && id != 'h2').toList();
      }

      final first = await pageByIds<String>(ids, 4, hydrate, (r) => r, attempted);
      expect(first, ['h0', 'h3', 'h4', 'h5'], reason: 'a short page would read as "no more rows"');
      expect(asked, [
        ['h0', 'h1', 'h2', 'h3'],
        ['h4', 'h5'],
      ]);
      expect(await pageByIds<String>(ids, 4, hydrate, (r) => r, attempted), ['h6', 'h7', 'h8', 'h9']);
      expect(asked.expand((s) => s).where((id) => id == 'h1').length, 1, reason: 'a missing row is not asked for again on every page');
    });

    test('a failed page gives its ids back, so Retry asks for the same rows', () async {
      final attempted = <String>{};
      var offline = true;
      Future<List<String>> hydrate(List<String> slice) async => offline ? throw Exception('offline') : slice;
      await expectLater(pageByIds<String>(ids, 3, hydrate, (r) => r, attempted), throwsException);
      expect(attempted, isEmpty);
      offline = false;
      expect(await pageByIds<String>(ids, 3, hydrate, (r) => r, attempted), ['h0', 'h1', 'h2']);
    });

    test('an index that re-orders between pages cannot skip a row', () async {
      final attempted = <String>{};
      Future<List<String>> hydrate(List<String> slice) async => slice;
      expect(await pageByIds<String>(ids, 3, hydrate, (r) => r, attempted), ['h0', 'h1', 'h2']);
      // h1 was submitted: it moves to another section, behind everything else.
      final moved = [...ids.where((id) => id != 'h1'), 'h1'];
      expect(await pageByIds<String>(moved, 3, hydrate, (r) => r, attempted), ['h3', 'h4', 'h5']);
      expect(await pageByIds<String>(moved, 3, hydrate, (r) => r, attempted), ['h6', 'h7', 'h8']);
      expect(await pageByIds<String>(moved, 3, hydrate, (r) => r, attempted), ['h9']);
      expect(attempted, ids.toSet());
    });
  });

  test('idSetSignature ignores order, not membership', () {
    expect(idSetSignature(['a', 'b', 'c']), idSetSignature(['c', 'a', 'b']));
    expect(idSetSignature(['a', 'b', 'c']), isNot(idSetSignature(['a', 'b'])));
    expect(idSetSignature(['a', 'b', 'c']), isNot(idSetSignature(['a', 'b', 'd'])));
  });

  test('idChunks keeps every id, at most 200 per slice', () {
    final ids = [for (var i = 0; i < 450; i++) 'x$i'];
    final chunks = idChunks(ids);
    expect(chunks.map((c) => c.length), [200, 200, 50]);
    expect(chunks.expand((c) => c), ids);
    expect(idChunks(const []), isEmpty);
  });

  group('usePagedByIds', () {
    late List<List<String>> asked;
    late PagedData<_Row> paged;
    var rev = 0;

    Future<List<_Row>> hydrate(List<String> ids) async {
      asked.add(ids);
      return [for (final id in ids) (id: id, rev: rev)];
    }

    Future<void> mount(WidgetTester tester, ValueNotifier<List<String>> ids) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: HookBuilder(
              builder: (context) {
                paged = usePagedByIds<_Row>(useValueListenable(ids), hydrate, idOf: (r) => r.id, pageSize: 3);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
    }

    setUp(() {
      asked = [];
      rev = 0;
    });

    testWidgets('is loading from the first frame, then pages through every id', (tester) async {
      final ids = ValueNotifier([for (var i = 0; i < 7; i++) 'q$i']);
      await mount(tester, ids);
      expect(paged.loading, isTrue, reason: 'no "empty list" flash before the first page');
      await tester.pump();
      expect(paged.loading, isFalse);
      expect(paged.items.map((r) => r.id), ['q0', 'q1', 'q2']);
      expect(paged.hasMore, isTrue);

      await paged.loadMore();
      await tester.pump();
      await paged.loadMore();
      await tester.pump();
      expect(paged.items.map((r) => r.id), ids.value);
      expect(paged.hasMore, isFalse);
      expect(asked.length, 3);
    });

    testWidgets('a list that ends on a full page has nothing more to ask for', (tester) async {
      final ids = ValueNotifier(['a', 'b', 'c']);
      await mount(tester, ids);
      await tester.pump();
      expect(paged.items.length, 3);
      expect(paged.hasMore, isFalse);
    });

    testWidgets('re-ordering keeps the loaded pages and shows them in the new order', (tester) async {
      final ids = ValueNotifier([for (var i = 0; i < 7; i++) 'q$i']);
      await mount(tester, ids);
      await tester.pump();
      await paged.loadMore();
      await tester.pump();
      expect(paged.items.length, 6);

      ids.value = ['q4', ...ids.value.where((id) => id != 'q4')];
      await tester.pump();
      await tester.pump();
      expect(paged.items.map((r) => r.id), ['q4', 'q0', 'q1', 'q2', 'q3', 'q5']);
      expect(asked.length, 2, reason: 'same rows in another order: nothing is fetched again');

      await paged.loadMore();
      await tester.pump();
      expect(paged.items.map((r) => r.id), ['q4', 'q0', 'q1', 'q2', 'q3', 'q5', 'q6']);
    });

    testWidgets('a changed id set starts again from its first page and drops rows that left it', (tester) async {
      final ids = ValueNotifier([for (var i = 0; i < 7; i++) 'q$i']);
      await mount(tester, ids);
      await tester.pump();
      await paged.loadMore();
      await tester.pump();

      rev = 1;
      ids.value = ['q9', 'q1', 'q2', 'q3'];
      await tester.pump();
      expect(paged.items.every((r) => ids.value.contains(r.id)), isTrue, reason: 'rows that left the tab are not shown while the new page loads');
      await tester.pump();
      await tester.pump();
      expect(paged.items.map((r) => r.id), ['q9', 'q1', 'q2']);
      expect(paged.items.every((r) => r.rev == 1), isTrue);
      expect(paged.hasMore, isTrue);
    });

    testWidgets('an empty id list asks for nothing and is not loading', (tester) async {
      final ids = ValueNotifier(const <String>[]);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: HookBuilder(
              builder: (context) {
                final list = useValueListenable(ids);
                paged = usePagedByIds<_Row>(list, hydrate, idOf: (r) => r.id, pageSize: 3, enabled: list.isNotEmpty);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(paged.loading, isFalse);
      expect(paged.items, isEmpty);
      expect(asked, isEmpty);
    });
  });
}
