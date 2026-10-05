import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../components/students/student_quick_sheet.dart';
import '../../core/retry.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart' show perfProvider;
import '../../lib/haptics.dart';
import '../../lib/payment_status.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

// Port of web src/app/admin/activity/page.tsx + components/admin/activity/activity-log.ts. Source: payment_audit
// (20260928_payment_audit.sql, admin-only SELECT). Before that migration runs, a feed derived from payments stands in.
// admin_actions is write-only on the web (no reader), so it is not listed here either.

const activityPage = 50;
const legacyNotice = 'Full history (edits, deletions) starts once the audit migration is applied.';

enum AuditAction { recorded, approved, rejected, edited, deleted, statusChanged }

AuditAction parseAuditAction(Object? v) => v == 'status_changed' ? AuditAction.statusChanged : AuditAction.values.firstWhere((a) => a.name == v, orElse: () => AuditAction.edited);
String auditActionKey(AuditAction a) => a == AuditAction.statusChanged ? 'status_changed' : a.name;

typedef People = Map<String, ({String name, String? role})>;

String? _str(Object? v) => v is String ? v : null;
int? _int(Object? v) => v is num ? v.toInt() : null;

class ActivityEntry {
  final String id;
  final AuditAction action;
  /// 'System' when the change came from the service role (no signed-in actor).
  final String actorName;
  final String? actorRole, studentId, studentName, method, oldStatus, newStatus;
  final int? amount, oldAmount, month, year;
  final String at;

  const ActivityEntry({
    required this.id,
    required this.action,
    required this.actorName,
    this.actorRole,
    this.studentId,
    this.studentName,
    this.amount,
    this.oldAmount,
    this.method,
    this.month,
    this.year,
    this.oldStatus,
    this.newStatus,
    required this.at,
  });

  /// Edits and status changes carry a before value worth expanding.
  bool get hasDiff => action == AuditAction.edited || action == AuditAction.statusChanged || (oldAmount != null && oldAmount != amount);

  Map<String, dynamic> toJson() => {
        'id': id,
        'action': auditActionKey(action),
        'actor_name': actorName,
        'actor_role': actorRole,
        'student_id': studentId,
        'student_name': studentName,
        'amount': amount,
        'old_amount': oldAmount,
        'method': method,
        'month': month,
        'year': year,
        'old_status': oldStatus,
        'new_status': newStatus,
        'at': at,
      };

  factory ActivityEntry.fromJson(Map<String, dynamic> j) => ActivityEntry(
        id: j['id'] as String,
        action: parseAuditAction(j['action']),
        actorName: _str(j['actor_name']) ?? 'Unknown',
        actorRole: _str(j['actor_role']),
        studentId: _str(j['student_id']),
        studentName: _str(j['student_name']),
        amount: _int(j['amount']),
        oldAmount: _int(j['old_amount']),
        method: _str(j['method']),
        month: _int(j['month']),
        year: _int(j['year']),
        oldStatus: _str(j['old_status']),
        newStatus: _str(j['new_status']),
        at: _str(j['at']) ?? '',
      );
}

class ActivityFeed {
  final List<ActivityEntry> items;
  /// Derived from payments: payment_audit does not exist yet.
  final bool legacy;
  final bool more;
  /// Source rows consumed (legacy paging offset; one payment row can yield two entries).
  final int rows;
  const ActivityFeed({required this.items, required this.legacy, required this.more, required this.rows});

  Map<String, dynamic> toJson() => {'items': [for (final i in items) i.toJson()], 'legacy': legacy, 'more': more, 'rows': rows};
  factory ActivityFeed.fromJson(Object? raw) {
    final j = raw as Map;
    return ActivityFeed(
      items: [for (final i in j['items'] as List) ActivityEntry.fromJson(Map<String, dynamic>.from(i as Map))],
      legacy: j['legacy'] == true,
      more: j['more'] == true,
      rows: _int(j['rows']) ?? 0,
    );
  }
}

/// PostgREST `or` filter for "older than" in (created_at desc, id desc) order; id breaks created_at ties.
String auditKeyset(String at, String id) => 'created_at.lt."$at",and(created_at.eq."$at",id.lt.$id)';

String _actorName(Object? id, People people) => id is String ? people[id]?.name ?? 'Unknown' : 'System';

ActivityEntry auditEntry(Map<String, dynamic> r, People people) {
  final actor = r['actor_id'];
  final student = r['student_id'];
  return ActivityEntry(
    id: r['id'] as String,
    action: parseAuditAction(r['action']),
    actorName: _actorName(actor, people),
    actorRole: actor is String ? _str(r['actor_role']) ?? people[actor]?.role : null,
    studentId: student is String ? student : null,
    studentName: student is String ? people[student]?.name : null,
    amount: _int(r['amount']),
    oldAmount: _int(r['old_amount']),
    method: _str(r['payment_method']),
    month: _int(r['month']),
    year: _int(r['year']),
    oldStatus: _str(r['old_status']),
    newStatus: _str(r['new_status']),
    at: '${r['created_at'] ?? ''}',
  );
}

/// Pre-migration entries from payments rows, same derivation as the migration's backfill: recorded by paid_by at
/// created_at; approved/rejected by verified_by at verified_at, unless the recorder verified it within a minute.
List<ActivityEntry> legacyEntries(List<Map<String, dynamic>> rows, AuditAction? filter, People people) {
  final verificationOnly = filter == AuditAction.approved || filter == AuditAction.rejected;
  ActivityEntry entry(Map<String, dynamic> r, bool verified) {
    final actor = verified ? r['verified_by'] : r['paid_by'];
    final status = normalizePaymentStatus(r['status']);
    final student = r['student_id'];
    return ActivityEntry(
      id: '${verified ? 'v' : 'r'}-${r['id']}',
      action: !verified ? AuditAction.recorded : status == 'failed' ? AuditAction.rejected : AuditAction.approved,
      actorName: _actorName(actor, people),
      actorRole: actor is String ? people[actor]?.role : null,
      studentId: student is String ? student : null,
      studentName: student is String ? people[student]?.name : null,
      amount: _int(r['amount']),
      method: _str(r['payment_method']),
      month: _int(r['month']),
      year: _int(r['year']),
      newStatus: status,
      at: '${(verified ? r['verified_at'] : r['created_at']) ?? ''}',
    );
  }

  bool showVerification(Map<String, dynamic> r) {
    final status = normalizePaymentStatus(r['status']);
    final verifiedAt = DateTime.tryParse('${r['verified_at'] ?? ''}');
    if (verifiedAt == null || (status != 'paid' && status != 'failed')) return false;
    if (filter == AuditAction.approved && status != 'paid') return false;
    if (filter == AuditAction.rejected && status != 'failed') return false;
    final createdAt = DateTime.tryParse('${r['created_at'] ?? ''}');
    final sameBreath = r['verified_by'] == r['paid_by'] && createdAt != null && !verifiedAt.isAfter(createdAt.add(const Duration(minutes: 1)));
    return !sameBreath;
  }

  final items = <ActivityEntry>[];
  for (final r in rows) {
    if (!verificationOnly) items.add(entry(r, false));
    if (filter != AuditAction.recorded && showVerification(r)) items.add(entry(r, true));
  }
  // ponytail: "All" pages by created_at, so an old payment approved today sorts within its page; temporary until
  // the audit migration runs.
  if (filter == null) {
    int ms(String s) => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;
    items.sort((a, b) => ms(b.at).compareTo(ms(a.at)));
  }
  return items;
}

/// One profiles query per 200 unseen ids; misses become 'Deleted user' so later pages do not ask again.
Future<void> _resolvePeople(People people, Iterable<Object?> ids) async {
  final missing = {for (final id in ids) if (id is String && !people.containsKey(id)) id}.toList();
  for (var i = 0; i < missing.length; i += 200) {
    final chunk = missing.sublist(i, math.min(i + 200, missing.length));
    final rows = await supabase.from('profiles').select('id, full_name, email, role').inFilter('id', chunk);
    for (final r in rows) {
      final name = _str(r['full_name'])?.trim() ?? '';
      people[r['id'] as String] = (name: name.isNotEmpty ? name : _str(r['email']) ?? 'Unknown', role: _str(r['role']));
    }
  }
  for (final id in missing) {
    people.putIfAbsent(id, () => (name: 'Deleted user', role: null));
  }
}

Future<ActivityFeed> _loadLegacy(AuditAction? filter, int offset, int limit, People people) async {
  if (filter != null && filter != AuditAction.recorded && filter != AuditAction.approved && filter != AuditAction.rejected) {
    return const ActivityFeed(items: [], legacy: true, more: false, rows: 0);
  }
  final verification = filter == AuditAction.approved || filter == AuditAction.rejected;
  var q = supabase.from('payments').select('id, student_id, amount, status, payment_method, month, year, paid_by, verified_by, created_at, verified_at');
  if (verification) q = q.eq('status', filter == AuditAction.approved ? 'paid' : 'failed').not('verified_at', 'is', null);
  final rows = await q.order(verification ? 'verified_at' : 'created_at', ascending: false).range(offset, offset + limit - 1);
  await _resolvePeople(people, rows.expand((r) => [r['paid_by'], r['verified_by'], r['student_id']]));
  return ActivityFeed(items: legacyEntries(rows, filter, people), legacy: true, more: rows.length == limit, rows: rows.length);
}

/// One page, newest first. [after] = keyset cursor (audit); [offset] = rows already consumed (legacy).
Future<ActivityFeed> loadActivity({required AuditAction? filter, required int limit, required People people, bool legacy = false, int offset = 0, ActivityEntry? after}) async {
  if (!legacy) {
    try {
      var q = supabase.from('payment_audit').select('id, student_id, actor_id, actor_role, action, old_status, new_status, amount, old_amount, payment_method, month, year, created_at');
      if (filter != null) q = q.eq('action', auditActionKey(filter));
      if (after != null) q = q.or(auditKeyset(after.at, after.id));
      final rows = await q.order('created_at', ascending: false).order('id', ascending: false).range(0, limit - 1);
      await _resolvePeople(people, rows.expand((r) => [r['actor_id'], r['student_id']]));
      return ActivityFeed(items: [for (final r in rows) auditEntry(r, people)], legacy: false, more: rows.length == limit, rows: rows.length);
    } catch (e) {
      if (!isMissingSchema(e)) rethrow;
    }
  }
  return _loadLegacy(filter, offset, limit, people);
}

const _filters = <(AuditAction?, String)>[
  (null, 'All'),
  (AuditAction.recorded, 'Recorded'),
  (AuditAction.approved, 'Approved'),
  (AuditAction.rejected, 'Rejected'),
  (AuditAction.edited, 'Edited'),
  (AuditAction.deleted, 'Deleted'),
  (AuditAction.statusChanged, 'Status changed'),
];

class AdminActivityScreen extends HookConsumerWidget {
  const AdminActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = useLayout();
    final cacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));
    final filter = useState<AuditAction?>(null);
    final loadingMore = useState(false);
    // Names cached across pages and filters: each page asks profiles only for ids it has not seen.
    final people = useRef<People>({});
    // Source rows on screen: a revalidation refetches the whole window so paged rows stay put.
    final windowSize = useRef(activityPage);
    final f = filter.value;

    final feed = useAsyncData<ActivityFeed>(
      () => loadActivity(filter: f, limit: windowSize.value, people: people.value),
      cacheKey: 'admin:payment-activity:${f == null ? 'all' : auditActionKey(f)}',
      keys: [f],
      decode: ActivityFeed.fromJson,
      encode: (v) => v.toJson(),
    );
    final data = feed.data;

    // Latest feed for loadMore: a closure from an older build must not page from a stale offset / cursor.
    final latest = useRef(data);
    latest.value = data;
    // One page request at a time; after a failure only the Load more button retries (no toast per scroll tick).
    final inFlight = useRef(false);
    final failed = useState(false);

    Future<void> loadMore({bool manual = false}) async {
      final cur = latest.value;
      if (cur == null || !cur.more || inFlight.value || (failed.value && !manual)) return;
      inFlight.value = true;
      failed.value = false;
      loadingMore.value = true;
      final forFilter = filter.value;
      try {
        final page = await loadActivity(
          filter: forFilter,
          limit: activityPage,
          people: people.value,
          legacy: cur.legacy,
          offset: cur.rows,
          after: cur.legacy || cur.items.isEmpty ? null : cur.items.last,
        );
        if (!context.mounted || forFilter != filter.value) return;
        feed.setData((prev) {
          final base = prev ?? cur;
          final seen = {for (final i in base.items) i.id};
          final next = ActivityFeed(items: [...base.items, ...page.items.where((i) => !seen.contains(i.id))], legacy: page.legacy, more: page.more, rows: base.rows + page.rows);
          windowSize.value = next.rows;
          latest.value = next;
          return next;
        });
      } catch (e) {
        if (!context.mounted) return;
        failed.value = true;
        ref.read(toastProvider).error('Could not load older activity', errorMessage(e));
      } finally {
        inFlight.value = false;
        if (context.mounted) loadingMore.value = false;
      }
    }

    Future<void> refresh() async {
      haptics.lightClick();
      await feed.refresh();
    }

    final items = data?.items ?? const <ActivityEntry>[];
    // Legacy feed cannot know edits / deletions / status changes: those filters have nothing until the migration runs.
    final notSetUp = data != null && data.legacy && f != null && f != AuditAction.recorded && f != AuditAction.approved && f != AuditAction.rejected;
    final side = math.max(layout.gutter, (layout.width - (layout.contentMaxWidth ?? layout.width)) / 2);
    final pad = EdgeInsets.symmetric(horizontal: side);

    Widget box(Widget child) => SliverPadding(padding: pad, sliver: SliverToBoxAdapter(child: child));

    final slivers = <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: Spacing.md)),
      box(const AppText('Who recorded, approved, rejected, edited or deleted each fee', variant: TextVariant.caption, tone: TextTone.muted)),
      const SliverToBoxAdapter(child: SizedBox(height: Spacing.md)),
      SliverToBoxAdapter(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: pad,
          child: Row(
            spacing: Spacing.sm,
            children: [
              for (final (value, label) in _filters)
                AppChip(
                  label: label,
                  selected: value == f,
                  onTap: () {
                    if (value == f) return;
                    haptics.selection();
                    windowSize.value = activityPage;
                    failed.value = false;
                    filter.value = value;
                  },
                ),
            ],
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: Spacing.md)),
      if (data?.legacy == true && !notSetUp) ...[box(const _Notice(legacyNotice)), const SliverToBoxAdapter(child: SizedBox(height: Spacing.md))],
    ];

    if (data == null && feed.error == null) {
      slivers.add(box(const SkeletonList(count: 6, lines: 2)));
    } else if (data == null) {
      slivers.add(box(ErrorState(error: errorMessage(feed.error, 'Could not load payment activity'), onRetry: feed.refetch)));
    } else if (notSetUp) {
      slivers.add(box(EmptyState(
        icon: Icon(LucideIcons.history, size: 26, color: ref.watch(colorsProvider).mutedForeground),
        title: 'Activity log not set up yet',
        description: legacyNotice,
        actionLabel: 'Show all activity',
        action: () => filter.value = null,
      )));
    } else if (items.isEmpty) {
      slivers.add(box(EmptyState(
        title: f != null ? 'Nothing here yet' : 'No payment activity yet',
        description: 'Payments recorded, approved or changed by staff show up here.',
        actionLabel: 'Refresh',
        action: refresh,
      )));
    } else {
      slivers.add(SliverPadding(
        padding: pad,
        sliver: SliverList.builder(
          itemCount: items.length,
          addAutomaticKeepAlives: false,
          itemBuilder: (_, i) => Padding(padding: const EdgeInsets.only(bottom: Spacing.sm), child: ActivityRow(key: ValueKey(items[i].id), entry: items[i])),
        ),
      ));
      slivers.add(box(Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.md),
        child: Center(
          child: data.more
              ? AppButton(
                  title: failed.value ? 'Retry loading older activity' : 'Load more',
                  variant: failed.value ? ButtonVariant.outline : ButtonVariant.ghost,
                  loading: loadingMore.value,
                  icon: Icon(failed.value ? LucideIcons.rotateCcw : LucideIcons.chevronDown, size: 16),
                  onPressed: () => loadMore(manual: true),
                )
              : const AppText('No older activity', variant: TextVariant.caption, tone: TextTone.muted),
        ),
      )));
    }
    slivers.add(SliverToBoxAdapter(child: SizedBox(height: Spacing.xxl + MediaQuery.paddingOf(context).bottom)));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Payment Activity'),
        actions: [
          IconButton(tooltip: 'Refresh activity', onPressed: feed.refreshing ? null : refresh, icon: const Icon(LucideIcons.rotateCcw, size: 20)),
        ],
      ),
      body: ColoredBox(
        color: ref.watch(colorsProvider).background,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: NotificationListener<ScrollNotification>(
            // Infinite scroll: fetch the next page while the user is still ~a screen away from the end.
            onNotification: (n) {
              if (n.metrics.extentAfter < 600) loadMore();
              return false;
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
              slivers: slivers,
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends ConsumerWidget {
  final String text;
  const _Notice(this.text);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
      decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.info, size: 16, color: c.mutedForeground)),
          Expanded(child: AppText(text, variant: TextVariant.small, tone: TextTone.muted)),
        ],
      ),
    );
  }
}

const _monthShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

(IconData, Map<int, Color>) _look(AuditAction a) => switch (a) {
      AuditAction.recorded => (LucideIcons.circlePlus, Palette.blue),
      AuditAction.approved => (LucideIcons.circleCheck, Palette.emerald),
      AuditAction.rejected => (LucideIcons.circleX, Palette.rose),
      AuditAction.edited => (LucideIcons.penLine, Palette.amber),
      AuditAction.deleted => (LucideIcons.trash2, Palette.red),
      AuditAction.statusChanged => (LucideIcons.refreshCw, Palette.indigo),
    };

BadgeTone _roleTone(String role) => switch (role) {
      'admin' => BadgeTone.info,
      'tutor' => BadgeTone.success,
      'parent' => BadgeTone.warning,
      _ => BadgeTone.neutral,
    };

String _rupees(int paise) => formatRupees(paise, decimals: paise % 100 != 0);

/// One audit entry; edits and status changes expand to a before → after table. Row-local state: expanding one
/// row rebuilds only that row.
class ActivityRow extends HookConsumerWidget {
  final ActivityEntry entry;
  const ActivityRow({super.key, required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final dark = ref.watch(isDarkProvider);
    final open = useState(false);
    final e = entry;
    final (icon, palette) = _look(e.action);
    final tint = (dark ? palette[400] : palette[600]) ?? palette[500]!;
    const tabular = [FontFeature.tabularFigures()];
    final amount = e.amount == null
        ? null
        : e.oldAmount != null && e.oldAmount != e.amount
            ? '${_rupees(e.oldAmount!)} → ${_rupees(e.amount!)}'
            : _rupees(e.amount!);
    final m = e.month;
    final meta = [
      paymentMethodLabel(e.method),
      if (m != null && m >= 1 && m <= 12 && e.year != null) '${_monthShort[m - 1]} ${e.year}',
      if (e.at.isNotEmpty) formatRelativeTime(e.at),
    ].join(' · ');
    final verb = e.action == AuditAction.statusChanged ? 'marked a payment ${formatPaymentStatusLabel(e.newStatus)}' : '${e.action.name} a payment';
    final role = e.actorRole;

    final canOpenStudent = e.studentId != null;
    final expandable = e.hasDiff || canOpenStudent;
    return AppCard(
      padding: const EdgeInsets.all(Spacing.md),
      onTap: expandable
          ? () {
              haptics.selection();
              open.value = !open.value;
            }
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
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
                      spacing: Spacing.sm,
                      children: [
                        Flexible(child: AppText(e.actorName, variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 1)),
                        if (role != null && role.isNotEmpty) Flexible(child: AppBadge(label: role[0].toUpperCase() + role.substring(1), tone: _roleTone(role))),
                      ],
                    ),
                    AppText('$verb${e.studentName != null ? ' for ${e.studentName}' : ''}', variant: TextVariant.caption, maxLines: 2),
                    Wrap(
                      spacing: Spacing.sm,
                      children: [
                        if (amount != null) AppText(amount, variant: TextVariant.small, color: tint, fontWeight: FontWeight.w700, style: const TextStyle(fontFeatures: tabular)),
                        AppText(meta, variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  ],
                ),
              ),
              if (expandable)
                Semantics(
                  label: open.value ? 'Hide details' : 'Show details',
                  child: AnimatedRotation(
                    turns: open.value ? 0.5 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(LucideIcons.chevronDown, size: 18, color: c.mutedForeground),
                  ),
                ),
            ],
          ),
          if (open.value && e.hasDiff) _Diff(entry: e),
          if (open.value && canOpenStudent)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: AppButton(
                title: 'Open ${e.studentName ?? 'student'}',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                fullWidth: true,
                icon: Icon(LucideIcons.userRound, size: 16, color: c.foreground),
                onPressed: () => showStudentQuickSheet(context, student: QuickStudent(id: e.studentId!, fullName: e.studentName, email: '')),
              ),
            ),
        ],
      ),
    );
  }
}

class _Diff extends ConsumerWidget {
  final ActivityEntry entry;
  const _Diff({required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final e = entry;
    const tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    String status(String? s) => s == null ? '—' : formatPaymentStatusLabel(s);
    final rows = [
      if (e.amount != null) ('Amount', _rupees(e.oldAmount ?? e.amount!), _rupees(e.amount!)),
      if (e.oldStatus != null || e.newStatus != null) ('Status', status(e.oldStatus ?? e.newStatus), status(e.newStatus)),
    ];
    Widget cell(String t, {bool head = false, bool changed = false}) => Expanded(
          child: AppText(t, variant: TextVariant.small, tone: head ? TextTone.muted : TextTone.defaultTone, fontWeight: changed ? FontWeight.w700 : null, style: tabular),
        );
    return Container(
      margin: const EdgeInsets.only(top: Spacing.md),
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.xs,
        children: [
          Row(children: [cell('', head: true), cell('Before', head: true), cell('After', head: true)]),
          for (final (label, before, after) in rows) Row(children: [cell(label, head: true), cell(before), cell(after, changed: before != after)]),
          const AppText('Only the amount and status are kept from before a change.', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}
