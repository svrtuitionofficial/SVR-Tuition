import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/retry.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getTodayIST, formatRelativeTime;
import '../../lib/haptics.dart';
import '../../lib/leave_requests.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../parent/components/student_selector.dart';
import '../parent/hooks/use_linked_students.dart';

({String label, BadgeTone tone}) leaveStatusBadge(String status) => switch (status) {
      'approved' => (label: 'Approved', tone: BadgeTone.success),
      'rejected' => (label: 'Not approved', tone: BadgeTone.destructive),
      'cancelled' => (label: 'Cancelled', tone: BadgeTone.neutral),
      _ => (label: 'Pending', tone: BadgeTone.warning),
    };

String _days(int n) => n == 1 ? '1 day' : '$n days';

List<LeaveRequest> _decodeList(Object? j) => (j as List).map((e) => LeaveRequest.fromJson((e as Map).cast<String, dynamic>())).toList();

/// Students apply for their own leave; parents for a linked child. Route: /student/leave, /parent/leave.
class LeaveRequestsScreen extends HookConsumerWidget {
  const LeaveRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider)!;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Leave Requests'),
      body: profile.role == UserRole.parent ? const _ParentLeave() : _LeaveBody(studentId: profile.id),
    );
  }
}

class _ParentLeave extends HookConsumerWidget {
  const _ParentLeave();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ls = useLinkedStudents(ref);
    final sid = ls.selectedId;
    if (sid == null) {
      return AppScreen(
        onRefresh: ls.refresh,
        child: ls.loading
            ? const SkeletonList(count: 3)
            : ls.error != null
                ? ErrorState(error: ls.error, onRetry: ls.refetch)
                : EmptyState(
                    title: 'No linked students',
                    description: 'Link your child to your account to apply for leave.',
                    icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
                  ),
      );
    }
    return _LeaveBody(
      key: ValueKey(sid),
      studentId: sid,
      studentName: ls.selected?.displayName,
      header: StudentSelector(students: ls.students, value: sid, onChange: ls.select),
    );
  }
}

class _LeaveBody extends HookConsumerWidget {
  final String studentId;
  final String? studentName;
  final Widget? header;
  const _LeaveBody({super.key, required this.studentId, this.studentName, this.header});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final q = useAsyncData<List<LeaveRequest>>(
      () => fetchLeaveRequests(studentId: studentId, limit: 100),
      cacheKey: 'leave:$uid:$studentId',
      keys: [studentId],
      encode: (v) => v.map((r) => r.toJson()).toList(),
      decode: _decodeList,
    );
    final items = q.data ?? const <LeaveRequest>[];
    final rows = useWindowed(items);
    final cancelling = useState<String?>(null);
    final unavailable = q.error is LeaveUnavailable;

    Future<bool> submit(String start, String end, String reason) async {
      try {
        final created = await applyLeave(studentId: studentId, start: start, end: end, reason: reason);
        q.setData((list) => [created, ...?list]);
        haptics.successPattern();
        toast.success('Leave request sent', 'The tutor has been notified.');
        return true;
      } on LeaveUnavailable {
        toast.error('Leave requests are not available yet');
        return false;
      } catch (e) {
        toast.error('Could not send leave request', errorMessage(e));
        return false;
      }
    }

    void openApply() {
      showAppSheet<void>(
        context,
        title: 'Apply for Leave',
        subtitle: studentName == null ? 'Your tutor gets notified instantly' : 'For $studentName',
        builder: (_) => LeaveApplyForm(todayIso: getTodayIST(), existing: items, onSubmit: submit),
      );
    }

    Future<void> cancel(LeaveRequest r) async {
      final ok = await confirm(context, 'Withdraw the leave request for ${leaveRangeLabel(r.startDate, r.endDate)}?',
          title: 'Cancel request', confirmLabel: 'Cancel request', cancelLabel: 'Keep', destructive: true);
      if (!ok || !context.mounted) return;
      final prev = q.data;
      cancelling.value = r.id;
      q.setData((list) => [for (final x in list ?? const <LeaveRequest>[]) x.id == r.id ? LeaveRequest.fromJson({...x.toJson(), 'status': 'cancelled'}) : x]);
      try {
        await cancelLeave(r.id);
        haptics.lightClick();
        toast.success('Leave request cancelled');
      } catch (e) {
        q.setData((_) => prev);
        toast.error('Could not cancel', errorMessage(e));
      } finally {
        if (context.mounted) cancelling.value = null;
      }
    }

    Widget body;
    if (unavailable) {
      body = EmptyState(
        title: 'Leave requests are coming soon',
        description: 'This feature is being set up. Please inform your tutor directly for now.',
        icon: Icon(LucideIcons.calendarOff, size: 26, color: c.mutedForeground),
      );
    } else if (q.loading && q.data == null) {
      body = const SkeletonList(count: 3);
    } else if (q.error != null && q.data == null) {
      body = ErrorState(error: q.error, onRetry: q.refetch);
    } else if (items.isEmpty) {
      body = EmptyState(
        title: 'No leave requests yet',
        description: 'Going to miss class? Apply here and your tutor is told right away.',
        icon: Icon(LucideIcons.calendarCheck, size: 26, color: c.mutedForeground),
        action: openApply,
        actionLabel: 'Apply for leave',
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          for (final r in rows.visible)
            LeaveRequestCard(key: ValueKey(r.id), request: r, cancelling: cancelling.value == r.id, onCancel: r.status == 'pending' ? () => cancel(r) : null),
          ShowMore(remaining: rows.remaining, pageSize: rows.pageSize, onTap: rows.showMore),
        ],
      );
    }

    return AppScreen(
      onRefresh: q.refresh,
      refreshing: q.refreshing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          ?header,
          if (!unavailable)
            AppCard(
              child: Row(
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                    child: Icon(LucideIcons.calendarMinus, size: 22, color: c.primary),
                  ),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        AppText('Need a day off?', variant: TextVariant.subheading),
                        AppText('Up to $leaveMaxDays days. Sick days can be applied up to $leaveBackdateDays days late.', variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  ),
                  AppButton(title: 'Apply', size: ButtonSize.sm, onPressed: openApply, icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white)),
                ],
              ),
            ),
          body,
        ],
      ),
    );
  }
}

/// One of the requester's own leave requests.
class LeaveRequestCard extends ConsumerWidget {
  final LeaveRequest request;
  final VoidCallback? onCancel;
  final bool cancelling;
  const LeaveRequestCard({super.key, required this.request, this.onCancel, this.cancelling = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final r = request;
    final badge = leaveStatusBadge(r.status);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText(leaveRangeLabel(r.startDate, r.endDate), variant: TextVariant.subheading, maxLines: 2)),
              AppBadge(label: badge.label, tone: badge.tone),
            ],
          ),
          AppText('${_days(leaveDays(r.startDate, r.endDate))} · Applied ${formatRelativeTime(r.createdAt)}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
          AppText(r.reason, maxLines: 6, overflow: TextOverflow.ellipsis),
          if (r.reviewNote != null && r.reviewNote!.trim().isNotEmpty)
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.sm,
                children: [
                  Icon(LucideIcons.messageSquareText, size: 16, color: c.mutedForeground),
                  Expanded(child: AppText(r.reviewNote!, variant: TextVariant.caption)),
                ],
              ),
            ),
          if (onCancel != null)
            Align(
              alignment: Alignment.centerRight,
              child: AppButton(title: 'Cancel request', variant: ButtonVariant.outline, size: ButtonSize.sm, loading: cancelling, onPressed: onCancel),
            ),
        ],
      ),
    );
  }
}

/// Apply sheet body: date range, quick reasons, free-text reason. [onSubmit] resolves true when saved.
class LeaveApplyForm extends HookConsumerWidget {
  final String todayIso;
  final List<LeaveRequest> existing;
  final Future<bool> Function(String start, String end, String reason) onSubmit;
  const LeaveApplyForm({super.key, required this.todayIso, required this.existing, required this.onSubmit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final start = useState<String?>(null);
    final end = useState<String?>(null);
    final reason = useTextEditingController();
    useListenable(reason);
    final error = useState<String?>(null);
    final saving = useState(false);
    final today = DateTime.parse(todayIso);

    Future<void> pickRange() async {
      final picked = await showDateRangePicker(
        context: context,
        firstDate: today.subtract(const Duration(days: leaveBackdateDays)),
        lastDate: today.add(const Duration(days: 365)),
        initialDateRange: start.value == null ? null : DateTimeRange(start: DateTime.parse(start.value!), end: DateTime.parse(end.value!)),
        helpText: 'Select leave dates',
      );
      if (picked == null) return;
      start.value = formatDateISO(picked.start);
      end.value = formatDateISO(picked.end);
      error.value = null;
    }

    Future<void> submit() async {
      final problem = validateLeave(start: start.value, end: end.value, reason: reason.text, todayIso: todayIso, existing: existing);
      if (problem != null) {
        error.value = problem;
        haptics.errorPattern();
        return;
      }
      saving.value = true;
      final ok = await onSubmit(start.value!, end.value!, reason.text.trim());
      if (!context.mounted) return;
      saving.value = false;
      if (ok) Navigator.of(context).pop();
    }

    final has = start.value != null && end.value != null;
    return PopScope(
      canPop: !saving.value,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              const FieldLabel('Dates', required: true),
              FieldTrigger(
                onTap: pickRange,
                semanticsLabel: 'Leave dates',
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Icon(LucideIcons.calendarRange, size: 18, color: c.mutedForeground),
                    Expanded(
                      child: AppText(
                        has ? '${leaveRangeLabel(start.value!, end.value!)} · ${_days(leaveDays(start.value!, end.value!))}' : 'Select first and last day',
                        tone: has ? TextTone.defaultTone : TextTone.muted,
                        maxLines: 2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const FieldLabel('Quick reason'),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              for (final q in leaveQuickReasons)
                AppChip(
                  label: q,
                  outline: true,
                  selected: reason.text.trim() == q,
                  onTap: () {
                    haptics.selection();
                    reason.text = q;
                    error.value = null;
                  },
                ),
            ],
          ),
          AppInput(
            label: 'Reason',
            required: true,
            controller: reason,
            multiline: true,
            maxLength: 500,
            placeholder: 'e.g. Fever since last night, doctor advised rest',
            onChanged: (_) => error.value = null,
          ),
          if (error.value != null) AppText(error.value!, variant: TextVariant.caption, color: c.destructive),
          Row(
            spacing: Spacing.md,
            children: [
              Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, disabled: saving.value, onPressed: () => Navigator.of(context).pop())),
              Expanded(child: AppButton(title: 'Send Request', loading: saving.value, onPressed: submit)),
            ],
          ),
        ],
      ),
    );
  }
}
