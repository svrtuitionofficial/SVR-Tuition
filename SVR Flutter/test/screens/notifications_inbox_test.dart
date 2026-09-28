// Inbox redesign: categories derived from the existing type/link columns (incl. attendance/late alerts), push
// channel mapping, filter badges + day grouping, selection mode on rows, the dashboard glance panel, and the
// chat receipt patcher that keeps unchanged bubbles.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/auth/auth_provider.dart';
import 'package:svr_tuition/components/chat/chat_message.dart';
import 'package:svr_tuition/components/chat/use_chat_thread.dart';
import 'package:svr_tuition/components/notifications/quick_notifications_panel.dart';
import 'package:svr_tuition/lib/push.dart' show pushChannelFor;
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/screens/shared/notifications/notification_feed.dart';
import 'package:svr_tuition/screens/shared/notifications/notification_tile.dart';
import 'package:svr_tuition/screens/shared/notifications_screen.dart' show NotificationFilter, NotificationsScreen, groupFeed, unreadByFilter;

NotificationItem _n(String id, NotificationKind kind, {bool read = false, DateTime? at}) => NotificationItem(
  id: id,
  title: 'Arun reached Maths – Batch A 30 min late on 28 Sep 2026',
  message: 'Late arrival recorded by the tutor. Tap to see the attendance calendar for this month.',
  createdAt: (at ?? DateTime.now().subtract(const Duration(minutes: 3))).toUtc().toIso8601String(),
  link: '/parent/attendance',
  kind: kind,
  isRead: read,
);

Future<void> _pump(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [roleProvider.overrideWithValue(UserRole.parent)],
      child: MaterialApp(
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: app!,
        ),
        home: Scaffold(
          body: ListView(padding: const EdgeInsets.all(16), children: [child]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('stored rows are categorised from type, then link', () {
    expect(kindFor('attendance_late', null), NotificationKind.attendance);
    expect(kindFor(null, '/parent/attendance'), NotificationKind.attendance);
    expect(kindFor('late', '/student/dashboard'), NotificationKind.attendance);
    expect(kindFor('fee_reminder', null), NotificationKind.fees);
    expect(kindFor(null, '/parent/payments'), NotificationKind.fees);
    expect(kindFor('test_paper', null), NotificationKind.academic);
    expect(kindFor('homework', null), NotificationKind.academic);
    expect(kindFor('marks', null), NotificationKind.result);
    expect(kindFor('chat', null), NotificationKind.message);
    expect(kindFor(null, null), NotificationKind.announcement);
    expect(kindFor('holiday', '/student/dashboard'), NotificationKind.announcement);
    expect(
      storedItem({
        'id': '1',
        'title': 't',
        'message': 'm',
        'type': null,
        'link': '/student/attendance',
        'read': false,
        'created_at': '2026-09-28T10:00:00Z',
      }).kind,
      NotificationKind.attendance,
    );
  });

  test('push channels: attendance is its own high-importance channel, critical stays on default', () {
    expect(pushChannelFor(type: 'attendance_late', link: '/parent/attendance'), 'attendance');
    expect(pushChannelFor(link: '/student/attendance'), 'attendance');
    expect(pushChannelFor(type: 'chat_message'), 'chat');
    expect(pushChannelFor(type: 'fee_reminder'), 'fees');
    expect(pushChannelFor(type: 'homework'), 'academic');
    expect(pushChannelFor(type: 'holiday'), 'announcements');
    expect(pushChannelFor(type: 'security_alert'), 'default');
    expect(pushChannelFor(type: 'homework', priority: 'critical'), 'default');
  });

  test('filter badges count unread per category; groups follow filter and search', () {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final items = [
      _n('notif-1', NotificationKind.attendance),
      _n('notif-2', NotificationKind.fees, read: true),
      _n('msg-3', NotificationKind.message, at: now.subtract(const Duration(days: 30))),
      _n('hw-4', NotificationKind.homeworkDue),
    ];
    final unread = unreadByFilter(items);
    expect(unread[NotificationFilter.all], 2, reason: 'reminders never count as unread');
    expect(unread[NotificationFilter.attendance], 1);
    expect(unread[NotificationFilter.fees], 0);
    expect(unread[NotificationFilter.messages], 1);

    final attendance = groupFeed(items, NotificationFilter.attendance, '', start);
    expect(attendance.map((g) => g.group), [NotificationGroup.today]);
    final all = groupFeed(items, NotificationFilter.all, '', start);
    expect(all.map((g) => g.group), [NotificationGroup.dueSoon, NotificationGroup.today, NotificationGroup.earlier]);
    expect(groupFeed(items, NotificationFilter.all, 'no such text', start), isEmpty);
  });

  testWidgets('selection mode shows a check and turns swipes off', (tester) async {
    var toggled = 0, dismissed = 0;
    await _pump(
      tester,
      const Size(360, 780),
      1,
      NotificationTile(
        item: _n('notif-1', NotificationKind.attendance),
        first: true,
        last: true,
        entranceDelay: -1,
        selected: true,
        onTap: () {},
        onLongPress: () {},
        onToggleRead: () => toggled++,
        onDismiss: () => dismissed++,
      ),
    );
    expect(find.byIcon(kindVisual(NotificationKind.attendance, false).icon), findsNothing);
    await tester.drag(find.byType(NotificationTile), const Offset(260, 0));
    await tester.drag(find.byType(NotificationTile), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect((toggled, dismissed), (0, 0));
  });

  for (final (size, scale) in [(const Size(320, 568), 1.6), (const Size(360, 780), 1.0), (const Size(800, 1280), 1.0)]) {
    testWidgets('attendance tile and quick panel fit ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pump(
        tester,
        size,
        scale,
        Column(
          children: [
            NotificationTile(
              item: _n('notif-1', NotificationKind.attendance),
              first: true,
              last: false,
              entranceDelay: -1,
              onTap: () {},
              onLongPress: () {},
              onToggleRead: () {},
              onDismiss: () {},
              selected: false,
            ),
            NotificationTile(
              item: _n('notif-2', NotificationKind.fees, read: true),
              first: false,
              last: true,
              entranceDelay: -1,
              onTap: () {},
              onLongPress: () {},
              onToggleRead: null,
              onDismiss: () {},
            ),
            QuickNotificationsPanel(
              items: [
                for (var i = 0; i < 20; i++)
                  QuickNotificationItem(
                    id: 'q$i',
                    title: 'Arun reached Maths – Batch A 30 min late on 28 Sep 2026',
                    message: 'Late arrival recorded by the tutor.',
                    createdAt: DateTime.now().toUtc().toIso8601String(),
                    link: '/parent/attendance',
                    kind: 'announcement',
                    isRead: i.isEven,
                  ),
              ],
            ),
          ],
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Show more notifications'), findsOneWidget);
    });
  }

  test('receipt patches keep untouched messages (and the list) identical', () {
    const a = ChatMessage(id: 'a', senderId: 'me', receiverId: 'p', text: 'hi', createdAt: '2026-09-28T10:00:00Z');
    const b = ChatMessage(id: 'b', senderId: 'me', receiverId: 'p', text: 'yo', createdAt: '2026-09-28T10:01:00Z', isRead: true);
    final prev = [a, b];
    expect(
      identical(
        patchMessages(prev, {
          'x': {'id': 'x', 'is_read': true},
        }),
        prev,
      ),
      isTrue,
      reason: 'another thread',
    );
    expect(
      identical(
        patchMessages(prev, {
          'b': {'id': 'b', 'is_read': true},
        }),
        prev,
      ),
      isTrue,
      reason: 'no change',
    );
    final next = patchMessages(prev, {
      'a': {'id': 'a', 'is_read': true},
    });
    expect(next.first.isRead, isTrue);
    expect(identical(next.last, b), isTrue, reason: 'the other bubble keeps its instance');
  });

  for (final (size, scale) in [(const Size(320, 568), 1.6), (const Size(360, 780), 1.0), (const Size(800, 1280), 1.0)]) {
    testWidgets('inbox screen (signed out → empty) fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [GoRoute(path: '/', builder: (_, _) => const NotificationsScreen())],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [roleProvider.overrideWithValue(UserRole.parent)],
          child: MaterialApp.router(
            routerConfig: router,
            builder: (context, app) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: app!,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.text('Attendance'), findsOneWidget, reason: 'attendance filter chip');
      expect(find.text('All caught up'), findsWidgets);
    });
  }
}
