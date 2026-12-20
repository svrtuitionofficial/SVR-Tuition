import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../lib/date_utils.dart' show formatDateTime, formatRelativeTime;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/paged_select.dart' show idChunks;

const _migration = '20261006_admin_control.sql';
const _pageSize = 50;

/// Tables with the audit trigger (20261006_admin_control.sql) and how they read in the app.
const auditTables = {
  'quiz_staff_remarks': 'Quiz staff remarks',
  'profiles': 'People (role / active)',
  'payments': 'Payments',
  'enrollments': 'Enrollments',
  'batches': 'Batches',
  'batch_tutors': 'Batch tutors',
  'parent_student': 'Parent links',
  'marks': 'Marks',
  'expenses': 'Expenses',
  'other_income': 'Other income',
  'admin_scopes': 'Admin access',
  'tutor_pay_rules': 'Pay rules',
  'payroll_runs': 'Payroll runs',
  'payroll_lines': 'Payroll lines',
  'owner_settings': 'Owner settings',
  'rooms': 'Rooms',
  'holidays': 'Holidays',
};

class AuditEntry {
  final int id;
  final String? actor;
  final String action, table, createdAt;
  final String? rowId;
  final Map<String, dynamic> diff;
  const AuditEntry({required this.id, this.actor, required this.action, required this.table, required this.createdAt, this.rowId, this.diff = const {}});

  factory AuditEntry.fromJson(Map<String, dynamic> j) => AuditEntry(
        id: (j['id'] as num).toInt(),
        actor: j['actor'] as String?,
        action: '${j['action']}',
        table: '${j['table_name']}',
        createdAt: '${j['created_at']}',
        rowId: j['row_id'] as String?,
        diff: j['diff'] is Map ? Map<String, dynamic>.from(j['diff'] as Map) : const {},
      );
}

String _show(Object? v) => switch (v) {
      null => '—',
      String s => s.isEmpty ? '""' : s,
      num n => '$n',
      bool b => b ? 'yes' : 'no',
      _ => jsonEncode(v),
    };

/// Column changes of an entry: (column, old, new) with values as display text, `id` first.
List<({String column, String old, String now})> auditChanges(Map<String, dynamic> diff) {
  final keys = diff.keys.toList()..sort((a, b) => a == 'id' ? -1 : (b == 'id' ? 1 : a.compareTo(b)));
  return [
    for (final k in keys)
      if (diff[k] is Map) (column: k, old: _show((diff[k] as Map)['old']), now: _show((diff[k] as Map)['new'])),
  ];
}

/// "Updated payments: status pending → paid, amount 1500 → 1200 (+1 more)".
String auditSummary(AuditEntry e) {
  final verb = switch (e.action) { 'INSERT' => 'Added', 'DELETE' => 'Deleted', _ => 'Changed' };
  final what = auditTables[e.table] ?? e.table;
  if (e.action != 'UPDATE') return '$verb · $what';
  final ch = auditChanges(e.diff);
  final shown = ch.take(2).map((c) => '${c.column} ${_short(c.old)} → ${_short(c.now)}').join(', ');
  return '$verb $what: $shown${ch.length > 2 ? ' (+${ch.length - 2} more)' : ''}';
}

String _short(String s) => s.length > 24 ? '${s.substring(0, 23)}…' : s;

class _Filters {
  final String? table, actor, from, to, q;
  const _Filters({this.table, this.actor, this.from, this.to, this.q});
  bool get any => table != null || actor != null || from != null || to != null || (q ?? '').isNotEmpty;
}

/// Admin › Audit log (owner only): who changed what, with old → new values. Filters by table, person, dates and text.
class AuditLogScreen extends HookConsumerWidget {
  const AuditLogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final filters = useState(const _Filters());
    final rows = useState<List<AuditEntry>>(const []);
    final names = useState<Map<String, String>>(const {});
    final staff = useState<Map<String, String>>(const {});
    final loading = useState(true);
    final more = useState(false);
    final error = useState<Object?>(null);
    final search = useTextEditingController();
    final runId = useRef(0);

    Future<void> load({bool append = false}) async {
      final id = ++runId.value;
      loading.value = true;
      if (!append) error.value = null;
      final f = filters.value;
      try {
        final res = await supabase.rpc('audit_search', params: {
          'p_table': f.table,
          'p_actor': f.actor,
          'p_from': f.from,
          'p_to': f.to,
          'p_q': f.q,
          'p_before': append && rows.value.isNotEmpty ? rows.value.last.id : null,
          'p_limit': _pageSize,
        });
        final list = [for (final r in (res as List? ?? const [])) AuditEntry.fromJson(Map<String, dynamic>.from(r as Map))];
        final missing = {for (final e in list) ?e.actor}.where((a) => !names.value.containsKey(a)).toList();
        final found = <String, String>{};
        for (final chunk in idChunks(missing)) {
          for (final p in await supabase.from('profiles').select('id, full_name, email').inFilter('id', chunk)) {
            final n = '${p['full_name'] ?? ''}'.trim();
            found['${p['id']}'] = n.isNotEmpty ? n : '${p['email']}';
          }
        }
        if (!context.mounted || id != runId.value) return;
        names.value = {...names.value, ...found};
        rows.value = append ? [...rows.value, ...list] : list;
        more.value = list.length == _pageSize;
      } catch (e) {
        if (!context.mounted || id != runId.value) return;
        if (append) {
          ref.read(toastProvider).error('Could not load more', errorMessage(e));
        } else {
          error.value = e;
        }
      } finally {
        if (context.mounted && id == runId.value) loading.value = false;
      }
    }

    useEffect(() {
      load();
      return null;
    }, [filters.value]);
    useEffect(() {
      supabase.from('profiles').select('id, full_name, email, role').inFilter('role', ['admin', 'tutor']).order('full_name').limit(500).then((list) {
        if (!context.mounted) return;
        staff.value = {
          for (final p in list) '${p['id']}': '${'${p['full_name'] ?? ''}'.trim().isNotEmpty ? '${p['full_name']}'.trim() : p['email']} (${p['role']})',
        };
      }).catchError((_) {});
      return null;
    }, const []);

    void open(AuditEntry e) {
      showAppSheet<void>(context, title: auditTables[e.table] ?? e.table, subtitle: '${e.action == 'INSERT' ? 'Added' : e.action == 'DELETE' ? 'Deleted' : 'Changed'} · ${formatDateTime(e.createdAt)}', builder: (_) => AuditDetail(entry: e, actor: e.actor == null ? 'System / server' : (names.value[e.actor] ?? 'Unknown user')));
    }

    if (error.value != null && rows.value.isEmpty) {
      return Scaffold(
        appBar: stackAppBar(context, ref, 'Audit log'),
        body: Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: isMissingSchema(error.value) ? SetupNeededState(migration: _migration, feature: 'Audit log', onRetry: load) : ErrorState(error: error.value, onRetry: load),
        ),
      );
    }

    final f = filters.value;
    final filterCard = AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          AppInput(
            controller: search,
            placeholder: 'Search a value or paste a record id',
            left: const Icon(LucideIcons.search, size: 18),
            textInputAction: TextInputAction.search,
            onSubmitted: () => filters.value = _Filters(table: f.table, actor: f.actor, from: f.from, to: f.to, q: search.text.trim()),
          ),
          LayoutBuilder(builder: (context, box) {
            final two = box.maxWidth >= 420;
            final table = AppSelect<String>(
              label: 'Table',
              value: f.table ?? '',
              options: [const SelectOption(value: '', label: 'All tables'), for (final e in auditTables.entries) SelectOption(value: e.key, label: e.value)],
              onChanged: (v) => filters.value = _Filters(table: v.isEmpty ? null : v, actor: f.actor, from: f.from, to: f.to, q: f.q),
            );
            final who = AppSelect<String>(
              label: 'Who',
              value: f.actor ?? '',
              searchable: true,
              options: [const SelectOption(value: '', label: 'Anyone'), for (final e in staff.value.entries) SelectOption(value: e.key, label: e.value)],
              onChanged: (v) => filters.value = _Filters(table: f.table, actor: v.isEmpty ? null : v, from: f.from, to: f.to, q: f.q),
            );
            final from = DateField(label: 'From', value: f.from, maximumDate: DateTime.now(), onChanged: (v) => filters.value = _Filters(table: f.table, actor: f.actor, from: v, to: f.to, q: f.q));
            final to = DateField(label: 'To', value: f.to, maximumDate: DateTime.now(), onChanged: (v) => filters.value = _Filters(table: f.table, actor: f.actor, from: f.from, to: v, q: f.q));
            return two
                ? Column(spacing: Spacing.sm, children: [
                    Row(spacing: Spacing.sm, children: [Expanded(child: table), Expanded(child: who)]),
                    Row(spacing: Spacing.sm, children: [Expanded(child: from), Expanded(child: to)]),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [table, who, from, to]);
          }),
          if (f.any)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                title: 'Clear filters',
                size: ButtonSize.sm,
                variant: ButtonVariant.ghost,
                icon: const Icon(LucideIcons.x, size: 14),
                onPressed: () {
                  search.clear();
                  filters.value = const _Filters();
                },
              ),
            ),
        ],
      ),
    );

    final list = rows.value;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Audit log'),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
          itemCount: list.length + 2,
          itemBuilder: (context, i) {
            if (i == 0) return Padding(padding: const EdgeInsets.only(bottom: Spacing.md), child: filterCard);
            if (i == list.length + 1) {
              if (loading.value && list.isEmpty) return const SkeletonList();
              if (list.isEmpty) {
                return EmptyState(title: f.any ? 'No changes match' : 'No changes recorded yet', description: 'Changes to people, fees, batches, marks and settings are recorded from now on.', icon: Icon(LucideIcons.scrollText, size: 26, color: c.mutedForeground));
              }
              return more.value ? AppButton(title: 'Load older', variant: ButtonVariant.ghost, loading: loading.value, onPressed: () => load(append: true)) : const SizedBox.shrink();
            }
            final e = list[i - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: Spacing.sm),
              child: AuditRow(entry: e, actor: e.actor == null ? 'System' : (names.value[e.actor] ?? 'Unknown user'), onTap: () => open(e)),
            );
          },
        ),
      ),
    );
  }
}

class AuditRow extends ConsumerWidget {
  final AuditEntry entry;
  final String actor;
  final VoidCallback onTap;
  const AuditRow({super.key, required this.entry, required this.actor, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final (icon, color) = switch (entry.action) {
      'INSERT' => (LucideIcons.circlePlus, c.success),
      'DELETE' => (LucideIcons.trash2, c.destructive),
      _ => (LucideIcons.penLine, c.primary),
    };
    return ListRow(
      title: auditSummary(entry),
      subtitle: '$actor · ${formatRelativeTime(entry.createdAt)}',
      left: Icon(icon, size: 20, color: color),
      onTap: onTap,
    );
  }
}

class AuditDetail extends ConsumerWidget {
  final AuditEntry entry;
  final String actor;
  const AuditDetail({super.key, required this.entry, required this.actor});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final changes = auditChanges(entry.diff);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        KeyValue(label: 'By', value: actor),
        KeyValue(label: 'When', value: formatDateTime(entry.createdAt)),
        if (entry.rowId != null) KeyValue(label: 'Record', value: entry.rowId),
        const AppDivider(),
        if (changes.isEmpty) const AppText('No column details were recorded.', variant: TextVariant.caption, tone: TextTone.muted),
        for (final ch in changes)
          AppCard(
            padding: const EdgeInsets.all(Spacing.sm),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [
              AppText(ch.column, variant: TextVariant.label),
              if (entry.action != 'INSERT')
                Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.sm, children: [
                  Icon(LucideIcons.minus, size: 14, color: c.destructive),
                  Expanded(child: SelectableText(ch.old, style: TextStyle(color: c.mutedForeground, fontSize: 13, decoration: entry.action == 'UPDATE' ? TextDecoration.lineThrough : null))),
                ]),
              if (entry.action != 'DELETE')
                Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.sm, children: [
                  Icon(LucideIcons.plus, size: 14, color: c.success),
                  Expanded(child: SelectableText(ch.now, style: TextStyle(color: c.foreground, fontSize: 13))),
                ]),
            ]),
          ),
      ],
    );
  }
}
