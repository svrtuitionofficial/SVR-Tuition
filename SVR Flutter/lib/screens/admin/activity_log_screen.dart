import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/date_utils.dart' show formatRelativeTime, formatRupees, monthNames;
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../lib/payment_status.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Admin payment activity log (`/admin/activity`): who recorded / approved / rejected / edited / deleted
/// which fee, newest first. Source is `payment_audit` (20260928_payment_audit.sql); before that migration
/// runs, a feed derived from `payments` stands in.

const _page = 50;
const legacyActivityNotice = 'Full history (edits, deletions) starts once the audit migration is applied.';

enum AuditAction {
  recorded,
  approved,
  rejected,
  edited,
  deleted,
  statusChanged;

  String get db => this == statusChanged ? 'status_changed' : name;

  static AuditAction parse(Object? v) => values.firstWhere((a) => a.db == v, orElse: () => edited);
}

/// One log line, names already resolved (so the cached copy paints offline without a profiles lookup).
class ActivityEntry {
  final String id;
  final AuditAction action;
  /// 'System' when the change came from the service role (no signed-in actor).
  final String actorName;
  final String? actorRole;
  final String? studentName;
  final int? amount;
  final int? oldAmount;
  final String? method;
  final int? month;
  final int? year;
  final String? newStatus;
  final String at;

  const ActivityEntry({
    required this.id,
    required this.action,
    required this.actorName,
    this.actorRole,
    this.studentName,
    this.amount,
    this.oldAmount,
    this.method,
    this.month,
    this.year,
    this.newStatus,
    required this.at,
  });

  factory ActivityEntry.fromJson(Map<String, dynamic> j) => ActivityEntry(
        id: j['id'] as String,
        action: AuditAction.parse(j['action']),
        actorName: j['actorName'] as String? ?? 'System',
        actorRole: j['actorRole'] as String?,
        studentName: j['studentName'] as String?,
        amount: (j['amount'] as num?)?.toInt(),
        oldAmount: (j['oldAmount'] as num?)?.toInt(),
        method: j['method'] as String?,
        month: (j['month'] as num?)?.toInt(),
        year: (j['year'] as num?)?.toInt(),
        newStatus: j['newStatus'] as String?,
        at: j['at'] as String,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'action': action.db,
        'actorName': actorName,
        'actorRole': actorRole,
        'studentName': studentName,
        'amount': amount,
        'oldAmount': oldAmount,
        'method': method,
        'month': month,
        'year': year,
        'newStatus': newStatus,
        'at': at,
      };
}

class _Feed {
  final List<ActivityEntry> items;
  /// Derived from `payments` because `payment_audit` does not exist yet.
  final bool legacy;
  final bool more;
  /// Source rows consumed (the paging offset; a legacy payment row can yield two entries).
  final int rows;
  const _Feed({required this.items, required this.legacy, required this.more, required this.rows});

  _Feed append(_Feed next) {
    final seen = {for (final i in items) i.id};
    return _Feed(items: [...items, for (final i in next.items) if (seen.add(i.id)) i], legacy: next.legacy, more: next.more, rows: rows + next.rows);
  }

  factory _Feed.fromJson(Map<String, dynamic> j) => _Feed(
        items: [for (final m in j['items'] as List) ActivityEntry.fromJson(Map<String, dynamic>.from(m as Map))],
        legacy: j['legacy'] == true,
        more: j['more'] == true,
        rows: (j['rows'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'items': [for (final i in items) i.toJson()], 'legacy': legacy, 'more': more, 'rows': rows};
}

typedef _Person = ({String name, String? role});

/// PostgREST ≥ 12 answers a missing table with PGRST205; older servers pass Postgres' 42P01 through.
bool _auditMissing(PostgrestException e) =>
    e.code == '42P01' || e.code == 'PGRST205' || (e.message.contains('payment_audit') && (e.message.contains('does not exist') || e.message.contains('schema cache')));

/// One profiles query per page for the ids not seen on earlier pages.
Future<void> _resolve(Map<String, _Person> people, Iterable<Object?> ids) async {
  final missing = {for (final id in ids) if (id is String && !people.containsKey(id)) id};
  if (missing.isEmpty) return;
  final rows = await supabase.from('profiles').select('id, full_name, email, role').inFilter('id', missing.toList());
  for (final r in rows) {
    final name = (r['full_name'] as String?)?.trim();
    people[r['id'] as String] = (name: name != null && name.isNotEmpty ? name : (r['email'] as String?) ?? 'Unknown', role: r['role'] as String?);
  }
  // Deleted accounts: remember the miss so later pages do not ask again.
  for (final id in missing) {
    people.putIfAbsent(id, () => (name: 'Deleted user', role: null));
  }
}

String _actorName(Object? id, Map<String, _Person> people) => id == null ? 'System' : people[id]?.name ?? 'Unknown';

/// Keyset cursor: the last audit row already shown. Rows written in one statement share `created_at`, so `id`
/// breaks the tie — nothing is skipped or repeated when new activity lands at the top between two loads.
typedef AuditCursor = ({String at, String id});

/// PostgREST `or` filter for "older than [c]" in (created_at desc, id desc) order.
String auditKeyset(AuditCursor c) => 'created_at.lt."${c.at}",and(created_at.eq."${c.at}",id.lt.${c.id})';

Future<_Feed> _load(AuditAction? filter, int offset, int limit, Map<String, _Person> people, {bool legacy = false, AuditCursor? after}) async {
  if (!legacy) {
    try {
      var q = supabase.from('payment_audit').select('id, student_id, actor_id, actor_role, action, new_status, amount, old_amount, payment_method, month, year, created_at');
      if (filter != null) q = q.eq('action', filter.db);
      if (after != null) q = q.or(auditKeyset(after));
      final from = after == null ? offset : 0;
      final rows = await q.order('created_at', ascending: false).order('id', ascending: false).range(from, from + limit - 1);
      await _resolve(people, [for (final r in rows) ...[r['actor_id'], r['student_id']]]);
      return _Feed(
        items: [
          for (final r in rows)
            ActivityEntry(
              id: r['id'] as String,
              action: AuditAction.parse(r['action']),
              actorName: _actorName(r['actor_id'], people),
              actorRole: r['actor_id'] == null ? null : (r['actor_role'] as String?) ?? people[r['actor_id']]?.role,
              studentName: people[r['student_id']]?.name,
              amount: (r['amount'] as num?)?.toInt(),
              oldAmount: (r['old_amount'] as num?)?.toInt(),
              method: r['payment_method'] as String?,
              month: (r['month'] as num?)?.toInt(),
              year: (r['year'] as num?)?.toInt(),
              newStatus: r['new_status'] as String?,
              at: r['created_at'] as String,
            ),
        ],
        legacy: false,
        more: rows.length == limit,
        rows: rows.length,
      );
    } on PostgrestException catch (e) {
      if (!_auditMissing(e)) rethrow;
    }
  }
  return _loadLegacy(filter, offset, limit, people);
}

/// Pre-migration feed from `payments`, same derivation as the migration's backfill: recorded by `paid_by` at
/// `created_at`; approved / rejected by `verified_by` at `verified_at`, unless the recorder verified it in the
/// same breath (an admin recording a paid fee), so one action does not show twice.
Future<_Feed> _loadLegacy(AuditAction? filter, int offset, int limit, Map<String, _Person> people) async {
  if (filter != null && filter != AuditAction.recorded && filter != AuditAction.approved && filter != AuditAction.rejected) {
    return const _Feed(items: [], legacy: true, more: false, rows: 0);
  }
  final verification = filter == AuditAction.approved || filter == AuditAction.rejected;
  var q = supabase.from('payments').select('id, student_id, amount, status, payment_method, month, year, paid_by, verified_by, created_at, verified_at');
  if (verification) q = q.eq('status', filter == AuditAction.approved ? 'paid' : 'failed').not('verified_at', 'is', null);
  final rows = await q.order(verification ? 'verified_at' : 'created_at', ascending: false).range(offset, offset + limit - 1);
  await _resolve(people, [for (final r in rows) ...[r['paid_by'], r['verified_by'], r['student_id']]]);

  ActivityEntry entry(Map<String, dynamic> r, {required bool verified}) {
    final actor = verified ? r['verified_by'] : r['paid_by'];
    final status = normalizePaymentStatus(r['status']);
    return ActivityEntry(
      id: '${verified ? 'v' : 'r'}-${r['id']}',
      action: !verified ? AuditAction.recorded : status == 'failed' ? AuditAction.rejected : AuditAction.approved,
      actorName: _actorName(actor, people),
      actorRole: actor == null ? null : people[actor]?.role,
      studentName: people[r['student_id']]?.name,
      amount: (r['amount'] as num?)?.toInt(),
      method: r['payment_method'] as String?,
      month: (r['month'] as num?)?.toInt(),
      year: (r['year'] as num?)?.toInt(),
      newStatus: status,
      at: (verified ? r['verified_at'] : r['created_at']) as String,
    );
  }

  bool showVerification(Map<String, dynamic> r) {
    final status = normalizePaymentStatus(r['status']);
    final verifiedAt = DateTime.tryParse(r['verified_at'] as String? ?? '');
    if (verifiedAt == null || (status != 'paid' && status != 'failed')) return false;
    final createdAt = DateTime.tryParse(r['created_at'] as String? ?? '');
    final sameBreath = r['verified_by'] == r['paid_by'] && createdAt != null && !verifiedAt.isAfter(createdAt.add(const Duration(minutes: 1)));
    return !sameBreath;
  }

  final items = [
    for (final r in rows) ...[
      if (!verification) entry(r, verified: false),
      if (filter != AuditAction.recorded && showVerification(r)) entry(r, verified: true),
    ],
  ];
  // ponytail: "All" pages by created_at, so an old payment approved today sorts within its page, not at the
  // top of the feed. Temporary until the audit migration runs; merge two cursors if it has to stay.
  if (filter == null) {
    int ms(ActivityEntry e) => DateTime.tryParse(e.at)?.millisecondsSinceEpoch ?? 0;
    items.sort((a, b) => ms(b).compareTo(ms(a)));
  }
  return _Feed(items: items, legacy: true, more: rows.length == limit, rows: rows.length);
}

class AdminActivityLogScreen extends HookConsumerWidget {
  const AdminActivityLogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final listCacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));
    final toast = ref.read(toastProvider);
    final layout = useLayout();
    final filter = useState<AuditAction?>(null);
    // Names are cached across pages and filters: each page asks profiles only for ids it has not seen.
    final people = useRef(<String, _Person>{});
    // Source rows the feed holds. Refetches (resume, pull) ask for the whole window so paged rows stay put.
    final window = useRef(_page);
    final scroll = useScrollController();

    final feed = useAsyncData<_Feed>(
      () => _load(filter.value, 0, window.value, people.value),
      cacheKey: 'admin:payment-activity:${filter.value?.db ?? 'all'}',
      keys: [filter.value],
      decode: (j) => _Feed.fromJson(Map<String, dynamic>.from(j as Map)),
      encode: (f) => f.toJson(),
    );
    final data = feed.data;
    final items = data?.items ?? const <ActivityEntry>[];

    final loadingMore = useState(false);
    Future<void> loadMore() async {
      final d = feed.data;
      if (d == null || !d.more || loadingMore.value || feed.loading) return;
      final f = filter.value;
      loadingMore.value = true;
      try {
        final last = d.items.isEmpty ? null : d.items.last;
        final page = await _load(f, d.rows, _page, people.value, legacy: d.legacy, after: d.legacy || last == null ? null : (at: last.at, id: last.id));
        if (!context.mounted || filter.value != f) return;
        window.value = d.rows + page.rows;
        feed.setData((prev) => (prev ?? d).append(page));
      } catch (_) {
        if (context.mounted) toast.error('Could not load older activity');
      } finally {
        if (context.mounted) loadingMore.value = false;
      }
    }

    // Infinite scroll: fetch the next page about one screen before the end.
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

    final hpad = math.max(layout.gutter, (layout.width - (layout.contentMaxWidth ?? layout.width)) / 2);
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    final Widget? placeholder = feed.loading && data == null
        ? const SkeletonList(count: 6, lines: 2)
        : feed.error != null && data == null
            ? ErrorState(error: feed.error, onRetry: feed.refetch)
            : items.isEmpty
                ? EmptyState(
                    title: filter.value == null ? 'No payment activity yet' : 'Nothing here yet',
                    description: 'Payments recorded, approved or changed by staff show up here.',
                    icon: Icon(LucideIcons.rotateCcwClock, size: 26, color: c.mutedForeground),
                  )
                : null;
    final notice = data?.legacy == true ? const _LegacyNotice() : null;
    final footer = Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.md),
      child: Center(
        child: loadingMore.value
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
            : data?.more == true
                ? AppButton(title: 'Load more', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: loadMore, icon: Icon(LucideIcons.chevronDown, size: 14, color: c.primary))
                : const AppText('No older activity', variant: TextVariant.small, tone: TextTone.muted),
      ),
    );
    final head = notice == null ? 0 : 1;

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Payment Activity'),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(hpad, Spacing.md, hpad, Spacing.sm),
            child: Segmented<AuditAction?>(
              scrollable: true,
              value: filter.value,
              onChanged: (v) {
                if (v == filter.value) return;
                haptics.selection();
                window.value = _page;
                filter.value = v;
              },
              options: const [
                SegmentOption(value: null, label: 'All'),
                SegmentOption(value: AuditAction.recorded, label: 'Recorded'),
                SegmentOption(value: AuditAction.approved, label: 'Approved'),
                SegmentOption(value: AuditAction.rejected, label: 'Rejected'),
                SegmentOption(value: AuditAction.edited, label: 'Edited'),
                SegmentOption(value: AuditAction.deleted, label: 'Deleted'),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: feed.refresh,
              color: c.primary,
              backgroundColor: c.card,
              child: ListView.builder(
                controller: scroll,
                padding: EdgeInsets.fromLTRB(hpad, Spacing.sm, hpad, Spacing.xxl + safeBottom),
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
                addAutomaticKeepAlives: false,
                itemCount: head + (placeholder != null ? 1 : items.length + 1),
                itemBuilder: (context, index) {
                  if (index < head) return notice;
                  final i = index - head;
                  if (placeholder != null) return placeholder;
                  if (i == items.length) return footer;
                  final e = items[i];
                  return Padding(key: ValueKey(e.id), padding: const EdgeInsets.only(bottom: Spacing.sm), child: ActivityLogRow(entry: e));
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegacyNotice extends ConsumerWidget {
  const _LegacyNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      margin: const EdgeInsets.only(bottom: Spacing.sm),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
      decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(LucideIcons.info, size: 16, color: c.mutedForeground)),
          const Expanded(child: AppText(legacyActivityNotice, variant: TextVariant.caption, tone: TextTone.muted)),
        ],
      ),
    );
  }
}

(IconData, Color) _look(AuditAction a) => switch (a) {
      AuditAction.recorded => (LucideIcons.circlePlus, Palette.blue[600]!),
      AuditAction.approved => (LucideIcons.circleCheck, Palette.emerald[600]!),
      AuditAction.rejected => (LucideIcons.circleX, Palette.rose[600]!),
      AuditAction.edited => (LucideIcons.penLine, Palette.amber[600]!),
      AuditAction.deleted => (LucideIcons.trash2, Palette.red[600]!),
      AuditAction.statusChanged => (LucideIcons.refreshCw, Palette.indigo[600]!),
    };

BadgeTone _roleTone(String role) => switch (role) {
      'admin' => BadgeTone.violet,
      'tutor' => BadgeTone.primary,
      'parent' => BadgeTone.warning,
      'student' => BadgeTone.info,
      _ => BadgeTone.neutral,
    };

String _verb(ActivityEntry e) => switch (e.action) {
      AuditAction.recorded => 'recorded a payment',
      AuditAction.approved => 'approved a payment',
      AuditAction.rejected => 'rejected a payment',
      AuditAction.edited => 'edited a payment',
      AuditAction.deleted => 'deleted a payment',
      AuditAction.statusChanged => 'marked a payment ${formatPaymentStatusLabel(e.newStatus)}',
    };

/// One log line (public so it can be pumped in layout tests).
class ActivityLogRow extends ConsumerWidget {
  final ActivityEntry entry;
  const ActivityLogRow({super.key, required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final e = entry;
    final (icon, tint) = _look(e.action);
    final role = e.actorRole;
    final amount = e.amount == null
        ? null
        : e.oldAmount != null && e.oldAmount != e.amount
            ? '${formatRupees(e.oldAmount)} → ${formatRupees(e.amount)}'
            : formatRupees(e.amount);
    final m = e.month;
    final meta = [
      paymentMethodLabel(e.method),
      if (m != null && m >= 1 && m <= 12 && e.year != null) '${monthNames[m - 1].substring(0, 3)} ${e.year}',
      formatRelativeTime(e.at),
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: c.cardBorder, width: 1 / MediaQuery.devicePixelRatioOf(context)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.md,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: Icon(icon, size: 18, color: tint),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Row(
                  spacing: 6,
                  children: [
                    Flexible(child: AppText(e.actorName, variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    if (role != null) AppBadge(label: role[0].toUpperCase() + role.substring(1), tone: _roleTone(role)),
                  ],
                ),
                AppText('${_verb(e)}${e.studentName != null ? ' for ${e.studentName}' : ''}', variant: TextVariant.small, maxLines: 2, overflow: TextOverflow.ellipsis),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (amount != null) AppText(amount, variant: TextVariant.caption, fontWeight: FontWeight.w700, color: tint),
                    AppText(meta, variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
