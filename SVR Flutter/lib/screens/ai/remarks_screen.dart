import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../lib/my_batches.dart';
import '../../models/models.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ai_common.dart';
import 'ai_logic.dart';
import 'ai_widgets.dart';

const _migration = '20261006_ai.sql';

/// Editing state of one student's remark.
class _Draft {
  final bool ai, approved;
  const _Draft({this.ai = false, this.approved = false});
}

class _Load {
  /// batch|month|year this load belongs to.
  final String scope;
  final List<RemarkStats> students;
  final Map<String, ({String remark, bool approved, bool aiDrafted})> saved;
  const _Load(this.scope, this.students, this.saved);
}

/// T5 AI-drafted report card remarks for a batch and month: stats per student, AI drafts (max 30 at a time),
/// tutor edits and approves each. Approved remarks print on the monthly report card PDF.
/// Opened with `Navigator.push` from report cards; [batchId] / [month] / [year] preselect.
class AiRemarksScreen extends HookConsumerWidget {
  final String? batchId;
  final int? month, year;
  const AiRemarksScreen({super.key, this.batchId, this.month, this.year});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final isAdmin = ref.watch(roleProvider) == UserRole.admin;
    final perf = ref.watch(perfProvider);
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final initial = month != null && year != null ? (month: month!, year: year!) : defaultRemarksMonth(now);

    final batch = useState<String?>(batchId);
    final period = useState(initial);
    final selected = useState<Set<String>>(const {});
    final drafts = useState<Map<String, _Draft>>(const {});
    final controllers = useRef(<String, TextEditingController>{});
    final busy = useState<String?>(null); // 'draft' | 'all' | studentId
    final unavailable = useState(false);
    useEffect(() => () {
          for (final ctl in controllers.value.values) {
            ctl.dispose();
          }
        }, const []);

    final batches = useAsyncData<List<({String id, String name})>>(
      () async {
        if (isAdmin) {
          final rows = await supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(500);
          return [for (final b in rows) (id: '${b['id']}', name: '${b['name'] ?? ''}')];
        }
        final ids = [for (final l in await tutorBatchLinkRows(uid)) '${l['batch_id']}'];
        if (ids.isEmpty) return const [];
        final rows = await supabase.from('batches').select('id, name').inFilter('id', ids).eq('is_active', true).order('name');
        return [for (final b in rows) (id: '${b['id']}', name: '${b['name'] ?? ''}')];
      },
      keys: [uid, isAdmin],
    );
    useEffect(() {
      final first = batches.data?.firstOrNull;
      if (batch.value == null && first != null) batch.value = first.id;
      return null;
    }, [batches.data]);

    final load = useAsyncData<_Load?>(
      () async {
        final b = batch.value;
        if (b == null) return null;
        final res = await api<Map<String, dynamic>>('/api/ai/draft-remarks?batchId=$b&month=${period.value.month}&year=${period.value.year}', timeout: aiTimeout);
        final saved = <String, ({String remark, bool approved, bool aiDrafted})>{};
        (res['remarks'] as Map? ?? const {}).forEach((k, v) {
          final m = v as Map;
          saved['$k'] = (remark: '${m['remark'] ?? ''}', approved: m['approved'] == true, aiDrafted: m['aiDrafted'] == true);
        });
        return _Load('$b|${period.value.month}|${period.value.year}', [for (final s in (res['students'] as List? ?? const [])) RemarkStats.fromJson(Map<String, dynamic>.from(s as Map))], saved);
      },
      keys: [batch.value, period.value.month, period.value.year],
      enabled: batch.value != null,
      refetchOnFocus: false,
    );
    final scopeKey = '${batch.value}|${period.value.month}|${period.value.year}';
    // A load still showing the previously chosen batch / month is never edited or approved against.
    final data = load.data?.scope == scopeKey ? load.data : null;

    // First load of a batch + month: fill controllers / state from the saved remarks. Later refreshes of the same
    // scope keep the tutor's unsaved drafts.
    final loadedScope = useRef<String?>(null);
    useEffect(() {
      if (data == null) return null;
      if (loadedScope.value == data.scope) return null;
      loadedScope.value = data.scope;
      for (final s in data.students) {
        final saved = data.saved[s.studentId];
        (controllers.value[s.studentId] ??= TextEditingController()).text = saved?.remark ?? '';
      }
      drafts.value = {for (final e in data.saved.entries) e.key: _Draft(ai: e.value.aiDrafted, approved: e.value.approved)};
      selected.value = draftTargets(data.students, {for (final e in data.saved.entries) if (e.value.approved) e.key}).toSet();
      return null;
    }, [data]);

    TextEditingController ctl(String id) => controllers.value[id] ??= TextEditingController();

    Future<void> draftAi() async {
      final b = batch.value;
      if (b == null || selected.value.isEmpty) return toast.error('Tick the students to draft remarks for');
      if (selected.value.length > 30) return toast.error('Draft at most 30 students at a time');
      busy.value = 'draft';
      unavailable.value = false;
      try {
        final res = await aiPost('/api/ai/draft-remarks', {'batchId': b, 'month': period.value.month, 'year': period.value.year, 'studentIds': selected.value.toList()});
        if (!context.mounted) return;
        final next = {...drafts.value};
        var n = 0;
        for (final dft in (res['drafts'] as List? ?? const [])) {
          final m = dft as Map;
          final id = '${m['studentId']}';
          ctl(id).text = '${m['remark'] ?? ''}';
          next[id] = const _Draft(ai: true);
          n++;
        }
        drafts.value = next;
        haptics.successPattern();
        toast.success('$n remarks drafted', 'Read and edit each one, then approve.');
      } catch (e) {
        if (!context.mounted) return;
        unavailable.value = isAiUnavailable(e);
        toast.error(aiErrorText(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<bool> upsert(List<String> ids) async {
      final rows = [
        for (final id in ids)
          {
            'student_id': id,
            'month': period.value.month,
            'year': period.value.year,
            'remark': ctl(id).text.trim(),
            'author_id': uid,
            'ai_drafted': drafts.value[id]?.ai ?? false,
            'approved': true,
          },
      ];
      try {
        await supabase.from('report_card_remarks').upsert(rows, onConflict: 'student_id,month,year');
        drafts.value = {...drafts.value, for (final id in ids) id: _Draft(ai: drafts.value[id]?.ai ?? false, approved: true)};
        selected.value = {...selected.value}..removeAll(ids);
        return true;
      } catch (e) {
        toast.error(isMissingSchema(e) ? 'Remarks need the $_migration database update. Ask the admin.' : errorMessage(e, 'Could not save the remark'));
        return false;
      }
    }

    Future<void> approveOne(RemarkStats s) async {
      final text = ctl(s.studentId).text.trim();
      if (text.isEmpty) return toast.error('Write or draft a remark for ${s.name} first');
      if (text.length > 600) return toast.error('Keep the remark under 600 characters');
      busy.value = s.studentId;
      if (await upsert([s.studentId])) toast.success('Remark approved for ${s.name}');
      if (context.mounted) busy.value = null;
    }

    Future<void> approveAll() async {
      final ids = [for (final s in data?.students ?? const <RemarkStats>[]) if (!(drafts.value[s.studentId]?.approved ?? false) && ctl(s.studentId).text.trim().isNotEmpty) s.studentId];
      if (ids.isEmpty) return toast.info('Nothing to approve', 'Every written remark is already approved.');
      if (!await confirm(context, 'Approve ${ids.length} remark${ids.length == 1 ? '' : 's'}? They will print on the ${monthNames[period.value.month - 1]} report cards.', title: 'Approve remarks', confirmLabel: 'Approve')) return;
      busy.value = 'all';
      if (await upsert(ids)) toast.success('${ids.length} remarks approved');
      if (context.mounted) busy.value = null;
    }

    final months = [for (var i = 0; i < 6; i++) () {
      final m = now.month - i;
      return m >= 1 ? (month: m, year: now.year) : (month: m + 12, year: now.year - 1);
    }()];
    if (!months.contains(period.value)) months.add(period.value);

    Widget header() => AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              if ((batches.data ?? const []).isNotEmpty)
                AppSelect<String>(
                  label: 'Batch',
                  value: batch.value,
                  searchable: (batches.data?.length ?? 0) > 8,
                  options: [for (final b in batches.data!) SelectOption(value: b.id, label: b.name)],
                  onChanged: (v) => busy.value == null ? batch.value = v : null,
                ),
              AppSelect<({int month, int year})>(
                label: 'Month',
                value: period.value,
                options: [for (final m in months) SelectOption(value: m, label: '${monthNames[m.month - 1]} ${m.year}')],
                onChanged: (v) => busy.value == null ? period.value = v : null,
              ),
              if (data != null && data.students.isNotEmpty)
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: Spacing.sm,
                  children: [
                    AppButton(
                      title: busy.value == 'draft' ? 'Drafting…' : 'Draft with AI (${selected.value.length})',
                      loading: busy.value == 'draft',
                      onPressed: busy.value != null || selected.value.isEmpty ? null : draftAi,
                      icon: const Icon(LucideIcons.sparkles, size: 16, color: Palette.white),
                    ),
                    AppButton(title: 'Approve all', variant: ButtonVariant.outline, loading: busy.value == 'all', onPressed: busy.value != null ? null : approveAll, icon: Icon(LucideIcons.checkCheck, size: 16, color: c.foreground)),
                  ],
                ),
              const AiDisclaimer('AI sees only anonymous numbers (no names). Read every draft before approving; approved remarks print on the report card.'),
            ],
          ),
        );

    Widget body;
    if (batches.data == null && batches.loading) {
      body = const SkeletonList(count: 3);
    } else if ((batches.data ?? const []).isEmpty && batches.error == null) {
      body = EmptyState(title: 'No batches', description: 'You need an active batch to write remarks.', icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground));
    } else if (load.error != null && data == null) {
      body = isMissingSchema(load.error) ? SetupNeededState(migration: _migration, feature: 'Report card remarks', onRetry: load.refetch) : ErrorState(error: load.error, onRetry: load.refetch);
    } else if (data == null) {
      body = const SkeletonList(count: 4);
    } else if (data.students.isEmpty) {
      body = EmptyState(title: 'No students', description: 'This batch has no active students.', icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground));
    } else {
      body = const SizedBox.shrink();
    }

    final students = data?.students ?? const <RemarkStats>[];
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Report card remarks'),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: RefreshIndicator(
          onRefresh: load.refresh,
          child: ListView.builder(
            padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom),
            scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
            addAutomaticKeepAlives: false,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: 2 + students.length,
            itemBuilder: (_, i) {
              if (i == 0) return Padding(padding: const EdgeInsets.only(bottom: Spacing.md), child: Column(spacing: Spacing.md, children: [header(), if (unavailable.value) AiUnavailableState(onRetry: () => unavailable.value = false)]));
              if (i == 1) return body;
              final s = students[i - 2];
              final st = drafts.value[s.studentId];
              return Padding(
                key: ValueKey(s.studentId),
                padding: const EdgeInsets.only(bottom: Spacing.md),
                child: RemarkTile(
                  stats: s,
                  controller: ctl(s.studentId),
                  approved: st?.approved ?? false,
                  aiDrafted: st?.ai ?? false,
                  selected: selected.value.contains(s.studentId),
                  busy: busy.value == s.studentId,
                  disabled: busy.value != null,
                  onSelect: (v) => selected.value = v ? ({...selected.value, s.studentId}) : ({...selected.value}..remove(s.studentId)),
                  onEdited: () {
                    if (st?.approved ?? false) drafts.value = {...drafts.value, s.studentId: _Draft(ai: st?.ai ?? false)};
                  },
                  onApprove: () => approveOne(s),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

