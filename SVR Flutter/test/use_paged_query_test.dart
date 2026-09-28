// Server-side paging primitive: page math, keyset cursor, dedupe, refresh reset, optimistic edits, auto footer.
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/hooks/use_paged_query.dart';
import 'package:svr_tuition/ui/paged_footer.dart';

void main() {
  late List<int> rows;
  late List<PageRequest<int>> requests;
  late PagedData<int> paged;

  Future<List<int>> fetch(PageRequest<int> p) async {
    requests.add(p);
    return rows.skip(p.from).take(p.size).toList();
  }

  Future<void> mount(WidgetTester tester, {Object Function(int)? idOf, bool footer = false}) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: HookBuilder(builder: (context) {
          paged = usePagedQuery<int>(fetch, pageSize: 3, idOf: idOf);
          if (!footer) return const SizedBox();
          return ListView.builder(
            itemCount: paged.items.length + 1,
            itemBuilder: (_, i) => i < paged.items.length ? SizedBox(height: 10, child: Text('${paged.items[i]}')) : PagedFooter(data: paged),
          );
        }),
      ),
    ));
    await tester.pump();
  }

  setUp(() {
    rows = List.generate(8, (i) => i);
    requests = [];
  });

  testWidgets('loads the first page, then later pages by offset and cursor until a short page', (tester) async {
    await mount(tester);
    expect(paged.items, [0, 1, 2]);
    expect(paged.hasMore, isTrue);

    await paged.loadMore();
    await tester.pump();
    expect(paged.items, [0, 1, 2, 3, 4, 5]);
    expect(requests.last.from, 3);
    expect(requests.last.to, 5);
    expect(requests.last.after, 2);

    await paged.loadMore();
    await tester.pump();
    expect(paged.items, [0, 1, 2, 3, 4, 5, 6, 7]);
    expect(paged.hasMore, isFalse);

    await paged.loadMore();
    expect(requests.length, 3, reason: 'no request once the last page was short');
  });

  testWidgets('a short first page has nothing more', (tester) async {
    rows = [1, 2];
    await mount(tester);
    expect(paged.items, [1, 2]);
    expect(paged.hasMore, isFalse);
  });

  testWidgets('idOf drops rows a shifted page repeats', (tester) async {
    await mount(tester, idOf: (i) => i);
    rows.insert(0, -1); // a new row at the top shifts every offset by one
    await paged.loadMore();
    await tester.pump();
    expect(paged.items, [0, 1, 2, 3, 4]);
  });

  testWidgets('refresh drops extra pages once the new first page lands; edits span pages', (tester) async {
    await mount(tester);
    await paged.loadMore();
    await tester.pump();
    expect(paged.items.length, 6);

    paged.update((items) => [for (final i in items) i == 4 ? 40 : i]);
    await tester.pump();
    expect(paged.items, [0, 1, 2, 3, 40, 5], reason: 'an optimistic edit keeps the loaded pages');

    rows = [9, 8, 7, 6];
    await paged.refresh();
    await tester.pump();
    await tester.pump();
    expect(paged.items, [9, 8, 7]);
    expect(paged.hasMore, isTrue);
  });

  testWidgets('an optimistic removal from a full first page keeps paging', (tester) async {
    await mount(tester);
    paged.update((items) => items.where((i) => i != 1).toList());
    await tester.pump();
    expect(paged.items, [0, 2]);
    expect(paged.hasMore, isTrue);
  });

  testWidgets('PagedFooter at the end of a builder list loads the next page by itself', (tester) async {
    await mount(tester, footer: true);
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(paged.items, [0, 1, 2, 3, 4, 5, 6, 7]);
    expect(paged.hasMore, isFalse);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
