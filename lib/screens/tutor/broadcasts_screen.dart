import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_tier.dart';
import '../../lib/haptics.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/batch_message_sheet.dart';

typedef _Row = Map<String, dynamic>;
typedef BroadcastRecipient = ({String id, bool read});

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

/// Table/column/RPC not deployed yet: the feature hides instead of erroring.
bool _missing(Object e) => e is PostgrestException && const {'42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'}.contains(e.code);

/// One batch message as the tutor sent it: the batch route inserts one `messages` row per student.
class Broadcast {
  final String text;
  final String sentAt;
  final List<BroadcastRecipient> recipients;
  const Broadcast({required this.text, required this.sentAt, required this.recipients});

  /// The batch route stores `'<title>\n\n<body>'`.
  String get title => text.split('\n').first.trim();
  String get body => text.contains('\n') ? text.substring(text.indexOf('\n')).trim() : '';
  int get readCount => recipients.where((r) => r.read).length;

  Map<String, dynamic> toJson() => {'text': text, 'at': sentAt, 'to': [for (final r in recipients) r.id], 'read': [for (final r in recipients) r.read]};
  factory Broadcast.fromJson(Map<String, dynamic> j) {
    final to = (j['to'] as List).map((e) => e.toString()).toList();
    final read = (j['read'] as List).map((e) => e == true).toList();
    return Broadcast(text: (j['text'] ?? '').toString(), sentAt: (j['at'] ?? '').toString(), recipients: [for (var i = 0; i < to.length; i++) (id: to[i], read: i < read.length && read[i])]);
  }
}

class _Group {
  final String text;
  final String sentAt;
  DateTime last;
  final to = <String, bool>{};
  _Group(this.text, this.sentAt, this.last);
}

/// Rebuilds broadcasts from the tutor's sent `messages` rows: identical text sent within [window] of the
/// previous copy is one send. Only groups reaching 2+ distinct students count (a 1:1 chat reply is not a
/// broadcast). Newest first; a student listed twice (same text to two of their batches) counts once.
List<Broadcast> groupBroadcasts(List<Map<String, dynamic>> rows, {Duration window = const Duration(minutes: 2)}) {
  final parsed = [
    for (final r in rows)
      if (DateTime.tryParse('${r['created_at']}') case final at?)
        (at: at, raw: '${r['created_at']}', text: (r['text'] ?? '').toString(), to: (r['receiver_id'] ?? '').toString(), read: r['is_read'] == true),
  ]..sort((a, b) => b.at.compareTo(a.at));
  final groups = <_Group>[];
  final open = <String, _Group>{};
  for (final p in parsed) {
    if (p.text.trim().isEmpty || p.to.isEmpty) continue;
    var g = open[p.text];
    if (g == null || g.last.difference(p.at) > window) {
      g = open[p.text] = _Group(p.text, p.raw, p.at);
      groups.add(g);
    }
    g.last = p.at;
    g.to.putIfAbsent(p.to, () => p.read);
  }
  return [
    for (final g in groups)
      if (g.to.length >= 2) Broadcast(text: g.text, sentAt: g.sentAt, recipients: [for (final e in g.to.entries) (id: e.key, read: e.value)]),
  ];
}

/// Sent rows of the last 30 days, newest first, up to 2000 (PostgREST serves 1000 a page).
Future<List<_Row>> _sentRows(String uid) async {
  final since = DateTime.now().subtract(const Duration(days: 30)).toUtc().toIso8601String();
  Future<List<_Row>> page(int from, {bool skipDeleted = true}) async {
    var q = supabase.from('messages').select('receiver_id, text, is_read, created_at').eq('sender_id', uid).gte('created_at', since);
    if (skipDeleted) q = q.isFilter('deleted_at', null);
    try {
      return await q.order('created_at', ascending: false).range(from, from + 999);
    } on PostgrestException catch (e) {
      // deleted_at (20260909_chat_edit_delete_forward.sql) not applied: read every row.
      if (skipDeleted && e.code == '42703') return page(from, skipDeleted: false);
      rethrow;
    }
  }

  final first = await page(0);
  return first.length < 1000 ? first : [...first, ...await page(1000)];
}

class TutorBroadcastsScreen extends HookConsumerWidget {
  const TutorBroadcastsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));

    final q = useAsyncData<List<Broadcast>>(
      () async {
        try {
          return groupBroadcasts(await _sentRows(uid));
        } catch (e) {
          if (_missing(e)) return const <Broadcast>[];
          rethrow;
        }
      },
      cacheKey: 'tutor-broadcasts:$uid',
      keys: [uid],
      encode: (list) => [for (final b in list) b.toJson()],
      decode: (j) => [for (final b in (j as List)) Broadcast.fromJson(Map<String, dynamic>.from(b as Map))],
    );
    // Prefetched so "New broadcast" opens instantly.
    final batches = useAsyncData<List<BatchLite>>(
      () async {
        final links = await supabase.from('batch_tutors').select('batches:batch_id(id, name, is_active)').eq('tutor_id', uid);
        final out = <BatchLite>[];
        for (final l in links) {
          final raw = l['batches'];
          final b = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
          if (b != null && b['is_active'] == true) out.add(BatchLite(id: (b['id'] ?? '').toString(), name: (b['name'] ?? '').toString()));
        }
        return out..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      },
      cacheKey: 'tutor-broadcast-batches:$uid',
      keys: [uid],
      encode: (list) => [for (final b in list) {'id': b.id, 'name': b.name}],
      decode: (j) => [for (final b in (j as List).whereType<Map>()) BatchLite(id: (b['id'] ?? '').toString(), name: (b['name'] ?? '').toString())],
    );

    Future<void> newBroadcast() async {
      haptics.lightClick();
      final list = batches.data ?? const <BatchLite>[];
      if (list.isEmpty) {
        ref.read(toastProvider).info(batches.loading ? 'Loading your batches…' : 'No active batches', batches.loading ? 'Try again in a moment.' : 'You need an active batch to send a broadcast.');
        return;
      }
      await showBatchMessageSheet(context, batches: list);
      if (context.mounted) await q.refresh();
    }

    final items = q.data ?? const <Broadcast>[];
    final bottomPad = Spacing.xxl + MediaQuery.paddingOf(context).bottom + 72; // clear the FAB

    Widget placeholder() {
      if (q.loading && q.data == null) return const SkeletonList(count: 4, lines: 3);
      if (q.error != null && q.data == null) return ErrorState(error: q.error, onRetry: q.refetch);
      return EmptyState(
        title: 'No broadcasts in the last 30 days',
        description: 'Send a message to a whole batch and see who has read it here.',
        icon: Icon(LucideIcons.megaphone, size: 26, color: c.mutedForeground),
        action: newBroadcast,
        actionLabel: 'New broadcast',
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Broadcasts'),
      // The empty state carries its own "New broadcast" button.
      floatingActionButton: items.isEmpty && !q.loading && q.error == null
          ? null
          : FloatingActionButton.extended(
              onPressed: newBroadcast,
              backgroundColor: c.primary,
              foregroundColor: Palette.white,
              icon: const Icon(LucideIcons.send, size: 18),
              label: const Text('New broadcast'),
            ),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: RefreshIndicator(
          onRefresh: q.refresh,
          color: c.primary,
          backgroundColor: c.card,
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, bottomPad),
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
            addAutomaticKeepAlives: false,
            itemCount: items.isEmpty ? 1 : items.length,
            separatorBuilder: (_, _) => const SizedBox(height: Spacing.md),
            itemBuilder: (context, i) {
              if (items.isEmpty) return placeholder();
              final b = items[i];
              return _BroadcastCard(key: ValueKey('${b.sentAt}|${b.title}'), broadcast: b, onTap: () => _showReceipts(context, b));
            },
          ),
        ),
      ),
    );
  }
}

class _BroadcastCard extends ConsumerWidget {
  final Broadcast broadcast;
  final VoidCallback onTap;
  const _BroadcastCard({super.key, required this.broadcast, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final b = broadcast;
    final total = b.recipients.length, read = b.readCount;
    final allRead = read == total;
    final tint = allRead ? (ref.watch(isDarkProvider) ? Palette.emerald[400]! : Palette.emerald[600]!) : c.primary;
    return Semantics(
      button: true,
      label: '${b.title}. Read by $read of $total. Open read receipts',
      excludeSemantics: true,
      child: AppCard(
        onTap: () {
          haptics.lightClick();
          onTap();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Expanded(child: AppText(b.title.isEmpty ? 'Broadcast' : b.title, variant: TextVariant.subheading, maxLines: 2)),
                AppText(formatRelativeTime(b.sentAt), variant: TextVariant.small, tone: TextTone.muted, style: _tabular),
              ],
            ),
            if (b.body.isNotEmpty) AppText(b.body, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.users, size: 14, color: c.mutedForeground),
                Expanded(child: AppText('$total recipients', variant: TextVariant.small, tone: TextTone.muted, style: _tabular, maxLines: 1)),
                Icon(allRead ? LucideIcons.checkCheck : LucideIcons.check, size: 14, color: tint),
                AppText('Read $read / $total', variant: TextVariant.label, color: tint, style: _tabular),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.full),
              child: LinearProgressIndicator(value: total == 0 ? 0 : read / total, minHeight: 6, color: tint, backgroundColor: c.muted),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showReceipts(BuildContext context, Broadcast b) => showAppSheet<void>(
      context,
      title: b.title.isEmpty ? 'Broadcast' : b.title,
      subtitle: 'Sent ${formatDateTime(b.sentAt)}',
      scroll: false,
      builder: (_) => _ReceiptsBody(broadcast: b),
    );

class _ReceiptsBody extends HookConsumerWidget {
  final Broadcast broadcast;
  const _ReceiptsBody({required this.broadcast});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final b = broadcast;
    final unreadIds = useMemoized(() => [for (final r in b.recipients) if (!r.read) r.id], [b]);
    final tab = useState(unreadIds.isEmpty); // true = Read tab
    final nudging = useState(false);
    final nudged = useState(false);

    final names = useAsyncData<Map<String, String>>(
      () async {
        final ids = [for (final r in b.recipients) r.id];
        final parts = await Future.wait([
          for (var i = 0; i < ids.length; i += 200) supabase.from('profiles').select('id, full_name, email').inFilter('id', ids.sublist(i, (i + 200).clamp(0, ids.length))),
        ]);
        return {
          for (final p in parts.expand((x) => x))
            (p['id'] ?? '').toString(): ((p['full_name'] as String?)?.trim().isNotEmpty == true ? p['full_name'] as String : (p['email'] ?? 'Student').toString()),
        };
      },
      keys: [b.sentAt, b.text],
    );

    final shown = useMemoized(() {
      final list = [for (final r in b.recipients) if (r.read == tab.value) r.id];
      final n = names.data ?? const <String, String>{};
      return list..sort((x, y) => (n[x] ?? '').toLowerCase().compareTo((n[y] ?? '').toLowerCase()));
    }, [b, tab.value, names.data]);

    Future<void> nudge() async {
      if (unreadIds.isEmpty || nudging.value) return;
      haptics.mediumClick();
      nudging.value = true;
      try {
        // The route rejects the whole call (403) if any target left this tutor's batches since the broadcast:
        // only nudge students still actively enrolled in one of them.
        final uid = ref.read(userIdProvider);
        final links = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid ?? '');
        final batchIds = [for (final l in links) (l['batch_id'] ?? '').toString()];
        final active = <String>{};
        if (batchIds.isNotEmpty) {
          final parts = await Future.wait([
            for (var i = 0; i < unreadIds.length; i += 200)
              supabase.from('enrollments').select('student_id').inFilter('batch_id', batchIds).inFilter('student_id', unreadIds.sublist(i, (i + 200).clamp(0, unreadIds.length))).eq('is_active', true),
          ]);
          active.addAll([for (final r in parts.expand((x) => x)) (r['student_id'] ?? '').toString()]);
        }
        final targets = [for (final id in unreadIds) if (active.contains(id)) id];
        if (targets.isEmpty) {
          toast.info('Nobody to nudge', 'The unread students are no longer in your batches.');
          return;
        }
        // The route takes at most 500 targets a call.
        for (var i = 0; i < targets.length; i += 500) {
          await api<Map<String, dynamic>?>('/api/notifications/send', method: 'POST', body: {
            'title': 'Reminder: ${b.title.isEmpty ? 'New message' : b.title}',
            'message': b.body.isNotEmpty ? b.body : 'You have an unread message from your teacher.',
            'recipients': [for (final id in targets.sublist(i, (i + 500).clamp(0, targets.length))) 'student:$id'],
            'type': 'announcement',
            'link': '/student/chat',
          });
        }
        nudged.value = true;
        haptics.successPattern();
        final skipped = unreadIds.length - targets.length;
        toast.success('Reminder sent', '${targets.length} student${targets.length == 1 ? '' : 's'} nudged${skipped > 0 ? ' ($skipped left your batches)' : ''}');
      } catch (e) {
        haptics.errorPattern();
        final body = e is ApiError ? e.body : null;
        toast.error('Could not send reminder', (body is Map ? body['error'] as String? : null) ?? errorMessage(e));
      } finally {
        if (context.mounted) nudging.value = false;
      }
    }

    final total = b.recipients.length, read = b.readCount;
    final top = <Widget>[
      if (b.body.isNotEmpty) AppText(b.body, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 4),
      Segmented<bool>(
        value: tab.value,
        options: [SegmentOption(value: false, label: 'Unread', count: total - read), SegmentOption(value: true, label: 'Read', count: read)],
        onChanged: (v) {
          haptics.selection();
          tab.value = v;
        },
      ),
    ];
    final Widget? placeholder = names.loading && names.data == null
        ? const SkeletonList(count: 3, lines: 1)
        : shown.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.lg),
                child: AppText(tab.value ? 'No one has read this yet.' : 'Everyone has read this.', tone: TextTone.muted, textAlign: TextAlign.center),
              )
            : null;
    Widget row(int i) {
      final id = shown[i];
      final name = names.data?[id] ?? 'Student';
      return ListRow(
        key: ValueKey(id),
        padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
        title: name,
        left: Avatar(name: name, size: 36),
        right: Icon(tab.value ? LucideIcons.checkCheck : LucideIcons.clock, size: 16, color: tab.value ? Palette.emerald[600] : c.mutedForeground),
      );
    }

    final nudgeButton = unreadIds.isEmpty
        ? null
        : AppButton(
            title: nudged.value ? 'Reminder sent' : 'Nudge unread (${unreadIds.length})',
            icon: Icon(nudged.value ? LucideIcons.check : LucideIcons.bellRing, size: 16, color: Palette.white),
            onPressed: nudged.value ? null : nudge,
            loading: nudging.value,
            fullWidth: true,
          );

    // Phone landscape: the sheet is ~320 dp tall, too short for the text, tabs and button to stay fixed around the
    // list (the list got ~20 dp). Scroll everything together instead; still lazy.
    if (MediaQuery.sizeOf(context).height < 500) {
      return CustomScrollView(
        shrinkWrap: true,
        slivers: [
          for (final w in top) SliverPadding(padding: const EdgeInsets.only(bottom: Spacing.md), sliver: SliverToBoxAdapter(child: w)),
          if (placeholder != null) SliverToBoxAdapter(child: placeholder) else SliverList.builder(itemCount: shown.length, itemBuilder: (_, i) => row(i)),
          if (nudgeButton != null) SliverPadding(padding: const EdgeInsets.only(top: Spacing.md), sliver: SliverToBoxAdapter(child: nudgeButton)),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        ...top,
        Flexible(
          child: placeholder ??
              ListView.builder(
                shrinkWrap: true,
                addAutomaticKeepAlives: false,
                itemCount: shown.length,
                itemBuilder: (_, i) => row(i),
              ),
        ),
        ?nudgeButton,
      ],
    );
  }
}
