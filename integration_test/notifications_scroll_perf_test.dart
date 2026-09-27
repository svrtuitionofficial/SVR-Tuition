// On-device perf probe for the redesigned inbox: fling through 400 grouped rows (entrance animations,
// swipe wrappers, read-state fills) and record the frame timeline. Needs no backend: it renders the real
// NotificationTile widgets over fixture data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:integration_test/integration_test.dart';
import 'package:svr_tuition/screens/shared/notifications/notification_feed.dart';
import 'package:svr_tuition/screens/shared/notifications/notification_tile.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('inbox scrolls 400 rows without jank-inducing rebuilds', (tester) async {
    final now = DateTime.now();
    final items = [
      for (var i = 0; i < 400; i++)
        NotificationItem(
          id: i.isEven ? 'notif-$i' : 'msg-$i',
          title: i.isEven ? 'Test paper results published for batch ${i % 7}' : 'Message from Tutor $i',
          message: 'Row $i · a realistic two-line preview so the paragraph layout cost matches production traffic on the inbox.',
          createdAt: now.subtract(Duration(hours: i * 3)).toUtc().toIso8601String(),
          kind: i.isEven ? NotificationKind.announcement : NotificationKind.message,
          isRead: i % 3 == 0,
        ),
    ];
    var built = 0;

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            key: const ValueKey('inbox'),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    built++;
                    return NotificationTile(
                      key: ValueKey(items[i].id),
                      item: items[i],
                      first: i == 0,
                      last: i == items.length - 1,
                      entranceDelay: i < 8 ? i * 35 : -1,
                      onTap: () {},
                      onLongPress: () {},
                      onToggleRead: () {},
                      onDismiss: () {},
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final list = find.byKey(const ValueKey('inbox'));
    await binding.traceAction(() async {
      for (var i = 0; i < 6; i++) {
        await tester.fling(list, const Offset(0, -1200), 4000);
        await tester.pumpAndSettle();
      }
      for (var i = 0; i < 6; i++) {
        await tester.fling(list, const Offset(0, 1200), 4000);
        await tester.pumpAndSettle();
      }
    }, reportKey: 'notifications_scroll');

    // Lazily built: far fewer builds than rows × passes means rows are not rebuilt wholesale on scroll.
    expect(built, lessThan(items.length * 3));
    expect(tester.takeException(), isNull);
  });
}
