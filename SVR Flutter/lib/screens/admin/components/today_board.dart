import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption;

import '../../../core/supabase.dart';
import '../../../lib/csv_export.dart' show fetchAllPages;
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart' show getISTDateParts, getTodayIST, monthNames;
import '../../../lib/payment_status.dart';
import '../../../models/attendance.dart' show formatLateMinutes;
import '../../../navigation/router.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'admin_data.dart';

/// The admin's "today" numbers. Null = that source is not available (table not migrated, RLS, offline).
class TodayBoard {
  final int absent, late, lateMinutes;
  final int batches;
  final List<String> unmarked;
  final int pendingApprovals;
  final int? pendingLeaves, openDoubts, feesDue;
  final int month;
  const TodayBoard({
    required this.absent,
    required this.late,
    required this.lateMinutes,
    required this.batches,
    required this.unmarked,
    required this.pendingApprovals,
    required this.pendingLeaves,
    required this.openDoubts,
    required this.feesDue,
    required this.month,
  });

  factory TodayBoard.fromJson(Object? json) {
    final j = (json as Map).cast<String, dynamic>();
    int i(String k) => (j[k] as num?)?.toInt() ?? 0;
    int? n(String k) => (j[k] as num?)?.toInt();
    return TodayBoard(
      absent: i('absent'),
      late: i('late'),
      lateMinutes: i('lateMinutes'),
      batches: i('batches'),
      unmarked: [for (final s in (j['unmarked'] as List?) ?? const []) s.toString()],
      pendingApprovals: i('pendingApprovals'),
      pendingLeaves: n('pendingLeaves'),
      openDoubts: n('openDoubts'),
      feesDue: n('feesDue'),
      month: n('month') ?? DateTime.now().month,
    );
  }

  Map<String, dynamic> toJson() => {
    'absent': absent,
    'late': late,
    'lateMinutes': lateMinutes,
    'batches': batches,
    'unmarked': unmarked,
    'pendingApprovals': pendingApprovals,
    'pendingLeaves': pendingLeaves,
    'openDoubts': openDoubts,
    'feesDue': feesDue,
    'month': month,
  };
}

/// Folds today's attendance rows + active batches + this month's payments into the board. Pure, for tests.
TodayBoard buildTodayBoard({
  required List<Map<String, dynamic>> attendance,
  required List<Map<String, dynamic>> batches,
  required int pendingApprovals,
  required int? pendingLeaves,
  required int? openDoubts,
  required List<String>? activeStudentIds,
  required List<Map<String, dynamic>>? monthPayments,
  required int month,
}) {
  var absent = 0, late = 0, lateMinutes = 0;
  final marked = <String>{};
  for (final a in attendance) {
    final b = a['batch_id'];
    if (b is String) marked.add(b);
    if (a['status'] == 'absent') absent++;
    if (a['status'] == 'late') {
      late++;
      lateMinutes += (a['late_minutes'] as num?)?.toInt() ?? 0;
    }
  }
  int? feesDue;
  if (activeStudentIds != null && monthPayments != null) {
    // Settled = approved, or submitted with a UTR / screenshot and waiting for approval (as the fee summary counts).
    final settled = {
      for (final p in monthPayments)
        if (isPaidLikePaymentStatus(p['status']) ||
            (isPendingPaymentStatus(p['status']) && (((p['proof_url'] as String?) ?? '').isNotEmpty || ((p['transaction_id'] as String?) ?? '').isNotEmpty)))
          p['student_id'],
    };
    feesDue = activeStudentIds.where((id) => !settled.contains(id)).length;
  }
  return TodayBoard(
    absent: absent,
    late: late,
    lateMinutes: lateMinutes,
    batches: batches.length,
    unmarked: [
      for (final b in batches)
        if (!marked.contains(b['id'])) (b['name'] ?? 'Batch').toString(),
    ],
    pendingApprovals: pendingApprovals,
    pendingLeaves: pendingLeaves,
    openDoubts: openDoubts,
    feesDue: feesDue,
    month: month,
  );
}

/// One parallel round; every query is a head count or bounded to today / this month / active rows, narrow columns.
Future<TodayBoard> loadTodayBoard() async {
  final today = getTodayIST();
  final now = getISTDateParts(DateTime.now());
  final r = await Future.wait<Object?>([
    withOptionalColumn(
      'late_minutes',
      (x) => fetchAllPages((f, t) => supabase.from('attendance').select('batch_id, status$x').eq('date', today).order('id').range(f, t), cap: 10000),
    ),
    supabase.from('batches').select('id, name').eq('is_active', true).order('name'),
    supabase.from('payments').count(CountOption.exact).eq('status', 'pending').or('proof_url.not.is.null,transaction_id.not.is.null'),
    optional(supabase.from('leave_requests').count(CountOption.exact).eq('status', 'pending')),
    optional(supabase.from('doubts').count(CountOption.exact).eq('status', 'open').isFilter('first_response_at', null)),
    optional(fetchAllPages((f, t) => supabase.from('profiles').select('id').eq('role', 'student').eq('is_active', true).order('id').range(f, t))),
    optional(
      fetchAllPages(
        (f, t) => supabase
            .from('payments')
            .select('student_id, status, proof_url, transaction_id')
            .eq('month', now.month)
            .eq('year', now.year)
            .order('id')
            .range(f, t),
      ),
    ),
  ]);
  return buildTodayBoard(
    attendance: r[0] as List<Map<String, dynamic>>,
    batches: r[1] as List<Map<String, dynamic>>,
    pendingApprovals: r[2] as int,
    pendingLeaves: r[3] as int?,
    openDoubts: r[4] as int?,
    activeStudentIds: (r[5] as List<Map<String, dynamic>>?)?.map((e) => e['id'] as String).toList(),
    monthPayments: r[6] as List<Map<String, dynamic>>?,
    month: now.month,
  );
}

AsyncData<TodayBoard> useTodayBoard() =>
    useAsyncData<TodayBoard>(loadTodayBoard, cacheKey: 'admin-today-board', decode: TodayBoard.fromJson, encode: (b) => b.toJson());

/// "Today" command center: every number is a tap into the screen that resolves it.
class TodayCommandCenter extends ConsumerWidget {
  final AsyncData<TodayBoard> board;
  const TodayCommandCenter({super.key, required this.board});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final b = board.data;
    Widget body;
    if (b == null) {
      body = board.error != null
          ? ErrorState(error: board.error, onRetry: board.refetch, title: "Could not load today's board")
          : const SkeletonList(count: 2, lines: 2);
    } else {
      final unmarked = b.unmarked.length;
      body = TodayBoardGrid(
        board: b,
        onAttendance: () => context.push('/admin/attendance'),
        onApprovals: () => context.go('/admin/payments'),
        onLeaves: () => context.push('/admin/leave-approvals'),
        onDoubts: () => context.pushShared('doubts'),
        onInsights: () => context.push('/admin/attendance-insights'),
        unmarkedSub: unmarked == 0 ? 'All ${b.batches} batches marked' : b.unmarked.take(2).join(', ') + (unmarked > 2 ? ' +${unmarked - 2}' : ''),
      );
    }
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          CardHeader(
            title: 'Today',
            subtitle: 'Live board · tap a number to act on it',
            right: board.refreshing
                ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator.adaptive(strokeWidth: 2))
                : Icon(LucideIcons.radar, size: 18, color: c.mutedForeground),
          ),
          body,
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppButton(
                title: 'Attendance register',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: () => context.push('/admin/attendance'),
                icon: Icon(LucideIcons.clipboardCheck, size: 15, color: c.foreground),
              ),
              AppButton(
                title: 'Attendance insights',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: () => context.push('/admin/attendance-insights'),
                icon: Icon(LucideIcons.chartNoAxesColumn, size: 15, color: c.foreground),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The tiles (public so layout tests can pump it with fixed numbers).
class TodayBoardGrid extends StatelessWidget {
  final TodayBoard board;
  final VoidCallback onAttendance, onApprovals, onLeaves, onDoubts, onInsights;
  final String unmarkedSub;
  const TodayBoardGrid({
    super.key,
    required this.board,
    required this.onAttendance,
    required this.onApprovals,
    required this.onLeaves,
    required this.onDoubts,
    required this.onInsights,
    required this.unmarkedSub,
  });

  @override
  Widget build(BuildContext context) {
    final b = board;
    return StatGrid(
      gap: Spacing.sm,
      children: [
        StatTile(
          label: 'Absent today',
          value: b.absent,
          color: Palette.red[600],
          icon: Icon(LucideIcons.userX, size: 20, color: Palette.red[600]),
          onTap: onAttendance,
        ),
        StatTile(
          label: 'Late today',
          value: b.late,
          sub: b.lateMinutes > 0 ? formatLateMinutes(b.lateMinutes) : null,
          color: Palette.amber[600],
          icon: Icon(LucideIcons.clock, size: 20, color: Palette.amber[600]),
          onTap: onInsights,
        ),
        StatTile(
          label: 'Batches not marked',
          value: b.unmarked.length,
          sub: unmarkedSub,
          color: b.unmarked.isEmpty ? Palette.emerald[600] : Palette.orange[600],
          icon: Icon(LucideIcons.clipboardList, size: 20, color: b.unmarked.isEmpty ? Palette.emerald[600] : Palette.orange[600]),
          onTap: onAttendance,
        ),
        StatTile(
          label: 'Fee approvals',
          value: b.pendingApprovals,
          sub: 'UTR / screenshot to verify',
          color: Palette.blue[600],
          icon: Icon(LucideIcons.badgeCheck, size: 20, color: Palette.blue[600]),
          onTap: onApprovals,
        ),
        if (b.feesDue != null)
          StatTile(
            label: 'Fees due · ${monthNames[b.month - 1]}',
            value: b.feesDue!,
            sub: 'Students yet to pay',
            color: Palette.rose[600],
            icon: Icon(LucideIcons.wallet, size: 20, color: Palette.rose[600]),
            onTap: onApprovals,
          ),
        if (b.pendingLeaves != null)
          StatTile(
            label: 'Leave requests',
            value: b.pendingLeaves!,
            sub: 'Awaiting review',
            color: Palette.violet[600],
            icon: Icon(LucideIcons.calendarX, size: 20, color: Palette.violet[600]),
            onTap: onLeaves,
          ),
        if (b.openDoubts != null)
          StatTile(
            label: 'Unanswered doubts',
            value: b.openDoubts!,
            sub: 'No reply yet',
            color: Palette.teal[600],
            icon: Icon(LucideIcons.messageCircleQuestionMark, size: 20, color: Palette.teal[600]),
            onTap: onDoubts,
          ),
      ],
    );
  }
}
