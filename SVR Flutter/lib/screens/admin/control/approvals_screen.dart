import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/approvals.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatDateTime, formatRelativeTime, formatRupees;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/paged_select.dart' show idChunks;
import '../payments/finance_math.dart' show paiseToInput, parseRupeesToPaise;

const controlMigration = '20261006_admin_control.sql';

class ApprovalRequest {
  final String id;
  final ApprovalType type;
  final Map<String, dynamic> payload;
  final int? amount;
  final String summary;
  final String? reason, note, decidedAt;
  final String requestedBy, status, createdAt;
  final String? decidedBy;
  final Map<String, dynamic>? result;
  const ApprovalRequest({
    required this.id,
    required this.type,
    required this.payload,
    this.amount,
    required this.summary,
    this.reason,
    this.note,
    this.decidedAt,
    required this.requestedBy,
    required this.status,
    required this.createdAt,
    this.decidedBy,
    this.result,
  });

  factory ApprovalRequest.fromJson(Map<String, dynamic> j) => ApprovalRequest(
        id: '${j['id']}',
        type: approvalTypeOf(j['type']),
        payload: j['payload'] is Map ? Map<String, dynamic>.from(j['payload'] as Map) : const {},
        amount: (j['amount'] as num?)?.toInt(),
        summary: '${j['summary'] ?? ''}',
        reason: j['reason'] as String?,
        note: j['note'] as String?,
        decidedAt: j['decided_at'] as String?,
        requestedBy: '${j['requested_by']}',
        status: '${j['status']}',
        createdAt: '${j['created_at']}',
        decidedBy: j['decided_by'] as String?,
        result: j['result'] is Map ? Map<String, dynamic>.from(j['result'] as Map) : null,
      );
}

const _cols = 'id, type, payload, amount, summary, reason, requested_by, status, decided_by, decided_at, note, result, created_at';
const _page = 50;

typedef ApprovalsData = ({List<ApprovalRequest> rows, Map<String, String> names, bool more});

Future<ApprovalsData> loadApprovals({required bool pending, int offset = 0}) async {
  final base = supabase.from('approval_requests').select(_cols);
  final rows = pending
      ? await base.eq('status', 'pending').order('created_at', ascending: false).range(offset, offset + _page - 1)
      : await base.neq('status', 'pending').order('created_at', ascending: false).range(offset, offset + _page - 1);
  final list = [for (final r in rows) ApprovalRequest.fromJson(r)];
  final ids = {for (final r in list) ...[r.requestedBy, ?r.decidedBy]}.toList();
  final names = <String, String>{};
  for (final chunk in idChunks(ids)) {
    for (final p in await supabase.from('profiles').select('id, full_name, email, role').inFilter('id', chunk)) {
      final n = '${p['full_name'] ?? ''}'.trim();
      names['${p['id']}'] = '${n.isNotEmpty ? n : p['email']} (${p['role']})';
    }
  }
  return (rows: list, names: names, more: rows.length == _page);
}

IconData approvalIcon(ApprovalType t) => switch (t) {
      ApprovalType.refund => LucideIcons.undo2,
      ApprovalType.discount => LucideIcons.percent,
      ApprovalType.feeWaiver => LucideIcons.badgePercent,
      ApprovalType.deleteStudent => LucideIcons.userX,
      ApprovalType.payrollPayment => LucideIcons.wallet,
      ApprovalType.other => LucideIcons.circleQuestionMark,
    };

BadgeTone _statusTone(String s) => switch (s) {
      'approved' => BadgeTone.success,
      'rejected' => BadgeTone.destructive,
      'failed' => BadgeTone.warning,
      'cancelled' => BadgeTone.neutral,
      _ => BadgeTone.info,
    };

/// Admin › Approvals (owner only): requests from staff to refund, discount, waive a fee, delete a student or pay a
/// salary. Approving runs the action on the server; rejecting tells the requester why.
class ApprovalsScreen extends HookConsumerWidget {
  const ApprovalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = useState('pending');
    final extra = useState<List<ApprovalRequest>>(const []);
    final extraNames = useState<Map<String, String>>(const {});
    final more = useState<bool?>(null);
    final loadingMore = useState(false);
    final data = useAsyncData(() => loadApprovals(pending: tab.value == 'pending'), keys: [tab.value]);
    useEffect(() {
      extra.value = const [];
      extraNames.value = const {};
      more.value = null;
      return null;
    }, [tab.value, data.data]);

    Future<void> loadMore() async {
      if (loadingMore.value) return;
      loadingMore.value = true;
      try {
        final next = await loadApprovals(pending: tab.value == 'pending', offset: (data.data?.rows.length ?? 0) + extra.value.length);
        if (!context.mounted) return;
        extra.value = [...extra.value, ...next.rows];
        extraNames.value = {...extraNames.value, ...next.names};
        more.value = next.more;
      } catch (e) {
        ref.read(toastProvider).error('Could not load more', errorMessage(e));
      } finally {
        if (context.mounted) loadingMore.value = false;
      }
    }

    Future<void> openRules() async {
      await showAppSheet<void>(context, title: 'What needs my approval', subtitle: 'Applies to sub-admins and tutors. You never need approval.', builder: (_) => const ApprovalRulesForm());
    }

    Future<void> open(ApprovalRequest r, Map<String, String> names) async {
      final changed = await showAppSheet<bool>(context, title: approvalTypeLabels[r.type], subtitle: r.summary, builder: (_) => ApprovalDetail(request: r, names: names));
      if (changed == true) await data.refetch();
    }

    Widget body;
    if (data.error != null && isMissingSchema(data.error)) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: SetupNeededState(migration: controlMigration, feature: 'Approvals', onRetry: data.refetch));
    } else if (data.data == null) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: data.error != null ? ErrorState(error: data.error, onRetry: data.refetch) : const SkeletonList());
    } else {
      final rows = [...data.data!.rows, ...extra.value];
      final names = {...data.data!.names, ...extraNames.value};
      body = ApprovalsList(
        tab: tab.value,
        rows: rows,
        names: names,
        canLoadMore: more.value ?? data.data!.more,
        loadingMore: loadingMore.value,
        onTab: (t) => tab.value = t,
        onOpen: (r) => open(r, names),
        onLoadMore: loadMore,
        onRefresh: data.refresh,
      );
    }
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Approvals', actions: [
        AppIconButton(icon: const Icon(LucideIcons.settings2, size: 20), accessibilityLabel: 'Approval rules', onPressed: openRules),
      ]),
      body: body,
    );
  }
}

/// Approvals list (layout-tested).
class ApprovalsList extends ConsumerWidget {
  final String tab;
  final List<ApprovalRequest> rows;
  final Map<String, String> names;
  final bool canLoadMore, loadingMore;
  final ValueChanged<String> onTab;
  final void Function(ApprovalRequest) onOpen;
  final VoidCallback onLoadMore;
  final Future<void> Function() onRefresh;
  const ApprovalsList({
    super.key,
    required this.tab,
    required this.rows,
    required this.names,
    required this.canLoadMore,
    required this.loadingMore,
    required this.onTab,
    required this.onOpen,
    required this.onLoadMore,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final count = rows.length + 2;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
        itemCount: count,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: Spacing.md),
              child: Segmented<String>(
                value: tab,
                options: [SegmentOption(value: 'pending', label: 'Pending', count: tab == 'pending' ? rows.length : null), const SegmentOption(value: 'history', label: 'History')],
                onChanged: onTab,
              ),
            );
          }
          if (i == count - 1) {
            if (rows.isEmpty) {
              return EmptyState(
                title: tab == 'pending' ? 'Nothing waiting for you' : 'No decisions yet',
                description: tab == 'pending' ? 'Requests from staff for refunds, waivers, deletions and salary payments appear here.' : null,
                icon: Icon(LucideIcons.inbox, size: 26, color: c.mutedForeground),
              );
            }
            return canLoadMore ? Padding(padding: const EdgeInsets.only(top: Spacing.sm), child: AppButton(title: 'Load more', variant: ButtonVariant.ghost, loading: loadingMore, onPressed: onLoadMore)) : const SizedBox.shrink();
          }
          final r = rows[i - 1];
          return Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: ListRow(
              title: r.summary,
              subtitle: '${names[r.requestedBy] ?? 'Staff'} · ${formatRelativeTime(r.createdAt)}',
              left: Icon(approvalIcon(r.type), size: 20, color: c.primary),
              badge: Wrap(spacing: Spacing.xs, runSpacing: Spacing.xs, children: [
                AppBadge(label: approvalTypeLabels[r.type]!),
                if (r.status != 'pending') AppBadge(label: r.status[0].toUpperCase() + r.status.substring(1), tone: _statusTone(r.status)),
              ]),
              right: r.amount != null && r.amount! > 0 ? AppText(formatRupees(r.amount), variant: TextVariant.label) : null,
              onTap: () => onOpen(r),
            ),
          );
        },
      ),
    );
  }
}

/// One request: details, and Approve / Reject with a note while pending.
class ApprovalDetail extends HookConsumerWidget {
  final ApprovalRequest request;
  final Map<String, String> names;
  const ApprovalDetail({super.key, required this.request, required this.names});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final note = useTextEditingController();
    final busy = useState<String?>(null);
    final r = request;

    Future<void> decide(String decision) async {
      final approve = decision == 'approve';
      if (!approve && note.text.trim().isEmpty) {
        toast.error('Add a note', 'Tell the requester why it was rejected.');
        return;
      }
      final what = switch (r.type) {
        ApprovalType.deleteStudent => 'permanently deletes the student and their records',
        ApprovalType.refund => 'marks the payment refunded',
        ApprovalType.feeWaiver => 'waives the fee for that month',
        ApprovalType.discount => 'reduces the pending fee',
        ApprovalType.payrollPayment => 'records the salary as paid and books the expense',
        ApprovalType.other => 'records your approval',
      };
      if (!await confirm(context, approve ? 'Approve "${r.summary}"? This $what.' : 'Reject "${r.summary}"?', title: approve ? 'Approve request' : 'Reject request', confirmLabel: approve ? 'Approve' : 'Reject', destructive: !approve || r.type == ApprovalType.deleteStudent)) {
        return;
      }
      busy.value = decision;
      try {
        final res = await api<Map<String, dynamic>>('/api/admin/approvals/${r.id}/decide', method: 'POST', body: {'decision': decision, 'note': note.text.trim()}, timeout: const Duration(seconds: 75));
        final status = '${res['status'] ?? (approve ? 'approved' : 'rejected')}';
        if (status == 'failed') {
          toast.error('Approved, but the action failed', '${res['error'] ?? 'See the request for details.'}');
        } else {
          toast.success(approve ? 'Approved and done' : 'Rejected', approve ? '${approvalTypeLabels[r.type]} completed. The requester has been told.' : 'The requester has been told.');
        }
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error('Could not ${approve ? 'approve' : 'reject'}', e is ApiError && e.status == 404 ? 'Deploy the latest server, then try again.' : errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    final lines = [
      if (r.amount != null && r.amount! > 0) ('Amount', formatRupees(r.amount)),
      ...describeApprovalPayload(r.type, r.payload),
      ('Requested by', names[r.requestedBy] ?? 'Staff'),
      ('Requested', formatDateTime(r.createdAt)),
      if (r.decidedBy != null) ('Decided by', names[r.decidedBy] ?? 'Owner'),
      if (r.decidedAt != null) ('Decided', formatDateTime(r.decidedAt)),
    ];
    final error = r.result?['error'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (r.status != 'pending') Align(alignment: Alignment.centerLeft, child: AppBadge(label: r.status.toUpperCase(), tone: _statusTone(r.status))),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.xs, children: [for (final (k, v) in lines) KeyValue(label: k, value: v)]),
        ),
        if ((r.reason ?? '').isNotEmpty) AppCard(child: AppText('Reason: ${r.reason}', variant: TextVariant.caption)),
        if ((r.note ?? '').isNotEmpty) AppCard(child: AppText('Owner note: ${r.note}', variant: TextVariant.caption)),
        if (error != null) AppCard(child: AppText('Action failed: $error', variant: TextVariant.caption, tone: TextTone.destructive)),
        if (r.status == 'pending') ...[
          AppInput(label: 'Note to the requester', controller: note, multiline: true, maxLength: 500, hint: 'Required when rejecting'),
          Row(spacing: Spacing.sm, children: [
            Expanded(child: AppButton(title: 'Reject', variant: ButtonVariant.outline, loading: busy.value == 'reject', disabled: busy.value != null, onPressed: () => decide('reject'))),
            Expanded(child: AppButton(title: 'Approve', variant: ButtonVariant.success, loading: busy.value == 'approve', disabled: busy.value != null, onPressed: () => decide('approve'))),
          ]),
        ],
      ],
    );
  }
}

/// Owner: which actions need approval, and above what amount.
class ApprovalRulesForm extends HookConsumerWidget {
  const ApprovalRulesForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final rules = useState<Map<ApprovalType, ApprovalRule>?>(null);
    final error = useState<Object?>(null);
    final saving = useState(false);
    final controllers = useMemoized(() => {for (final t in amountApprovalTypes) t: TextEditingController()}, const []);
    useEffect(() => () {
          for (final c in controllers.values) {
            c.dispose();
          }
        }, const []);
    Future<void> load() async {
      error.value = null;
      try {
        final row = await supabase.from('owner_settings').select('approval_rules').eq('id', 1).maybeSingle();
        final parsed = parseApprovalRules(row?['approval_rules']);
        for (final e in controllers.entries) {
          final t = parsed[e.key]?.threshold ?? 0;
          e.value.text = t == 0 ? '' : paiseToInput(t);
        }
        if (context.mounted) rules.value = parsed;
      } catch (e) {
        if (context.mounted) error.value = e;
      }
    }

    useEffect(() {
      load();
      return null;
    }, const []);

    Future<void> save() async {
      final current = rules.value;
      if (current == null) return;
      final next = <ApprovalType, ApprovalRule>{};
      for (final t in configurableApprovalTypes) {
        var threshold = 0;
        final ctl = controllers[t];
        if (ctl != null && ctl.text.trim().isNotEmpty) {
          final p = parseRupeesToPaise(ctl.text);
          if (p == null) {
            toast.error('Check the amount for ${approvalTypeLabels[t]}');
            return;
          }
          threshold = p;
        }
        next[t] = ApprovalRule(current[t]?.required ?? false, threshold);
      }
      saving.value = true;
      try {
        await supabase.from('owner_settings').update({'approval_rules': approvalRulesJson(next)}).eq('id', 1);
        toast.success('Approval rules saved');
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not save the rules', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    if (error.value != null) {
      return isMissingSchema(error.value) ? SetupNeededState(migration: controlMigration, feature: 'Approval rules', onRetry: load) : ErrorState(error: error.value, onRetry: load);
    }
    final r = rules.value;
    if (r == null) return const SizedBox(height: 200, child: LoadingState());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        for (final t in configurableApprovalTypes)
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [
              Row(children: [
                Icon(approvalIcon(t), size: 18),
                const SizedBox(width: Spacing.sm),
                Expanded(child: AppText(approvalTypeLabels[t]!, variant: TextVariant.label)),
                Switch.adaptive(value: r[t]?.required ?? false, onChanged: (v) => rules.value = {...r, t: ApprovalRule(v, r[t]?.threshold ?? 0)}),
              ]),
              if ((r[t]?.required ?? false) && controllers[t] != null)
                AppInput(label: 'Only when the amount is at least (₹)', controller: controllers[t], keyboardType: const TextInputType.numberWithOptions(decimal: true), hint: 'Leave empty to approve every one'),
            ]),
          ),
        AppButton(title: 'Save rules', fullWidth: true, loading: saving.value, onPressed: save),
      ],
    );
  }
}
