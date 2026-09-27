// Notification inbox rows at the three sizes that break real phones (320×568 @1.6×, 360×780, 800×1280),
// plus the swipe contract: right toggles read state and keeps the row, left dismisses it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/shared/notifications/notification_feed.dart';
import 'package:svr_tuition/screens/shared/notifications/notification_tile.dart';

// + 1280×800: tablets and unfolded foldables now rotate to landscape.
const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

NotificationItem _item({String id = 'notif-1', NotificationKind kind = NotificationKind.announcement, bool read = false}) => NotificationItem(
      id: id,
      title: 'Fee reminder for the Class 12 CBSE Physics, Chemistry & Mathematics evening batch',
      message: 'Your tuition fee for September is due in three days. Pay through UPI from the payments tab to avoid a late fee.',
      createdAt: DateTime.now().subtract(const Duration(minutes: 5)).toUtc().toIso8601String(),
      link: '/student/payments',
      kind: kind,
      isRead: read,
      senderName: 'Administrator Office',
    );

Future<void> _pump(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
      home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [child])),
    ),
  ));
  await tester.pumpAndSettle();
}

Widget _tile(NotificationItem item, {VoidCallback? onToggle, VoidCallback? onDismiss, bool first = true, bool last = true}) => NotificationTile(
      key: ValueKey(item.id),
      item: item,
      first: first,
      last: last,
      entranceDelay: -1,
      onTap: () {},
      onLongPress: () {},
      onToggleRead: onToggle,
      onDismiss: onDismiss ?? () {},
    );

void main() {
  for (final (size, scale) in _sizes) {
    for (final kind in [NotificationKind.message, NotificationKind.homeworkDue, NotificationKind.announcement]) {
      testWidgets('${kind.name} tile fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
        await _pump(tester, size, scale, Column(children: [_tile(_item(kind: kind), last: false), _tile(_item(id: 'notif-2', kind: kind, read: true), first: false)]));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('swipe right toggles read and keeps the row; swipe left dismisses', (tester) async {
    var toggled = 0, dismissed = 0;
    var shown = true;
    // Like the screen: a dismissed row must leave the tree once onDismiss fires.
    await _pump(
      tester,
      const Size(360, 780),
      1,
      StatefulBuilder(
        builder: (context, setState) => shown
            ? _tile(_item(), onToggle: () => toggled++, onDismiss: () => setState(() {
                  dismissed++;
                  shown = false;
                }))
            : const SizedBox.shrink(),
      ),
    );

    await tester.drag(find.byType(NotificationTile), const Offset(260, 0));
    await tester.pumpAndSettle();
    expect(toggled, 1);
    expect(dismissed, 0);
    expect(find.byType(NotificationTile), findsOneWidget, reason: 'the read toggle springs back instead of removing the row');

    await tester.drag(find.byType(NotificationTile), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(dismissed, 1);
    expect(find.byType(NotificationTile), findsNothing);
  });

  testWidgets('rows without a read toggle only swipe towards dismiss', (tester) async {
    var dismissed = 0;
    await _pump(tester, const Size(360, 780), 1, _tile(_item(id: 'hw-1', kind: NotificationKind.homeworkDue), onDismiss: () => dismissed++));
    await tester.drag(find.byType(NotificationTile), const Offset(260, 0));
    await tester.pumpAndSettle();
    expect(dismissed, 0);
    expect(find.byType(NotificationTile), findsOneWidget);
  });
}
