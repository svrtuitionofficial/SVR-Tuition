import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/auth_provider.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'notifications/notification_feed.dart';
import 'notifications/notification_tile.dart';

export 'notifications/notification_feed.dart' show NotificationItem, NotificationKind, fetchNotificationFeed;

enum _Tab { all, unread, messages, academic, announcements }

const _academic = {NotificationKind.homeworkDue, NotificationKind.testDue, NotificationKind.result};
const _announcements = {NotificationKind.announcement, NotificationKind.general};

bool _inTab(NotificationItem i, _Tab tab) => switch (tab) {
      _Tab.all => true,
      _Tab.unread => i.isUnread,
      _Tab.messages => i.kind == NotificationKind.message,
      _Tab.academic => _academic.contains(i.kind),
      _Tab.announcements => _announcements.contains(i.kind),
    };

/// Swiped-away rows (local only: `notifications` has no DELETE policy, and a chat message must never be deleted
/// from an inbox). Capped so the list cannot grow without bound.
String _dismissedKey(String uid) => 'svr:notif-dismissed:$uid';
const _dismissedCap = 400;

/// Apply one flag change to a feed; returns [list] itself when nothing changed.
List<NotificationItem> _patchRead(List<NotificationItem> list, Set<String> ids, bool read) {
  var changed = false;
  final next = [
    for (final i in list)
      if (ids.contains(i.id) && i.isRead != read)
        () {
          changed = true;
          return i.copyWith(isRead: read);
        }()
      else
        i,
  ];
  return changed ? next : list;
}

class NotificationsScreen extends HookConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(profileProvider.select((p) => p?.id));
    final role = ref.watch(roleProvider);
    final toast = ref.read(toastProvider);
    final perf = ref.watch(perfProvider);
    final layout = useLayout();
    final tab = useState(_Tab.all);
    final searchCtl = useTextEditingController();
    // Keystrokes stay in the field; the list re-filters once typing pauses.
    final search = useDebouncedText(searchCtl, 200).trim().toLowerCase();
    final scroll = useScrollController();

    // How many rows of each source the feed holds. Refetches (resume, realtime reconnect, pull) ask for the
    // whole window so rows the user already paged to never vanish from under them.
    final window = useRef((messages: kMessagePage, stored: kStoredPage));

    // Cached like every other screen: the bell tap paints the last feed instantly and revalidates behind it.
    final feed = useAsyncData<List<NotificationItem>>(
      () => uid == null || role == null
          ? Future.value(<NotificationItem>[])
          : fetchNotificationFeed(uid, role, messageLimit: window.value.messages, storedLimit: window.value.stored),
      cacheKey: uid == null ? null : 'notifications:$uid',
      keys: [uid, role],
      enabled: uid != null && role != null,
      decode: (j) => [for (final m in j as List) NotificationItem.fromJson(Map<String, dynamic>.from(m as Map))],
      encode: (v) => [for (final i in v) i.toJson()],
    );
    final loaded = feed.data ?? const <NotificationItem>[];

    final dismissed = useState<Set<String>>(uid == null ? const {} : Storage.getJSONSync<List<dynamic>>(_dismissedKey(uid), const []).whereType<String>().toSet());
    void saveDismissed(Set<String> next) {
      dismissed.value = next;
      if (uid != null) Storage.setJSON(_dismissedKey(uid), next.skip(math.max(0, next.length - _dismissedCap)).toList());
    }

    final all = useMemoized(() => dismissed.value.isEmpty ? loaded : [for (final i in loaded) if (!dismissed.value.contains(i.id)) i], [loaded, dismissed.value]);
    final stats = useMemoized(() {
      var unread = 0, messages = 0, academic = 0, announcements = 0;
      for (final i in all) {
        if (i.isUnread) unread++;
        switch (i.kind) {
          case NotificationKind.message:
            messages++;
          case NotificationKind.homeworkDue || NotificationKind.testDue || NotificationKind.result:
            academic++;
          case NotificationKind.announcement || NotificationKind.general:
            announcements++;
        }
      }
      return (unread: unread, messages: messages, academic: academic, announcements: announcements);
    }, [all]);

    // Grouped sections for the current tab + search: one pass, re-run only when its inputs change.
    final groups = useMemoized(() {
      final startOfToday = DateUtils.dateOnly(DateTime.now()).millisecondsSinceEpoch;
      final out = <NotificationGroup, List<NotificationItem>>{};
      for (final i in all) {
        if (!_inTab(i, tab.value)) continue;
        if (search.isNotEmpty && !i.title.toLowerCase().contains(search) && !i.message.toLowerCase().contains(search)) continue;
        (out[groupOf(i, startOfToday)] ??= []).add(i);
      }
      return [for (final g in NotificationGroup.values) if (out[g] case final items?) (group: g, items: items)];
    }, [all, tab.value, search]);

    // Paging state is derived from what the last fetch returned: a full window means older rows may exist.
    final msgLoaded = loaded.where((i) => i.source == NotificationSource.message).toList();
    final storedLoaded = loaded.where((i) => i.source == NotificationSource.stored).toList();
    final msgMore = msgLoaded.length >= window.value.messages;
    final storedMore = storedLoaded.length >= window.value.stored;
    final loadingMore = useState(false);

    Future<void> loadMore() async {
      if (loadingMore.value || feed.loading || uid == null || role == null || !(msgMore || storedMore)) return;
      loadingMore.value = true;
      try {
        final page = await fetchOlderNotifications(
          uid,
          role,
          messagesBefore: msgMore && msgLoaded.isNotEmpty ? msgLoaded.last.createdAt : null,
          storedBefore: storedMore && storedLoaded.isNotEmpty ? storedLoaded.last.createdAt : null,
        );
        if (!context.mounted) return;
        window.value = (
          messages: msgMore ? window.value.messages + kMessagePage : window.value.messages,
          stored: storedMore ? window.value.stored + kStoredPage : window.value.stored,
        );
        feed.setData((prev) => mergeFeed(prev ?? const [], page.items));
      } catch (_) {
        if (context.mounted) toast.error('Could not load older notifications');
      } finally {
        if (context.mounted) loadingMore.value = false;
      }
    }

    // Infinite scroll: prefetch the next page ~one screen before the end.
    final loadMoreRef = useRef(loadMore);
    loadMoreRef.value = loadMore;
    useEffect(() {
      void onScroll() {
        final p = scroll.position;
        if (p.extentAfter < p.viewportDimension) loadMoreRef.value();
      }

      scroll.addListener(onScroll);
      return () => scroll.removeListener(onScroll);
    }, [scroll]);

    // Realtime: patch the feed in place from the payloads instead of re-running the full query. Events are
    // coalesced (a bulk "mark all read" replicates one UPDATE per row) and applied in a single rebuild.
    useEffect(() {
      if (uid == null || role == null) return null;
      final pending = <PostgresChangePayload>[];
      Timer? flush;

      Future<void> apply() async {
        final batch = [...pending];
        pending.clear();
        final newSenders = [
          for (final p in batch)
            if (p.table == 'messages' && p.eventType == PostgresChangeEvent.insert) ?p.newRecord['sender_id'] as String?,
        ];
        try {
          await resolveSenders(newSenders);
        } catch (_) {
          // Falls back to the role's generic sender name.
        }
        if (!context.mounted) return;
        feed.setData((prev) {
          var list = prev ?? const <NotificationItem>[];
          final incoming = <NotificationItem>[];
          final removed = <String>{};
          for (final p in batch) {
            final isMessage = p.table == 'messages';
            final prefix = isMessage ? 'msg' : 'notif';
            switch (p.eventType) {
              case PostgresChangeEvent.insert:
                incoming.add(isMessage ? messageItem(p.newRecord, role) : storedItem(p.newRecord));
              case PostgresChangeEvent.update:
                final id = '$prefix-${p.newRecord['id']}';
                if (!isMessage && list.any((i) => i.id == id)) {
                  incoming.add(storedItem(p.newRecord));
                } else {
                  list = _patchRead(list, {id}, p.newRecord['is_read'] == true);
                }
              case PostgresChangeEvent.delete:
                removed.add('$prefix-${p.oldRecord['id']}');
              case PostgresChangeEvent.all:
                break;
            }
          }
          if (removed.isNotEmpty) list = [for (final i in list) if (!removed.contains(i.id)) i];
          return mergeFeed(list, incoming);
        });
      }

      void onChange(PostgresChangePayload p) {
        pending.add(p);
        flush?.cancel();
        flush = Timer(const Duration(milliseconds: 250), apply);
      }

      final channel = supabase
          .channel('notification-page-realtime-$uid')
          .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'messages', filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: uid), callback: onChange)
          .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'notifications', filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: uid), callback: onChange)
          .subscribe();
      return () {
        flush?.cancel();
        supabase.removeChannel(channel);
      };
    }, [uid, role]);

    Future<void> markAllRead() async {
      if (uid == null) return;
      final before = feed.data;
      feed.setData((prev) => [for (final i in prev ?? const <NotificationItem>[]) i.read()]);
      haptics.successPattern();
      try {
        await Future.wait([
          supabase.from('notifications').update({'read': true, 'is_read': true}).eq('user_id', uid),
          supabase.from('messages').update({'is_read': true}).eq('receiver_id', uid).eq('is_read', false),
        ]);
        toast.success('All notifications marked as read');
      } catch (_) {
        if (context.mounted) feed.setData((_) => before);
        toast.error('Could not mark notifications as read');
      }
    }

    /// Optimistic single-row read state, rolled back if the write fails.
    Future<void> setRead(NotificationItem item, bool read) async {
      if (uid == null || item.isRead == read) return;
      final write = switch (item.source) {
        // Un-reading a chat message would revoke the sender's blue tick, so messages only go one way.
        NotificationSource.message when read => supabase.from('messages').update({'is_read': true}).eq('id', item.rowId).eq('receiver_id', uid),
        NotificationSource.stored => supabase.from('notifications').update({'read': read, 'is_read': read}).eq('id', item.rowId).eq('user_id', uid),
        _ => null,
      };
      if (write == null) return;
      feed.setData((prev) => _patchRead(prev ?? const [], {item.id}, read));
      try {
        await write;
      } catch (_) {
        if (context.mounted) feed.setData((prev) => _patchRead(prev ?? const [], {item.id}, !read));
        toast.error('Could not update notification');
      }
    }

    VoidCallback? toggleFor(NotificationItem item) => switch (item.source) {
          NotificationSource.stored => () => setRead(item, !item.isRead),
          NotificationSource.message when !item.isRead => () => setRead(item, true),
          _ => null,
        };

    void dismiss(NotificationItem item) {
      saveDismissed({...dismissed.value, item.id});
      // Clearing a row is "done with it": the bell must not keep counting it.
      if (item.isUnread) setRead(item, true);
      haptics.lightClick();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          content: const Text('Notification dismissed'),
          action: SnackBarAction(label: 'Undo', onPressed: () {
            if (context.mounted) saveDismissed({...dismissed.value}..remove(item.id));
          }),
        ));
    }

    // The undo snackbar belongs to this screen: leaving it must not strand an Undo that targets disposed state.
    final messenger = ScaffoldMessenger.maybeOf(context);
    useEffect(() {
      return () => messenger?.hideCurrentSnackBar();
    }, [messenger]);

    void open(NotificationItem item) {
      haptics.lightClick();
      if (item.isUnread) setRead(item, true);
      final link = item.link;
      if (link != null && link.isNotEmpty && roleTarget(link, role) != null) {
        try {
          openWebPath(ref, link);
          return;
        } catch (_) {}
      }
      showDetail(context, item, toggleFor(item), () => dismiss(item));
    }

    final hpad = math.max(layout.gutter, (layout.width - (layout.contentMaxWidth ?? layout.width)) / 2);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    final header = Padding(
      padding: EdgeInsets.fromLTRB(hpad, Spacing.lg, hpad, Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: Palette.indigo[600], borderRadius: BorderRadius.circular(Radii.lg)),
                child: const Icon(LucideIcons.bellRing, size: 20, color: Palette.white),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppText('Notifications', variant: TextVariant.heading),
                    AnimatedSwitcher(
                      duration: Duration(milliseconds: (180 * perf.motionScale).round()),
                      child: AppText(
                        stats.unread > 0 ? '${stats.unread} unread update${stats.unread == 1 ? '' : 's'}' : 'All caught up',
                        key: ValueKey(stats.unread),
                        variant: TextVariant.small,
                        tone: stats.unread > 0 ? TextTone.primary : TextTone.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (stats.unread > 0) AppButton(title: 'Mark all read', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: markAllRead, icon: Icon(LucideIcons.checkCheck, size: 14, color: c.primary)),
            ],
          ),
          AppInput(
            controller: searchCtl,
            placeholder: 'Search...',
            textInputAction: TextInputAction.search,
            left: Icon(LucideIcons.search, size: 16, color: c.mutedForeground),
            // Only the clear button listens to keystrokes.
            right: ValueListenableBuilder<TextEditingValue>(
              valueListenable: searchCtl,
              builder: (_, v, _) => v.text.isEmpty
                  ? const SizedBox.shrink()
                  : Semantics(
                      button: true,
                      label: 'Clear search',
                      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: searchCtl.clear, child: Padding(padding: const EdgeInsets.all(8), child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground))),
                    ),
            ),
          ),
        ],
      ),
    );

    final filters = PinnedHeaderSliver(
      child: DecoratedBox(
        decoration: BoxDecoration(color: c.background, border: Border(bottom: BorderSide(color: c.border, width: hairline))),
        child: Padding(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.sm, hpad, Spacing.sm),
          child: Segmented<_Tab>(
            scrollable: true,
            value: tab.value,
            onChanged: (v) {
              haptics.selection();
              tab.value = v;
            },
            options: [
              SegmentOption(value: _Tab.all, label: 'All', count: all.length),
              SegmentOption(value: _Tab.unread, label: 'Unread', count: stats.unread),
              SegmentOption(value: _Tab.messages, label: 'Messages', count: stats.messages),
              SegmentOption(value: _Tab.academic, label: 'Academic', count: stats.academic),
              SegmentOption(value: _Tab.announcements, label: 'Announcements', count: stats.announcements),
            ],
          ),
        ),
      ),
    );

    // Entrance: each row animates the first time it is ever built (initial paint, or a realtime arrival),
    // staggered only right after the screen opens and only within the device's stagger budget.
    final seen = useRef(<String>{});
    final openedAt = useMemoized(() => DateTime.now().millisecondsSinceEpoch);
    int entranceFor(String id, int index) {
      if (!seen.value.add(id) || index >= perf.staggerLimit) return -1;
      return DateTime.now().millisecondsSinceEpoch - openedAt < 1200 ? 60 + index * 35 : 0;
    }

    final slivers = <Widget>[SliverToBoxAdapter(child: header), filters];
    if (feed.loading && loaded.isEmpty) {
      slivers.add(SliverPadding(padding: EdgeInsets.fromLTRB(hpad, Spacing.lg, hpad, 0), sliver: const SliverToBoxAdapter(child: SkeletonList(count: 6, lines: 2))));
    } else if (feed.error != null && loaded.isEmpty) {
      slivers.add(SliverPadding(padding: EdgeInsets.all(hpad), sliver: SliverToBoxAdapter(child: ErrorState(error: feed.error, onRetry: feed.refetch))));
    } else if (groups.isEmpty) {
      slivers.add(SliverPadding(padding: EdgeInsets.fromLTRB(hpad, Spacing.lg, hpad, 0), sliver: SliverToBoxAdapter(child: _EmptyInbox(searching: search.isNotEmpty, isDark: isDark))));
    } else {
      var offset = 0;
      for (final (:group, :items) in groups) {
        final base = offset;
        offset += items.length;
        final index = {for (var i = 0; i < items.length; i++) items[i].id: i};
        slivers.add(SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: hpad),
          sliver: SliverMainAxisGroup(slivers: [
            SliverToBoxAdapter(child: NotificationGroupHeader(label: group.label, count: items.length)),
            DecoratedSliver(
              // Foreground: the hairline frame stays on top of the rows' own fills.
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(border: Border.all(color: c.cardBorder, width: hairline), borderRadius: BorderRadius.circular(Radii.xl)),
              sliver: SliverList.builder(
                itemCount: items.length,
                addAutomaticKeepAlives: false,
                // Keyed lookup keeps each row's element (and its swipe state) when rows above it are removed.
                findChildIndexCallback: (key) => key is ValueKey<String> ? index[key.value] : null,
                itemBuilder: (_, i) {
                  final item = items[i];
                  return NotificationTile(
                    key: ValueKey(item.id),
                    item: item,
                    first: i == 0,
                    last: i == items.length - 1,
                    entranceDelay: entranceFor(item.id, base + i),
                    onTap: () => open(item),
                    onLongPress: () {
                      haptics.mediumClick();
                      showDetail(context, item, toggleFor(item), () => dismiss(item));
                    },
                    onToggleRead: toggleFor(item),
                    onDismiss: () => dismiss(item),
                  );
                },
              ),
            ),
          ]),
        ));
      }
      slivers.add(SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.lg, hpad, Spacing.xxxl + MediaQuery.paddingOf(context).bottom),
          child: Center(
            child: loadingMore.value
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                : msgMore || storedMore
                    ? AppButton(title: 'Load older', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: loadMore, icon: Icon(LucideIcons.chevronDown, size: 14, color: c.primary))
                    : const AppText('No older notifications', variant: TextVariant.small, tone: TextTone.muted),
          ),
        ),
      ));
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Notifications'),
      // Landscape: keep rows out from under the side notch / camera cut-out (no-op in portrait).
      body: SafeArea(
        top: false,
        bottom: false,
        child: RefreshIndicator(
          onRefresh: feed.refresh,
          color: c.primary,
          backgroundColor: c.card,
          child: CustomScrollView(
            controller: scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
            slivers: slivers,
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet with the full text: shown on tap when the row has no in-app destination, and on long-press.
void showDetail(BuildContext context, NotificationItem item, VoidCallback? onToggleRead, VoidCallback onDismiss) {
  showAppSheet<void>(
    context,
    title: item.title,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final c = ref.watch(colorsProvider);
        final role = ref.read(roleProvider);
        final routable = roleTarget(item.link, role) != null;
        void then(VoidCallback fn) {
          Navigator.of(ctx).pop();
          fn();
        }

        return Column(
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
            if (routable) AppButton(title: kindVisual(item.kind, ref.read(isDarkProvider)).cta, onPressed: () => then(() => openWebPath(ref, item.link))),
            Row(
              spacing: Spacing.sm,
              children: [
                if (onToggleRead != null)
                  Expanded(
                    child: AppButton(
                      title: item.isRead ? 'Mark unread' : 'Mark read',
                      variant: ButtonVariant.outline,
                      icon: Icon(item.isRead ? LucideIcons.mail : LucideIcons.mailOpen, size: 16, color: c.foreground),
                      onPressed: () => then(onToggleRead),
                    ),
                  ),
                Expanded(
                  child: AppButton(title: 'Dismiss', variant: ButtonVariant.outline, icon: Icon(LucideIcons.bellOff, size: 16, color: c.foreground), onPressed: () => then(onDismiss)),
                ),
              ],
            ),
            if (!routable) AppButton(title: 'Close', variant: ButtonVariant.ghost, onPressed: () => Navigator.of(ctx).pop()),
          ],
        );
      },
    ),
  );
}

class _EmptyInbox extends StatelessWidget {
  final bool searching;
  final bool isDark;
  const _EmptyInbox({required this.searching, required this.isDark});

  @override
  Widget build(BuildContext context) => Consumer(
        builder: (context, ref, _) {
          final c = ref.watch(colorsProvider);
          return RepaintBoundary(
            child: CustomPaint(
              painter: _DashedBorder(color: c.border, radius: Radii.xl),
              child: Container(
                padding: const EdgeInsets.all(Spacing.xxl),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.xl)),
                child: Column(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50], borderRadius: BorderRadius.circular(20)),
                      child: Icon(LucideIcons.sparkles, size: 26, color: Palette.indigo[500]),
                    ),
                    const Padding(padding: EdgeInsets.only(top: Spacing.md), child: AppText('All caught up', variant: TextVariant.subheading)),
                    AppText(searching ? 'No notifications match your search.' : 'New messages and test alerts will appear here.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          );
        },
      );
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
