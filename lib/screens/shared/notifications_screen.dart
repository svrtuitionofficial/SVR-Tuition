import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../models/profile.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

enum NotificationKind { message, homeworkDue, testDue, result, announcement, general }

class NotificationItem {
  final String id;
  final String title;
  final String message;
  final String createdAt;
  final String? link;
  final NotificationKind kind;
  final bool isRead;
  final String? senderName;
  const NotificationItem({required this.id, required this.title, required this.message, required this.createdAt, this.link, required this.kind, required this.isRead, this.senderName});

  NotificationItem read() => NotificationItem(id: id, title: title, message: message, createdAt: createdAt, link: link, kind: kind, isRead: true, senderName: senderName);

  /// Homework-due / upcoming-test items are derived from the schedule on every load and have no stored
  /// read state, so counting them as unread meant "Mark all read" never reached "All caught up".
  bool get isReminder => kind == NotificationKind.homeworkDue || kind == NotificationKind.testDue;
}

enum _Tab { all, unread, messages, academic, announcements }

const _academic = {NotificationKind.homeworkDue, NotificationKind.testDue, NotificationKind.result};
const _announcements = {NotificationKind.announcement, NotificationKind.general};

/// Ported from NotificationPageClient (all roles).
Future<List<NotificationItem>> fetchNotificationFeed(String uid, UserRole role) async {
  final items = <NotificationItem>[];
  final chatPath = '/${role.name}/chat';
  final messages = await supabase.from('messages').select('id, sender_id, receiver_id, text, attachment_name, is_read, created_at').eq('receiver_id', uid).order('created_at', ascending: false).limit(20);
  final senderIds = messages.map((m) => m['sender_id'] as String?).whereType<String>().toSet().toList();
  var senders = <String, String?>{};
  if (senderIds.isNotEmpty) {
    final profiles = await supabase.from('profiles').select('id, full_name').inFilter('id', senderIds);
    senders = {for (final p in profiles) p['id'] as String: p['full_name'] as String?};
  }
  final fallbackSender = role == UserRole.tutor || role == UserRole.admin ? 'Student' : 'Tutor';
  for (final m in messages) {
    final senderName = senders[m['sender_id']] ?? fallbackSender;
    final name = senderName.isEmpty ? fallbackSender : senderName;
    final text = m['text'] as String?;
    final attachment = m['attachment_name'] as String?;
    items.add(NotificationItem(
      id: 'msg-${m['id']}',
      title: 'Message from $name',
      message: text != null && text.isNotEmpty ? text : (attachment != null ? 'Attached file: $attachment' : 'New message received'),
      createdAt: m['created_at'] as String,
      link: chatPath,
      kind: NotificationKind.message,
      isRead: m['is_read'] == true,
      senderName: name,
    ));
  }
  final notifs = await supabase.from('notifications').select('id, title, message, link, read, created_at, sender_name').eq('user_id', uid).order('created_at', ascending: false).limit(30);
  for (final n in notifs) {
    final title = n['title'] as String?;
    final message = n['message'] as String?;
    items.add(NotificationItem(
      id: 'notif-${n['id']}',
      title: title != null && title.isNotEmpty ? title : 'Tuition Update',
      message: message != null && message.isNotEmpty ? message : 'You have an update.',
      createdAt: n['created_at'] as String,
      link: n['link'] as String?,
      kind: NotificationKind.announcement,
      isRead: n['read'] == true,
      senderName: n['sender_name'] as String?,
    ));
  }
  if (role == UserRole.student) {
    final enr = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true);
    final batchIds = enr.map((e) => e['batch_id'] as String).toList();
    if (batchIds.isNotEmpty) {
      final today = getTodayIST();
      final tomorrow = getTomorrowIST();
      final results = await Future.wait([
        supabase.from('homework').select('id, title, due_date').inFilter('batch_id', batchIds).gte('due_date', today).lte('due_date', tomorrow).limit(5),
        supabase.from('test_papers').select('id, title, test_date').inFilter('batch_id', batchIds).gte('test_date', today).order('test_date', ascending: true).limit(3),
      ]);
      final now = DateTime.now().toUtc().toIso8601String();
      for (final h in results[0]) {
        final dueToday = '${h['due_date']}'.substring(0, 10) == today;
        items.add(NotificationItem(
          id: 'hw-${h['id']}',
          title: dueToday ? '⏰ Homework Due Today' : '📅 Homework Due Tomorrow',
          message: '"${h['title']}" is due ${dueToday ? 'today' : 'tomorrow'}. Click to upload submission.',
          createdAt: now,
          link: '/student/homework',
          kind: NotificationKind.homeworkDue,
          isRead: false,
        ));
      }
      for (final t in results[1]) {
        items.add(NotificationItem(
          id: 'test-${t['id']}',
          title: '📝 Upcoming Test Paper',
          message: '"${t['title']}" is scheduled on ${t['test_date']}. Prepare well!',
          createdAt: now,
          link: '/student/test-papers',
          kind: NotificationKind.testDue,
          isRead: false,
        ));
      }
    }
  }
  int ms(String s) => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;
  items.sort((a, b) => ms(b.createdAt).compareTo(ms(a.createdAt)));
  return items;
}

class NotificationsScreen extends HookConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final profile = ref.watch(profileProvider);
    final role = ref.watch(roleProvider);
    final toast = ref.read(toastProvider);
    final perf = ref.watch(perfProvider);
    final uid = profile?.id;
    final items = useState<List<NotificationItem>>(const []);
    final loading = useState(true);
    final error = useState<Object?>(null);
    final tab = useState(_Tab.all);
    final search = useState('');

    final load = useCallback(() async {
      if (uid == null || role == null) return;
      try {
        final list = await fetchNotificationFeed(uid, role);
        if (!context.mounted) return;
        items.value = list;
        error.value = null;
      } catch (e) {
        if (!context.mounted) return;
        error.value = e;
      } finally {
        if (context.mounted) loading.value = false;
      }
    }, [uid, role]);

    useEffect(() {
      load();
      if (uid == null) return null;
      final channel = supabase
          .channel('notification-page-realtime-$uid')
          .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'messages', filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: uid), callback: (_) => load())
          .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'notifications', filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: uid), callback: (_) => load())
          .subscribe();
      return () => supabase.removeChannel(channel);
    }, [uid, load]);

    final all = items.value;
    final unread = all.where((i) => !i.isRead && !i.isReminder).length;
    final counts = useMemoized(
      () => (
        messages: all.where((i) => i.kind == NotificationKind.message).length,
        academic: all.where((i) => _academic.contains(i.kind)).length,
        announcements: all.where((i) => _announcements.contains(i.kind)).length,
      ),
      [all],
    );

    final filtered = useMemoized(() {
      var list = all;
      switch (tab.value) {
        case _Tab.unread:
          list = list.where((i) => !i.isRead && !i.isReminder).toList();
        case _Tab.messages:
          list = list.where((i) => i.kind == NotificationKind.message).toList();
        case _Tab.academic:
          list = list.where((i) => _academic.contains(i.kind)).toList();
        case _Tab.announcements:
          list = list.where((i) => _announcements.contains(i.kind)).toList();
        case _Tab.all:
          break;
      }
      final q = search.value.trim().toLowerCase();
      if (q.isNotEmpty) list = list.where((i) => i.title.toLowerCase().contains(q) || i.message.toLowerCase().contains(q)).toList();
      return list;
    }, [all, tab.value, search.value]);

    Future<void> markAllRead() async {
      if (uid == null) return;
      items.value = [for (final i in items.value) i.read()];
      await Future.wait([
        supabase.from('notifications').update({'read': true}).eq('user_id', uid).eq('read', false),
        supabase.from('messages').update({'is_read': true}).eq('receiver_id', uid).eq('is_read', false),
      ]);
      haptics.successPattern();
      toast.success('All notifications marked as read');
    }

    void showDetail(NotificationItem item) {
      showAppSheet<void>(
        context,
        title: item.title,
        builder: (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppText(item.message),
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  AppText('Time: ${formatDateTime(item.createdAt)}', variant: TextVariant.small, tone: TextTone.muted),
                  if (item.senderName != null && item.senderName!.isNotEmpty) AppText('From: ${item.senderName}', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
            AppButton(title: 'Close', variant: ButtonVariant.outline, onPressed: () => Navigator.of(ctx).pop()),
          ],
        ),
      );
    }

    void onItem(NotificationItem item) {
      haptics.lightClick();
      items.value = [for (final i in items.value) i.id == item.id ? i.read() : i];
      final target = roleTarget(item.link, role);
      if (target != null) {
        openWebPath(ref, item.link);
      } else {
        showDetail(item);
      }
    }

    ({Color bg, Color fg, IconData icon, String cta}) kindVisual(NotificationKind kind) => switch (kind) {
          NotificationKind.message => (bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.2) : Palette.rose[100]!, fg: Palette.rose[isDark ? 400 : 600]!, icon: LucideIcons.messageSquare, cta: 'Reply'),
          NotificationKind.homeworkDue => (bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : Palette.amber[100]!, fg: Palette.amber[isDark ? 400 : 600]!, icon: LucideIcons.clock, cta: 'Submit'),
          NotificationKind.testDue => (bg: isDark ? const Color.fromRGBO(59, 130, 246, 0.2) : Palette.blue[100]!, fg: Palette.blue[isDark ? 400 : 600]!, icon: LucideIcons.fileText, cta: 'View'),
          NotificationKind.result => (bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100]!, fg: Palette.emerald[isDark ? 400 : 600]!, icon: LucideIcons.award, cta: 'Results'),
          _ => (bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100]!, fg: Palette.indigo[isDark ? 400 : 600]!, icon: LucideIcons.bell, cta: 'Open'),
        };

    Widget chip(Color bg, Widget child, {double size = 40, double radius = Radii.md}) => Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(radius)),
          child: child,
        );

    final header = Container(
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              chip(Palette.indigo[600]!, const Icon(LucideIcons.bellRing, size: 20, color: Palette.white)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppText('Notifications', variant: TextVariant.heading),
                    AppText(unread > 0 ? '$unread unread update${unread == 1 ? '' : 's'}' : 'All caught up', variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              ),
              if (unread > 0) AppButton(title: 'Mark all read', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: markAllRead, icon: Icon(LucideIcons.checkCheck, size: 14, color: c.primary)),
            ],
          ),
          AppInput(
            placeholder: 'Search...',
            value: search.value,
            onChanged: (v) => search.value = v,
            left: Icon(LucideIcons.search, size: 16, color: c.mutedForeground),
            right: search.value.isNotEmpty
                ? Semantics(
                    button: true,
                    label: 'Clear search',
                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => search.value = '', child: Padding(padding: const EdgeInsets.all(8), child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground))),
                  )
                : null,
          ),
          Segmented<_Tab>(
            scrollable: true,
            value: tab.value,
            onChanged: (v) => tab.value = v,
            options: [
              SegmentOption(value: _Tab.all, label: 'All', count: all.length),
              SegmentOption(value: _Tab.unread, label: 'Unread', count: unread),
              SegmentOption(value: _Tab.messages, label: 'Messages', count: counts.messages),
              SegmentOption(value: _Tab.academic, label: 'Academic', count: counts.academic),
              SegmentOption(value: _Tab.announcements, label: 'Announcements', count: counts.announcements),
            ],
          ),
        ],
      ),
    );

    Widget list;
    if (loading.value) {
      list = const LoadingState(label: 'Loading...');
    } else if (error.value != null && all.isEmpty) {
      list = Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(error: error.value, onRetry: load));
    } else if (filtered.isEmpty) {
      list = ListView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, 40),
        children: [
          RepaintBoundary(
            child: CustomPaint(
            painter: _DashedBorder(color: c.border, radius: Radii.xl),
            child: Container(
              padding: const EdgeInsets.all(Spacing.xxl),
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.xl)),
              child: Column(
                children: [
                  chip(isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50]!, Icon(LucideIcons.sparkles, size: 26, color: Palette.indigo[500]), size: 56, radius: 20),
                  const Padding(padding: EdgeInsets.only(top: Spacing.md), child: AppText('All caught up', variant: TextVariant.subheading)),
                  AppText(search.value.isNotEmpty ? 'No notifications match your search.' : 'New messages and test alerts will appear here.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                ],
              ),
            ),
            ),
          ),
        ],
      );
    } else {
      list = ListView.separated(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, 40),
        scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
        addAutomaticKeepAlives: false,
        itemCount: filtered.length,
        separatorBuilder: (_, _) => const SizedBox(height: Spacing.sm),
        itemBuilder: (_, i) {
          final item = filtered[i];
          final v = kindVisual(item.kind);
          return Tap(
            key: ValueKey(item.id),
            onTap: () => onItem(item),
            haptic: false,
            child: Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(
                color: item.isRead ? c.card : (isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : Palette.indigo[50]),
                border: Border.all(color: item.isRead ? c.cardBorder : (isDark ? Palette.indigo[800]! : Palette.indigo[200]!)),
                borderRadius: BorderRadius.circular(Radii.lg),
              ),
              child: Row(
                spacing: Spacing.md,
                children: [
                  chip(v.bg, Icon(v.icon, size: 18, color: v.fg)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Row(
                          spacing: 6,
                          children: [
                            Flexible(child: AppText(item.title, variant: TextVariant.label, maxLines: 1)),
                            // Reminders are excluded from the unread count, so they must not show its dot either.
                            if (!item.isRead && !item.isReminder) Container(width: 8, height: 8, decoration: BoxDecoration(color: Palette.indigo[600], shape: BoxShape.circle)),
                          ],
                        ),
                        AppText(item.message, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                        AppText(formatRelativeTime(item.createdAt), variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  ),
                  Row(
                    spacing: 2,
                    children: [
                      AppBadge(label: v.cta, tone: BadgeTone.primary),
                      Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Notifications'),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: Column(children: [header, Expanded(child: list)]),
      ),
    );
  }
}

/// RN `borderStyle: 'dashed'` for the empty card.
class _DashedBorder extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedBorder({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
        d += 10;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color || old.radius != radius;
}
