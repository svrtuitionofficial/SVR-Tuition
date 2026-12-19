import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/ui/page_state.dart';

Widget _wrap(Widget child, {Size size = const Size(320, 568), double textScale = 1.6}) => ProviderScope(
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
          child: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
        ),
      ),
    );

void main() {
  testWidgets('CachedDataBanner shows retry action and fits 320px at 1.6x text scale', (tester) async {
    var retried = false;
    await tester.pumpWidget(_wrap(CachedDataBanner(onRetry: () => retried = true)));
    await tester.pumpAndSettle();

    expect(find.textContaining('Showing saved copy'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Retry'));
    expect(retried, isTrue);
  });

  testWidgets('DataState renders CachedDataBanner only when fromCache is true', (tester) async {
    await tester.pumpWidget(_wrap(
      DataState<List<String>>(
        loading: false,
        data: const ['item'],
        fromCache: false,
        builder: (items) => Text(items.first),
      ),
    ));
    expect(find.text('item'), findsOneWidget);
    expect(find.textContaining('Showing saved copy'), findsNothing);

    await tester.pumpWidget(_wrap(
      DataState<List<String>>(
        loading: false,
        data: const ['item'],
        fromCache: true,
        onRetry: () {},
        builder: (items) => Text(items.first),
      ),
    ));
    expect(find.text('item'), findsOneWidget);
    expect(find.textContaining('Showing saved copy'), findsOneWidget);
  });
}
