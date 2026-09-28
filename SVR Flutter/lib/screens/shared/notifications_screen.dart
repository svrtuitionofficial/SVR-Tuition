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
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_online.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../shell/notification_bell.dart' show unreadCountProvider;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'notifications/notification_feed.dart';
import 'notifications/notification_tile.dart';

export 'notifications/notification_feed.dart' show NotificationItem, NotificationKind, fetchFeedPage;

enum NotificationFilter { all, unread, messages, academic, attendance, fees, announcements }

const _academic = {NotificationKind.homeworkDue, NotificationKind.testDue, NotificationKind.result, NotificationKind.academic};
const _announcements = {NotificationKind.announcement, NotificationKind.general};

bool inFilter(NotificationItem i, NotificationFilter f) => switch (f) {
  NotificationFilter.all => true,
  NotificationFilter.unread => i.isUnread,
  NotificationFilter.messages => i.kind == NotificationKind.message,
  NotificationFilter.academic => _academic.contains(i.kind),
  NotificationFilter.attendance => i.kind == NotificationKind.attendance,
  NotificationFilter.fees => i.kind == NotificationKind.fees,
  NotificationFilter.announcements => _announcements.contains(i.kind),
};

const _filterLabels = {
  NotificationFilter.all: 'All',
  NotificationFilter.unread: 'Unread',
  NotificationFilter.messages: 'Messages',
  NotificationFilter.academic: 'Academic',
  NotificationFilter.attendance: 'Attendance',
  NotificationFilter.fees: 'Fees',
  NotificationFilter.announcements: 'Announcements',
};

/// Unread rows per filter over the loaded feed (the chips' badges). One pass.
Map<NotificationFilter, int> unreadByFilter(Iterable<NotificationItem> items) {
  final out = {for (final f in NotificationFilter.values) f: 0};
  for (final i in items) {
    if (!i.isUnread) continue;
    for (final f in NotificationFilter.values) {
      if (inFilter(i, f)) out[f] = out[f]! + 1;
    }
  }
  return out;
}

/// Day sections (plus the pinned "Due soon" reminders) for the rows that pass [filter] and [search].
List<({NotificationGroup group, List<NotificationItem> items})> groupFeed(
  Iterable<NotificationItem> items,
  NotificationFilter filter,
  String search,
  int startOfTodayMs,
) {
  final out = <NotificationGroup, List<NotificationItem>>{};
  for (final i in items) {
    if (!inFilter(i, filter)) continue;
    if (search.isNotEmpty && !i.title.toLowerCase().contains(search) && !i.message.toLowerCase().contains(search)) continue;
    (out[groupOf(i, startOfTodayMs)] ??= []).add(i);
  }
  return [
    for (final g in NotificationGroup.values)
      if (out[g] case final items?) (group: g, items: items),
  ];
}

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

/// Rows within this distance of the top take realtime inserts in place; further down they wait behind the pill.
const _liveEdge = 80.0;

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
    final online = ref.watch(onlineProvider).value ?? true;
    final unreadTotal = ref.watch(unreadCountProvider);
    final layout = useLayout();
    final filter = useState(NotificationFilter.all);
    final searchCtl = useTextEditingController();
    // Keystrokes stay in the field; the list re-filters once typing pauses.
    final search = useDebouncedText(searchCtl, 200).trim().toLowerCase();
    final scroll = useScrollController();

    // Keyset pages over messages + notifications (+ reminders on page one). The first page is cached, so the bell
    // tap paints the last inbox instantly and revalidates behind it; older pages load as the list nears its end.
    final paged = usePagedQuery<NotificationItem>(
      (page) => uid == null || role == null ? Future.value(const <NotificationItem>[]) : fetchFeedPage(uid, role, after: page.after, size: page.size),
      cacheKey: uid == null ? null : 'notifications:$uid',
      keys: [uid, role],
      enabled: uid != null && role != null,
      idOf: (i) => i.id,
      decodeItem: (j) => NotificationItem.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (i) => i.toJson(),
    );
    final pagedRef = useRef(paged);
    pagedRef.value = paged;

    final dismissed = useState<Set<String>>(
      uid == null ? const {} : Storage.getJSONSync<List<dynamic>>(_dismissedKey(uid), const []).whereType<String>().toSet(),
    );
    void saveDismissed(Set<String> next) {
      dismissed.value = next;
      if (uid != null) Storage.setJSON(_dismissedKey(uid), next.skip(math.max(0, next.length - _dismissedCap)).toList());
    }

    final all = useMemoized(
      () => dismissed.value.isEmpty
          ? paged.items
          : [
              for (final i in paged.items)
                if (!dismissed.value.contains(i.id)) i,
            ],
      [paged.items, dismissed.value],
    );
    final unread = useMemoized(() => unreadByFilter(all), [all]);
    final groups = useMemoized(() => groupFeed(all, filter.value, search, DateUtils.dateOnly(DateTime.now()).millisecondsSinceEpoch), [
      all,
      filter.value,
      search,
    ]);
    // Header count: the server-wide number (bell) when known, never less than what is loaded here.
    final unreadCount = math.max(unreadTotal, unread[NotificationFilter.all]!);

    // Multi-select (long-press). Empty = normal mode.
    final selected = useState<Set<String>>(const {});
    final selecting = selected.value.isNotEmpty;
    void toggleSelect(NotificationItem i) {
      haptics.selection();
      final next = {...selected.value};
      if (!next.remove(i.id)) next.add(i.id);
      selected.value = next;
    }

    // Realtime inserts that arrived while the reader was scrolled down: shown as a "N new" pill, merged on tap
    // (or when they scroll back to the top) so the list never jumps under their finger.
    final pending = useState<List<NotificationItem>>(const []);
    void mergePending({bool toTop = false}) {
      final incoming = pending.value;
      if (incoming.isEmpty) return;
      pending.value = const [];
      pagedRef.value.update((items) => mergeFeed(items, incoming));
      if (toTop && scroll.hasClients) {
        scroll.animateTo(
          0,
          duration: Duration(milliseconds: (320 * perf.motionScale).round().clamp(1, 400)),
          curve: Curves.easeOutCubic,
        );
      }
    }

    final mergeRef = useRef(mergePending);
    mergeRef.value = mergePending;
    useEffect(() {
      void onScroll() {
        if (scroll.position.pixels <= 0) mergeRef.value();
      }

      scroll.addListener(onScroll);
      return () => scroll.removeListener(onScroll);
    }, [scroll]);

    // Realtime: patch the loaded pages in place from the payloads (no refetch). Events are coalesced — a bulk
    // "mark all read" replicates one UPDATE per row — and applied in a single rebuild.
    useEffect(() {
      if (uid == null || role == null) return null;
      final queue = <PostgresChangePayload>[];
      Timer? flush;
      var alive = true;

      Future<void> apply() async {
        final batch = [...queue];
        queue.clear();
        final newSenders = [
          for (final p in batch)
            if (p.table == 'messages' && p.eventType == PostgresChangeEvent.insert) ?p.newRecord['sender_id'] as String?,
        ];
        try {
          await resolveSenders(newSenders);
        } catch (_) {
          // Falls back to the role's generic sender name.
        }
        if (!alive) return;
        final incoming = <NotificationItem>[];
        final patches = <PostgresChangePayload>[];
        for (final p in batch) {
          if (p.eventType == PostgresChangeEvent.insert) {
            incoming.add(p.table == 'messages' ? messageItem(p.newRecord, role) : storedItem(p.newRecord));
          } else {
            patches.add(p);
          }
        }
        if (patches.isNotEmpty) {
          pagedRef.value.update((items) {
            var list = items;
            final removed = <String>{};
            final replaced = <NotificationItem>[];
            for (final p in patches) {
              final isMessage = p.table == 'messages';
              final prefix = isMessage ? 'msg' : 'notif';
              if (p.eventType == PostgresChangeEvent.delete) {
                removed.add('$prefix-${p.oldRecord['id']}');
              } else if (!isMessage && list.any((i) => i.id == 'notif-${p.newRecord['id']}')) {
                replaced.add(storedItem(p.newRecord));
              } else {
                list = _patchRead(list, {'$prefix-${p.newRecord['id']}'}, (isMessage ? p.newRecord['is_read'] : p.newRecord['read']) == true);
              }
            }
            if (removed.isNotEmpty) {
              list = [
                for (final i in list)
                  if (!removed.contains(i.id)) i,
              ];
            }
            return replaced.isEmpty ? list : [for (final i in list) replaced.where((r) => r.id == i.id).firstOrNull ?? i];
          });
        }
        if (incoming.isEmpty) return;
        final atTop = !scroll.hasClients || scroll.position.pixels <= _liveEdge;
        if (atTop && pending.value.isEmpty) {
          pagedRef.value.update((items) => mergeFeed(items, incoming));
        } else {
          pending.value = mergeFeed(pending.value, incoming);
        }
      }

      void onChange(PostgresChangePayload p) {
        queue.add(p);
        flush?.cancel();
        flush = Timer(const Duration(milliseconds: 300), apply);
      }

      final channel = supabase
          .channel('notification-page-realtime-$uid')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: uid),
            callback: onChange,
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: uid),
            callback: onChange,
          )
          .subscribe();
      return () {
        alive = false;
        flush?.cancel();
        supabase.removeChannel(channel);
      };
    }, [uid, role]);

    final bell = ref.read(unreadCountProvider.notifier);

    Future<void> markAllRead() async {
      if (uid == null) return;
      final before = paged.items;
      final beforeCount = unreadTotal;
      paged.update((items) => [for (final i in items) i.read()]);
      pending.value = [for (final i in pending.value) i.read()];
      bell.adjust(-unreadTotal);
      haptics.successPattern();
      try {
        // One bulk UPDATE per table (not one per row).
        await Future.wait([
          supabase.from('notifications').update({'read': true}).eq('user_id', uid).eq('read', false),
          supabase.from('messages').update({'is_read': true}).eq('receiver_id', uid).eq('is_read', false),
        ]);
        toast.success('All notifications marked as read');
      } catch (_) {
        if (context.mounted) paged.update((_) => before);
        bell.adjust(beforeCount);
        toast.error('Could not mark notifications as read');
      }
    }

    /// Optimistic read state for one or many rows (one UPDATE per table), rolled back if the write fails.
    Future<void> setRead(Iterable<NotificationItem> rows, bool read) async {
      if (uid == null) return;
      // Un-reading a chat message would revoke the sender's blue tick, so messages only go one way.
      final targets = [
        for (final i in rows)
          if (i.isRead != read && (i.source == NotificationSource.stored || (read && i.source == NotificationSource.message))) i,
      ];
      if (targets.isEmpty) return;
      final stored = [
        for (final i in targets)
          if (i.source == NotificationSource.stored) i.rowId,
      ];
      final messages = [
        for (final i in targets)
          if (i.source == NotificationSource.message) i.rowId,
      ];
      final ids = {for (final i in targets) i.id};
      paged.update((items) => _patchRead(items, ids, read));
      bell.adjust(read ? -targets.length : targets.length);
      try {
        await Future.wait([
          if (stored.isNotEmpty) supabase.from('notifications').update({'read': read}).inFilter('id', stored).eq('user_id', uid),
          if (messages.isNotEmpty) supabase.from('messages').update({'is_read': true}).inFilter('id', messages).eq('receiver_id', uid),
        ]);
      } catch (_) {
        if (context.mounted) pagedRef.value.update((items) => _patchRead(items, ids, !read));
        bell.adjust(read ? targets.length : -targets.length);
        toast.error('Could not update notification');
      }
    }

    VoidCallback? toggleFor(NotificationItem item) => switch (item.source) {
      NotificationSource.stored => () => setRead([item], !item.isRead),
      NotificationSource.message when !item.isRead => () => setRead([item], true),
      _ => null,
    };

    void dismissAll(List<NotificationItem> rows) {
      if (rows.isEmpty) return;
      saveDismissed({...dismissed.value, for (final i in rows) i.id});
      // Clearing a row is "done with it": the bell must not keep counting it.
      setRead(rows.where((i) => i.isUnread), true);
      haptics.lightClick();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
            content: Text(rows.length == 1 ? 'Notification dismissed' : '${rows.length} notifications dismissed'),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () {
                if (context.mounted) saveDismissed({...dismissed.value}..removeAll(rows.map((i) => i.id)));
              },
            ),
          ),
        );
    }

    void dismiss(NotificationItem item) => dismissAll([item]);

    // The undo snackbar belongs to this screen: leaving it must not strand an Undo that targets disposed state.
    // (Looked up during build: an inherited lookup inside the effect's first run asserts in debug builds.)
    final messenger = useRef<ScaffoldMessengerState?>(null);
    messenger.value = ScaffoldMessenger.maybeOf(context);
    useEffect(
      () =>
          () => messenger.value?.hideCurrentSnackBar(),
      const [],
    );

    void open(NotificationItem item) {
      if (selecting) return toggleSelect(item);
      haptics.lightClick();
      if (item.isUnread) setRead([item], true);
      if (roleTarget(item.link, role) != null) {
        openWebPath(ref, item.link);
      } else {
        showDetail(context, item, toggleFor(item), () => dismiss(item));
      }
    }

    final visibleIds = [
      for (final g in groups)
        for (final i in g.items) i.id,
    ];
    final selectedRows = selecting
        ? [
            for (final i in all)
              if (selected.value.contains(i.id)) i,
          ]
        : const <NotificationItem>[];

    final hpad = math.max(layout.gutter, (layout.width - (layout.contentMaxWidth ?? layout.width)) / 2);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);
    final filtering = filter.value != NotificationFilter.all || search.isNotEmpty;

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
                        unreadCount > 0 ? '$unreadCount unread update${unreadCount == 1 ? '' : 's'}' : 'All caught up',
                        key: ValueKey(unreadCount),
                        variant: TextVariant.small,
                        tone: unreadCount > 0 ? TextTone.primary : TextTone.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (unreadCount > 0)
                AppButton(
                  title: 'Mark all read',
                  variant: ButtonVariant.ghost,
                  size: ButtonSize.sm,
                  onPressed: markAllRead,
                  icon: Icon(LucideIcons.checkCheck, size: 14, color: c.primary),
                ),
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
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: searchCtl.clear,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
                        ),
                      ),
                    ),
            ),
          ),
          if (!online && paged.items.isNotEmpty)
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.wifiOff, size: 14, color: c.mutedForeground),
                const Expanded(
                  child: AppText('Offline — showing saved notifications', variant: TextVariant.small, tone: TextTone.muted),
                ),
              ],
            ),
        ],
      ),
    );

    final filters = PinnedHeaderSliver(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.background,
          border: Border(
            bottom: BorderSide(color: c.border, width: hairline),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.sm, hpad, Spacing.sm),
          child: Segmented<NotificationFilter>(
            scrollable: true,
            value: filter.value,
            onChanged: (v) {
              haptics.selection();
              filter.value = v;
            },
            options: [
              for (final f in NotificationFilter.values)
                // Badges are unread counts; "All" carries the inbox-wide number from the bell.
                SegmentOption(
                  value: f,
                  label: _filterLabels[f]!,
                  count: switch (f == NotificationFilter.all ? unreadCount : unread[f]!) {
                    0 => null,
                    final n => n,
                  },
                ),
            ],
          ),
        ),
      ),
    );

    // Entrance: each row animates the first time it is ever built (initial paint, or a realtime arrival),
    // staggered only right after the screen opens and only within the device's stagger budget. Lite: static.
    final seen = useRef(<String>{});
    final openedAt = useMemoized(() => DateTime.now().millisecondsSinceEpoch);
    final animateRows = perf.level != PerfLevel.lite && perf.motionScale > 0;
    int entranceFor(String id, int index) {
      if (!seen.value.add(id) || !animateRows || index >= perf.staggerLimit) return -1;
      return DateTime.now().millisecondsSinceEpoch - openedAt < 1200 ? 60 + index * 35 : 0;
    }

    final slivers = <Widget>[SliverToBoxAdapter(child: header), filters];
    if (paged.loading && paged.items.isEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.lg, hpad, 0),
          sliver: const SliverToBoxAdapter(child: SkeletonList(count: 6, lines: 2)),
        ),
      );
    } else if (paged.error != null && paged.items.isEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.all(hpad),
          sliver: SliverToBoxAdapter(
            child: ErrorState(error: paged.error, onRetry: paged.refetch),
          ),
        ),
      );
    } else if (groups.isEmpty && !paged.hasMore) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.lg, hpad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptyInbox(
              isDark: isDark,
              message: search.isNotEmpty
                  ? 'No notifications match your search.'
                  : filter.value == NotificationFilter.all
                  ? 'New messages and test alerts will appear here.'
                  : 'Nothing in ${_filterLabels[filter.value]} right now.',
            ),
          ),
        ),
      );
    } else {
      var offset = 0;
      for (final (:group, :items) in groups) {
        final base = offset;
        offset += items.length;
        final index = {for (var i = 0; i < items.length; i++) items[i].id: i};
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: hpad),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: NotificationGroupHeader(label: group.label, count: items.length),
                ),
                DecoratedSliver(
                  // Foreground: the hairline frame stays on top of the rows' own fills.
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border.all(color: c.cardBorder, width: hairline),
                    borderRadius: BorderRadius.circular(Radii.xl),
                  ),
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
                        selected: selecting ? selected.value.contains(item.id) : null,
                        onTap: () => open(item),
                        onLongPress: () {
                          haptics.mediumClick();
                          toggleSelect(item);
                        },
                        onToggleRead: toggleFor(item),
                        onDismiss: () => dismiss(item),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      }
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hpad, Spacing.md, hpad, Spacing.xxxl + MediaQuery.paddingOf(context).bottom),
          sliver: SliverToBoxAdapter(
            // Filtered views page on demand: a filter matching nothing must not auto-walk the whole history.
            child: paged.hasMore || paged.moreError != null
                ? Center(
                    child: PagedFooter(data: paged, auto: !filtering),
                  )
                : const Center(
                    child: AppText('No older notifications', variant: TextVariant.small, tone: TextTone.muted),
                  ),
          ),
        ),
      );
    }

    final appBar = selecting
        ? AppBar(
            backgroundColor: c.card,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            foregroundColor: c.foreground,
            leading: IconButton(
              tooltip: 'Cancel selection',
              onPressed: () => selected.value = const {},
              icon: Icon(LucideIcons.x, size: 20, color: c.foreground),
            ),
            title: Text(
              '${selected.value.length} selected',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: c.foreground),
            ),
            actions: [
              IconButton(
                tooltip: 'Select all',
                onPressed: () {
                  haptics.selection();
                  selected.value = selected.value.length == visibleIds.length ? const {} : visibleIds.toSet();
                },
                icon: Icon(LucideIcons.listChecks, size: 20, color: c.foreground),
              ),
              IconButton(
                tooltip: 'Mark read',
                onPressed: () {
                  setRead(selectedRows, true);
                  haptics.successPattern();
                  selected.value = const {};
                },
                icon: Icon(LucideIcons.mailOpen, size: 20, color: c.foreground),
              ),
              IconButton(
                tooltip: 'Dismiss',
                onPressed: () {
                  dismissAll(selectedRows);
                  selected.value = const {};
                },
                icon: Icon(LucideIcons.bellOff, size: 20, color: c.foreground),
              ),
            ],
          )
        : stackAppBar(
            context,
            ref,
            'Notifications',
            actions: [
              IconButton(
                tooltip: 'Notification settings',
                onPressed: () => context.pushShared('notification-settings'),
                icon: Icon(LucideIcons.settings2, size: 20, color: c.foreground),
              ),
            ],
          );

    return PopScope(
      // Back leaves selection mode first, like every native inbox.
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) selected.value = const {};
      },
      child: Scaffold(
        backgroundColor: c.background,
        appBar: appBar,
        body: Stack(
          children: [
            RefreshIndicator(
              onRefresh: () async {
                pending.value = const [];
                await paged.refresh();
              },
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
            Positioned(
              left: 0,
              right: 0,
              bottom: Spacing.lg + MediaQuery.paddingOf(context).bottom,
              child: Center(
                child: _NewPill(count: pending.value.length, onTap: () => mergePending(toTop: true)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "3 new" chip for realtime arrivals held back while the reader is scrolled down.
class _NewPill extends ConsumerWidget {
  final int count;
  final VoidCallback onTap;
  const _NewPill({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perf = ref.watch(perfProvider);
    final pill = Tap(
      onTap: onTap,
      semanticsLabel: '$count new notification${count == 1 ? '' : 's'}, show',
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
        decoration: BoxDecoration(
          color: Palette.indigo[600],
          borderRadius: BorderRadius.circular(Radii.full),
          boxShadow: perf.shadows ? const [BoxShadow(color: Color(0x330f172a), blurRadius: 12, offset: Offset(0, 4))] : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            const Icon(LucideIcons.arrowUp, size: 15, color: Palette.white),
            Text(
              '$count new',
              style: const TextStyle(color: Palette.white, fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ],
        ),
      ),
    );
    return IgnorePointer(
      ignoring: count == 0,
      child: AnimatedScale(
        scale: count == 0 ? 0 : 1,
        duration: Duration(milliseconds: perf.level == PerfLevel.lite ? 0 : (220 * perf.motionScale).round()),
        curve: Curves.easeOutBack,
        child: pill,
      ),
    );
  }
}

/// Bottom sheet with the full text: shown on tap when the row has no in-app destination.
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
                  if (item.senderName != null && item.senderName!.isNotEmpty)
                    AppText('From: ${item.senderName}', variant: TextVariant.small, tone: TextTone.muted),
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
                  child: AppButton(
                    title: 'Dismiss',
                    variant: ButtonVariant.outline,
                    icon: Icon(LucideIcons.bellOff, size: 16, color: c.foreground),
                    onPressed: () => then(onDismiss),
                  ),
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
  final String message;
  final bool isDark;
  const _EmptyInbox({required this.message, required this.isDark});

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
                  decoration: BoxDecoration(
                    color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50],
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(LucideIcons.sparkles, size: 26, color: Palette.indigo[500]),
                ),
                const Padding(
                  padding: EdgeInsets.only(top: Spacing.md),
                  child: AppText('All caught up', variant: TextVariant.subheading),
                ),
                AppText(message, variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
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
