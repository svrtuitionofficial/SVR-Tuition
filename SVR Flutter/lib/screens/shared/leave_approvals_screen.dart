import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/retry.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getTodayIST, formatRelativeTime;
import '../../lib/haptics.dart';
import '../../lib/leave_requests.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'leave_requests_screen.dart' show leaveStatusBadge;

/// One row of the approvals queue: the request (names embedded) + its "attendance already marked" hint.
/// Cached as JSON with the first page of its tab.
class LeaveApprovalItem {
  final LeaveRequest request;
  final LeaveHint? hint;
  const LeaveApprovalItem(this.request, [this.hint]);

  String get id => request.id;
  String get studentName => request.studentName ?? 'Student';

  /// Set when a parent (not the student) applied.
  String? get requesterName => request.requestedBy == request.studentId ? null : request.requesterName ?? 'Parent';

  Map<String, dynamic> toJson() => {
        ...request.toJson(),
        if (hint case final h?) 'hint': [h.marked, h.absent],
      };

  factory LeaveApprovalItem.fromJson(Object? json) {
    final j = (json as Map).cast<String, dynamic>();
    final h = j['hint'];
    return LeaveApprovalItem(LeaveRequest.fromJson(j), h is List && h.length == 2 ? (marked: (h[0] as num).toInt(), absent: (h[1] as num).toInt()) : null);
  }
}

/// A page of [status], plus the attendance hints for a pending page (bounded to that page's students and dates).
Future<List<LeaveApprovalItem>> fetchLeaveApprovalPage(String status, PageRequest<LeaveApprovalItem> page) async {
  final rows = await fetchLeavePage(status, from: page.from, to: page.to);
  final hints = status == 'pending' ? await fetchLeaveHints(rows, getTodayIST()) : const <String, LeaveHint>{};
  return [for (final r in rows) LeaveApprovalItem(r, hints[r.id])];
}

/// Tab badges after [moved] requests left `pending` for [to]. Same instance when nothing moved.
Map<String, int> leaveCountsAfterReview(Map<String, int> counts, int moved, String to) {
  if (moved <= 0) return counts;
  final pending = (counts['pending'] ?? 0) - moved;
  return {...counts, 'pending': pending < 0 ? 0 : pending, to: (counts[to] ?? 0) + moved};
}

String _days(int n) => n == 1 ? '1 day' : '$n days';

/// Tutors (their batch students, via RLS) and admin review leave. Route: /tutor/leave-approvals, /admin/leave-approvals.
class LeaveApprovalsScreen extends HookConsumerWidget {
  const LeaveApprovalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final tab = useState('pending');
    final selected = useState<Set<String>>(const {});
    final busy = useState(false);

    // Rows: one page per tab, filtered and ordered by the server. Numbers: count-only, so the badges are right
    // however many rows are loaded.
    final paged = usePagedQuery<LeaveApprovalItem>(
      (page) => fetchLeaveApprovalPage(tab.value, page),
      cacheKey: 'leave-approvals:$uid:${tab.value}',
      keys: [uid, tab.value],
      idOf: (r) => r.id,
      decodeItem: LeaveApprovalItem.fromJson,
      encodeItem: (r) => r.toJson(),
    );
    final countsQ = useAsyncData<Map<String, int>>(
      fetchLeaveCounts,
      cacheKey: 'leave-approval-counts:$uid',
      keys: [uid],
      decode: (j) => {for (final e in (j as Map).entries) e.key.toString(): (e.value as num).toInt()},
    );
    final counts = countsQ.data ?? const <String, int>{};
    final shown = paged.items;
    final pendingTab = tab.value == 'pending';

    Future<void> review(List<String> ids, {required bool approve, String? note}) async {
      if (ids.isEmpty || busy.value) return;
      final n = note?.trim();
      final to = approve ? 'approved' : 'rejected';
      final prevCounts = countsQ.data;
      final prevRows = paged.items;
      // A shortened first page reads as "no more pages": reload it once the write lands.
      final hadMore = paged.hasMore;
      busy.value = true;
      final gone = ids.toSet();
      paged.update((rows) => [for (final r in rows) if (!gone.contains(r.id)) r]);
      countsQ.setData((m) => m == null ? m : leaveCountsAfterReview(m, ids.length, to));
      selected.value = {...selected.value}..removeAll(ids);
      try {
        final done = await reviewLeaves(ids, approve: approve, note: n);
        if (done.length < ids.length) {
          toast.info('${ids.length - done.length} request${ids.length - done.length == 1 ? ' was' : 's were'} already reviewed');
          paged.refetch();
          countsQ.refetch();
        } else {
          haptics.successPattern();
          toast.success(approve ? (ids.length == 1 ? 'Leave approved' : '${ids.length} leaves approved') : 'Leave not approved', 'The student and parents are notified.');
          if (hadMore) paged.refetch();
        }
      } catch (e) {
        // Rollback first (works offline), then let the server have the last word.
        countsQ.setData((_) => prevCounts);
        paged.update((_) => prevRows);
        paged.refetch();
        toast.error('Could not update leave', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    void openReview(LeaveApprovalItem r, {bool? approve}) {
      showAppSheet<void>(
        context,
        title: approve == false ? 'Reject leave' : 'Review leave',
        subtitle: '${r.studentName} · ${leaveRangeLabel(r.request.startDate, r.request.endDate)}',
        builder: (_) => _ReviewSheet(
          rejectOnly: approve == false,
          onDone: (ok, note) => review([r.id], approve: ok, note: note),
        ),
      );
    }

    Future<void> approveSelected() async {
      final ids = selected.value.where((id) => shown.any((r) => r.id == id)).toList();
      if (ids.isEmpty) return;
      final ok = await confirm(context, 'Approve ${ids.length} leave request${ids.length == 1 ? '' : 's'}?', title: 'Approve selected', confirmLabel: 'Approve');
      if (ok) await review(ids, approve: true);
    }

    final allSelected = pendingTab && shown.isNotEmpty && shown.every((r) => selected.value.contains(r.id));
    final unavailable = paged.error is LeaveUnavailable || countsQ.error is LeaveUnavailable;

    Widget body;
    if (unavailable) {
      body = EmptyState(
        title: 'Leave requests are not set up yet',
        description: 'They appear here once the latest database update is applied.',
        icon: Icon(LucideIcons.calendarOff, size: 26, color: c.mutedForeground),
      );
    } else if (paged.loading && shown.isEmpty) {
      body = const SkeletonList(count: 4);
    } else if (paged.error != null && shown.isEmpty) {
      body = ErrorState(error: paged.error, onRetry: paged.refetch);
    } else if (shown.isEmpty) {
      body = EmptyState(
        title: pendingTab ? 'No pending requests' : 'Nothing here yet',
        description: pendingTab ? 'Leave requests from students and parents show up here.' : null,
        icon: Icon(LucideIcons.calendarCheck, size: 26, color: c.mutedForeground),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          for (final r in shown)
            LeaveApprovalCard(
              key: ValueKey(r.id),
              request: r.request,
              studentName: r.studentName,
              requesterName: r.requesterName,
              hint: r.hint,
              selected: pendingTab ? selected.value.contains(r.id) : null,
              onSelect: (v) => selected.value = v ? {...selected.value, r.id} : ({...selected.value}..remove(r.id)),
              onApprove: pendingTab && !busy.value ? () => review([r.id], approve: true) : null,
              onReject: pendingTab && !busy.value ? () => openReview(r, approve: false) : null,
              onTap: pendingTab ? () => openReview(r) : null,
            ),
          PagedFooter(data: paged, auto: false),
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Leave Approvals'),
      body: AppScreen(
        onRefresh: () => Future.wait([paged.refresh(), countsQ.refresh()]),
        refreshing: paged.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Segmented<String>(
              value: tab.value,
              onChanged: (v) {
                haptics.selection();
                tab.value = v;
                selected.value = const {};
              },
              options: [
                SegmentOption(value: 'pending', label: 'Pending', count: counts['pending'] ?? 0),
                SegmentOption(value: 'approved', label: 'Approved', count: counts['approved'] ?? 0),
                SegmentOption(value: 'rejected', label: 'Rejected', count: counts['rejected'] ?? 0),
              ],
            ),
            if (pendingTab && shown.length > 1)
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: AppButton(
                      title: allSelected ? 'Clear selection' : 'Select all',
                      variant: ButtonVariant.ghost,
                      size: ButtonSize.sm,
                      onPressed: () => selected.value = allSelected ? const {} : {for (final r in shown) r.id},
                    ),
                  ),
                  Expanded(
                    child: AppButton(
                      title: 'Approve ${selected.value.isEmpty ? '' : '(${selected.value.length})'}'.trim(),
                      variant: ButtonVariant.success,
                      size: ButtonSize.sm,
                      disabled: selected.value.isEmpty,
                      loading: busy.value,
                      onPressed: approveSelected,
                      icon: const Icon(LucideIcons.checkCheck, size: 16, color: Palette.white),
                    ),
                  ),
                ],
              ),
            body,
          ],
        ),
      ),
    );
  }
}

// One request in the approvals queue. [selected] null hides the bulk checkbox (reviewed tabs).
class LeaveApprovalCard extends ConsumerWidget {
  final LeaveRequest request;
  final String studentName;
  /// Set when a parent (not the student) applied.
  final String? requesterName;
  final LeaveHint? hint;
  final bool? selected;
  final ValueChanged<bool>? onSelect;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;
  final VoidCallback? onTap;
  const LeaveApprovalCard({
    super.key,
    required this.request,
    required this.studentName,
    this.requesterName,
    this.hint,
    this.selected,
    this.onSelect,
    this.onApprove,
    this.onReject,
    this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final r = request;
    final pending = r.status == 'pending';
    final badge = leaveStatusBadge(r.status);
    final by = requesterName == null ? 'Applied by student' : 'Applied by $requesterName';
    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              if (selected != null)
                Semantics(
                  label: 'Select $studentName',
                  child: SizedBox(
                    width: kTouchTarget,
                    height: kTouchTarget,
                    child: Checkbox.adaptive(value: selected, activeColor: c.primary, onChanged: (v) => onSelect?.call(v ?? false)),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(studentName, variant: TextVariant.subheading, maxLines: 1, overflow: TextOverflow.ellipsis),
                    AppText('${leaveRangeLabel(r.startDate, r.endDate)} · ${_days(leaveDays(r.startDate, r.endDate))}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                  ],
                ),
              ),
              if (!pending) AppBadge(label: badge.label, tone: badge.tone),
            ],
          ),
          AppText(r.reason, maxLines: 4, overflow: TextOverflow.ellipsis),
          AppText('$by · ${formatRelativeTime(r.createdAt)}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
          if (pending && hint != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Icon(LucideIcons.triangleAlert, size: 14, color: c.warning),
                Expanded(
                  child: AppText(
                    'Attendance already marked on ${_days(hint!.marked)}${hint!.absent > 0 ? ' (${hint!.absent} absent)' : ''} in this range',
                    variant: TextVariant.small,
                    color: c.warning,
                  ),
                ),
              ],
            ),
          if (!pending && r.reviewNote != null && r.reviewNote!.trim().isNotEmpty)
            AppText('Note: ${r.reviewNote}', variant: TextVariant.caption, tone: TextTone.muted),
          if (pending && (onApprove != null || onReject != null))
            Row(
              spacing: Spacing.sm,
              children: [
                Expanded(child: AppButton(title: 'Reject', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: onReject)),
                Expanded(child: AppButton(title: 'Approve', variant: ButtonVariant.success, size: ButtonSize.sm, onPressed: onApprove)),
              ],
            ),
        ],
      ),
    );
  }
}

class _ReviewSheet extends HookConsumerWidget {
  final bool rejectOnly;
  final void Function(bool approve, String? note) onDone;
  const _ReviewSheet({required this.rejectOnly, required this.onDone});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final note = useTextEditingController();
    void done(bool approve) {
      Navigator.of(context).pop();
      onDone(approve, note.text);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(
          label: 'Note (optional)',
          controller: note,
          multiline: true,
          maxLength: 500,
          placeholder: rejectOnly ? 'e.g. Unit test that day, please attend' : 'Visible to the student and parents',
        ),
        Row(
          spacing: Spacing.md,
          children: [
            Expanded(child: AppButton(title: rejectOnly ? 'Cancel' : 'Reject', variant: rejectOnly ? ButtonVariant.outline : ButtonVariant.destructive, onPressed: () => rejectOnly ? Navigator.of(context).pop() : done(false))),
            Expanded(
              child: rejectOnly
                  ? AppButton(title: 'Reject', variant: ButtonVariant.destructive, onPressed: () => done(false))
                  : AppButton(title: 'Approve', variant: ButtonVariant.success, onPressed: () => done(true)),
            ),
          ],
        ),
      ],
    );
  }
}
