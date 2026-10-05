import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgresChangeEvent, PostgresChangePayload, RealtimeChannel;

import '../../auth/admin_scope.dart';
import '../../components/timings/today_tuition_schedule_widget.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/date_utils.dart';
import '../../lib/payment_status.dart';
import '../../models/profile.dart';
import '../../models/tuition_timing.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'analytics_screen.dart' show AdminOverview, AdminRisk, AttendanceCounts, adminRiskCacheKey, fetchAdminOverview, loadAdminRisk;
import 'overview/absentees_sheet.dart';
import 'overview/student_contact_sheet.dart' show openAdminPath;

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class _Dashboard {
  final AdminOverview overview;
  final TuitionTiming? todayTiming;
  const _Dashboard({required this.overview, required this.todayTiming});

  factory _Dashboard.fromJson(Map<String, dynamic> j) => _Dashboard(
        overview: AdminOverview.fromJson((j['overview'] as Map?) ?? const {}),
        todayTiming: j['todayTiming'] == null ? null : TuitionTiming.fromJson(Map<String, dynamic>.from(j['todayTiming'] as Map)),
      );

  Map<String, dynamic> toJson() => {'overview': overview.toJson(), 'todayTiming': todayTiming?.toJson()};
}

/// Pre-RPC path (admin_overview not deployed): the original count / revenue queries. Pending dues, parents and
/// today's attendance stay null, so those tiles hide instead of downloading ledgers to sum them.
Future<AdminOverview> _legacyOverview() async {
  final parts = getISTDateParts(DateTime.now());
  final year = parts.year, month = parts.month;
  final monthStart = '${getStartOfMonthIST()}T00:00:00+05:30';
  final nextY = month == 12 ? year + 1 : year;
  final nextM = month == 12 ? 1 : month + 1;
  final nextMonthStart = '$nextY-${nextM.toString().padLeft(2, '0')}-01T00:00:00+05:30';
  final results = await Future.wait<Object?>([
    // "Active admissions": deactivated students are excluded here, exactly as Analytics separates them.
    supabase.from('profiles').count().eq('role', 'student').eq('is_active', true),
    supabase.from('profiles').count().eq('role', 'tutor').eq('is_active', true),
    supabase.from('batches').count().eq('is_active', true),
    // `payments.status` is the `payment_status` enum (pending|paid|failed|refunded); the paid-like check below is
    // defensive only. Same month predicate as admin_overview(), pushed to Postgres.
    supabase.from('payments').select('amount, month, year, paid_at, created_at, status').eq('status', 'paid').or('and(month.eq.$month,year.eq.$year),and(paid_at.gte.$monthStart,paid_at.lt.$nextMonthStart)'),
  ], eagerError: true);
  var monthRevenue = 0;
  for (final p in results[3] as List<Map<String, dynamic>>) {
    if (!isPaidLikePaymentStatus(p['status'])) continue;
    final paidAt = p['paid_at'] as String?;
    final inMonth = (p['month'] == month && p['year'] == year) || (paidAt != null && paidAt.compareTo(monthStart) >= 0 && paidAt.compareTo(nextMonthStart) < 0);
    if (inMonth) monthRevenue += ((p['amount'] as num?) ?? 0).toInt();
  }
  return AdminOverview(studentsActive: results[0] as int, tutorsActive: results[1] as int, batchesActive: results[2] as int, monthRevenue: monthRevenue);
}

Future<_Dashboard> _load() async {
  // admin_overview() + today's centre timing in one parallel round (was five requests).
  final r = await Future.wait<Object?>([
    fetchAdminOverview(),
    supabase.from('tuition_timings').select().eq('date', getTodayIST()).isFilter('batch_id', null).maybeSingle(),
  ], eagerError: true);
  final timing = r[1] as Map<String, dynamic>?;
  return _Dashboard(overview: (r[0] as AdminOverview?) ?? await _legacyOverview(), todayTiming: timing == null ? null : TuitionTiming.fromJson(timing));
}

class AdminDashboardScreen extends HookConsumerWidget {
  const AdminDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ref.watch(adminScopeProvider);
    final data = useAsyncData<_Dashboard>(
      _load,
      cacheKey: 'admin-dashboard-v2',
      decode: (j) => _Dashboard.fromJson(Map<String, dynamic>.from(j as Map)),
      encode: (v) => v.toJson(),
    );
    final canRisk = adminCanOpen(scope, '/admin/analytics');
    // The churn scan is heavy: load once per mount (and on pull), never on every refocus. Same cache key as
    // Analytics, so opening the radar afterwards paints instantly.
    final risk = useAsyncData<AdminRisk>(loadAdminRisk, cacheKey: adminRiskCacheKey, decode: AdminRisk.fromJson, encode: (v) => v.toJson(), enabled: canRisk, refetchOnFocus: false);
    final d = data.data;

    // Live pending tile: only while mounted, only when the RPC supplies the pending numbers. Every payments
    // insert/update counts (pending → paid must shrink the tile too); the debounce collapses bursts.
    final livePending = d?.overview.pendingCount != null && adminCanOpen(scope, '/admin/payments');
    final setData = data.setData;
    useEffect(() {
      if (!livePending) return null;
      var alive = true;
      Timer? debounce;
      RealtimeChannel? channel;
      void onChange(PostgresChangePayload _) {
        // A bulk import fires one event per row: collapse the burst into one RPC.
        debounce?.cancel();
        debounce = Timer(const Duration(seconds: 2), () async {
          try {
            final o = await fetchAdminOverview();
            // The whole overview: an approval moves month revenue as well as pending dues.
            if (alive && o != null) setData((prev) => prev == null ? null : _Dashboard(overview: o, todayTiming: prev.todayTiming));
          } catch (_) {
            // Offline / transient: the next refocus refetch catches up.
          }
        });
      }

      try {
        channel = supabase.channel('admin-dashboard-pending').onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'payments', callback: onChange).subscribe();
      } catch (_) {
        // Realtime unavailable: the tile still refreshes on focus and pull.
      }
      return () {
        alive = false;
        debounce?.cancel();
        final ch = channel;
        if (ch != null) supabase.removeChannel(ch).ignore();
      };
    }, [livePending]);

    void open(String path) => openAdminPath(context, path);

    return AppScreen(
      refreshing: data.refreshing,
      onRefresh: () {
        if (canRisk) risk.refetch();
        return data.refresh();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          if (adminCanOpen(scope, '/admin/search')) AdminSearchField(onTap: () => context.push('/admin/search')),
          if (data.loading && d == null)
            const _BentoSkeleton()
          else if (data.error != null && d == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else if (d != null)
            AdminDashboardBento(
              overview: d.overview,
              scope: scope,
              risk: canRisk ? risk.data : null,
              riskLoading: canRisk && risk.loading && risk.data == null,
              onOpen: open,
              onAttendance: () => showAbsenteesSheet(context),
              schedule: TodayTuitionScheduleWidget(
                timing: d.todayTiming,
                role: UserRole.admin,
                onManage: adminCanOpen(scope, '/admin/timings') ? () => context.push('/admin/timings') : null,
              ),
            ),
        ],
      ),
    );
  }
}

class _BentoSkeleton extends StatelessWidget {
  const _BentoSkeleton();

  @override
  Widget build(BuildContext context) => const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [Skeleton(height: 112, radius: Radii.xl), SkeletonCard(lines: 2), SkeletonCard(lines: 3)],
      );
}

/// Bento columns for the available width: 1 on 320 dp phones, 2 on phones / phone landscape, 4 from 700 dp.
int bentoColumns(double width, {required bool isSmall}) => isSmall || width < 300 ? 1 : width >= 700 ? 4 : 2;

/// Width of a [span]-column cell (span clamped to [cols]); a hair under exact so float error never wraps a row.
double bentoCellWidth(double width, int cols, int span, double gap) {
  final s = span.clamp(1, cols);
  final unit = (width - gap * (cols - 1)) / cols;
  return unit * s + gap * (s - 1) - 0.01;
}

typedef QuickAction = ({String path, String label, IconData icon, Color color});

final List<QuickAction> adminQuickActions = [
  (path: '/admin/admissions', label: 'Admissions', icon: LucideIcons.userPlus, color: Palette.indigo[600]!),
  (path: '/admin/ask', label: 'Ask Your Data', icon: LucideIcons.sparkles, color: Palette.violet[600]!),
  (path: '/admin/reconcile', label: 'Bank Reconcile', icon: LucideIcons.landmark, color: Palette.emerald[600]!),
  (path: '/admin/messaging', label: 'Messaging Hub', icon: LucideIcons.send, color: Palette.blue[600]!),
  (path: '/admin/approvals', label: 'Approvals', icon: LucideIcons.badgeCheck, color: Palette.amber[600]!),
  (path: '/admin/payroll', label: 'Tutor Payroll', icon: LucideIcons.wallet, color: Palette.teal[600]!),
  (path: '/admin/timetable', label: 'Timetable', icon: LucideIcons.calendarRange, color: Palette.cyan[600]!),
  (path: '/admin/growth', label: 'Growth', icon: LucideIcons.trendingUp, color: Palette.green[600]!),
  (path: '/admin/fee-plans', label: 'Fee Plans', icon: LucideIcons.receiptIndianRupee, color: Palette.emerald[600]!),
  (path: '/admin/ai-paper', label: 'AI Paper', icon: LucideIcons.fileText, color: Palette.violet[600]!),
  (path: '/admin/syllabus', label: 'Syllabus', icon: LucideIcons.listTodo, color: Palette.indigo[600]!),
  (path: '/admin/marketing', label: 'Marketing', icon: LucideIcons.megaphone, color: Palette.orange[600]!),
  (path: '/admin/id-cards', label: 'ID Cards', icon: LucideIcons.idCard, color: Palette.slate[600]!),
  (path: '/admin/rewards', label: 'Rewards', icon: LucideIcons.gift, color: Palette.rose[600]!),
  (path: '/admin/audit', label: 'Audit Log', icon: LucideIcons.scrollText, color: Palette.slate[600]!),
  (path: '/admin/security', label: 'Security', icon: LucideIcons.lock, color: Palette.violet[600]!),
  (path: '/admin/search', label: 'Search', icon: LucideIcons.search, color: Palette.blue[600]!),
  (path: '/admin/finance', label: 'Finance', icon: LucideIcons.wallet, color: Palette.emerald[600]!),
  (path: '/admin/tutor-activity', label: 'Tutor Scorecard', icon: LucideIcons.gauge, color: Palette.teal[600]!),
  (path: '/admin/activity', label: 'Activity Log', icon: LucideIcons.history, color: Palette.slate[600]!),
  (path: '/admin/import', label: 'Import Students', icon: LucideIcons.fileUp, color: Palette.cyan[600]!),
  (path: '/admin/capacity', label: 'Batch Capacity', icon: LucideIcons.grid3x3, color: Palette.indigo[600]!),
  (path: '/admin/report-cards', label: 'Report Cards', icon: LucideIcons.fileChartColumn, color: Palette.rose[600]!),
  (path: '/admin/access', label: 'Admin Access', icon: LucideIcons.shieldCheck, color: Palette.violet[600]!),
  (path: '/admin/timings', label: 'Tuition Timings', icon: LucideIcons.clock, color: Palette.emerald[600]!),
  (path: '/admin/analytics', label: 'Analytics', icon: LucideIcons.chartColumn, color: Palette.blue[600]!),
  (path: '/admin/sheets', label: 'Exports', icon: LucideIcons.fileSpreadsheet, color: Palette.amber[600]!),
  (path: '/admin/linking', label: 'Link Audit', icon: LucideIcons.link2, color: Palette.teal[600]!),
  (path: '/admin/health', label: 'System Health', icon: LucideIcons.activity, color: Palette.rose[600]!),
];

/// Tap-to-search field: the real input lives on /admin/search.
class AdminSearchField extends ConsumerWidget {
  final VoidCallback onTap;
  const AdminSearchField({super.key, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Semantics(
      button: true,
      label: 'Search students, tutors, parents and batches',
      excludeSemantics: true,
      child: Tap(
        onTap: onTap,
        scale: 0.99,
        child: Container(
          constraints: const BoxConstraints(minHeight: kTouchTarget),
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          decoration: BoxDecoration(color: c.input, border: Border.all(color: c.inputBorder), borderRadius: BorderRadius.circular(Radii.lg)),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
              const Expanded(child: AppText('Search students, tutors, parents...', tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bento body: hero money tiles, today's attendance, people counts, churn alert, quick actions, schedule.
/// Every tile that links into another /admin area is omitted when the admin's scope cannot open it.
class AdminDashboardBento extends StatelessWidget {
  final AdminOverview overview;
  final Set<AdminSection>? scope;
  final AdminRisk? risk;
  final bool riskLoading;
  final Widget? schedule;
  final void Function(String path) onOpen;
  /// Today's attendance card tap (absentees sheet); null keeps the card static.
  final VoidCallback? onAttendance;
  const AdminDashboardBento({super.key, required this.overview, required this.scope, required this.onOpen, this.risk, this.riskLoading = false, this.schedule, this.onAttendance});

  @override
  Widget build(BuildContext context) {
    final o = overview;
    bool can(String p) => adminCanOpen(scope, p);
    final people = <PeopleCount>[
      if (can('/admin/students')) (label: 'Students', value: o.studentsActive, icon: LucideIcons.users, color: Palette.blue[600]!, path: '/admin/students'),
      if (can('/admin/tutors')) (label: 'Tutors', value: o.tutorsActive, icon: LucideIcons.userCog, color: Palette.teal[600]!, path: '/admin/tutors'),
      if (o.parentsTotal != null && can('/admin/parents')) (label: 'Parents', value: o.parentsTotal!, icon: LucideIcons.userRound, color: Palette.violet[600]!, path: '/admin/parents'),
      if (can('/admin/batches')) (label: 'Batches', value: o.batchesActive, icon: LucideIcons.calendar, color: Palette.indigo[600]!, path: '/admin/batches'),
    ];
    final actions = [for (final a in adminQuickActions) if (can(a.path)) a];
    final cells = <(int, Widget)>[
      if (can('/admin/finance'))
        (1, DashboardHeroTile(label: 'Month revenue', value: formatRupees(o.monthRevenue), sub: 'Collected this month', icon: LucideIcons.indianRupee, color: Palette.emerald[600]!, onTap: () => onOpen('/admin/finance'))),
      if (o.pendingCount != null && can('/admin/payments'))
        (1, DashboardHeroTile(label: 'Pending dues', value: formatRupees(o.pendingAmount ?? 0), sub: '${o.pendingCount} payment${o.pendingCount == 1 ? '' : 's'} pending', icon: LucideIcons.hourglass, color: Palette.amber[600]!, onTap: () => onOpen('/admin/payments'))),
      if (o.attendance != null) (2, AttendanceTodayCard(counts: o.attendance!, onTap: o.attendance!.total > 0 ? onAttendance : null)),
      if (people.isNotEmpty) (2, PeopleCountsCard(items: people, onOpen: onOpen)),
      if (can('/admin/analytics')) (2, AtRiskCard(risk: risk, loading: riskLoading, onTap: () => onOpen('/admin/analytics'))),
      if (actions.isNotEmpty) (4, QuickActionsCard(actions: actions, onOpen: onOpen)),
      if (schedule != null) (4, schedule!),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        const gap = Spacing.md;
        final cols = bentoColumns(box.maxWidth, isSmall: layoutOf(context).isSmall);
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final (span, child) in cells) SizedBox(width: bentoCellWidth(box.maxWidth, cols, span, gap), child: child)],
        );
      },
    );
  }
}

class _Panel extends ConsumerWidget {
  final Widget child;
  final Color? tint;
  final VoidCallback? onTap;
  final String? semanticsLabel;
  const _Panel({required this.child, this.tint, this.onTap, this.semanticsLabel});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final box = Container(
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(
        color: tint == null ? c.card : Color.alphaBlend(tint!.withValues(alpha: isDark ? 0.16 : 0.08), c.card),
        border: Border.all(color: tint == null ? c.cardBorder : tint!.withValues(alpha: isDark ? 0.45 : 0.3)),
        borderRadius: BorderRadius.circular(Radii.xl),
      ),
      child: child,
    );
    if (onTap == null) return box;
    return Semantics(button: true, label: semanticsLabel, child: Tap(onTap: onTap, scale: 0.98, child: box));
  }
}

class DashboardHeroTile extends ConsumerWidget {
  final String label, value, sub;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  const DashboardHeroTile({super.key, required this.label, required this.value, required this.sub, required this.icon, required this.color, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final ink = isDark ? Color.lerp(color, Palette.white, 0.35)! : color;
    return _Panel(
      tint: color,
      onTap: onTap,
      semanticsLabel: '$label $value, $sub',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.xs,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(Radii.sm)),
                child: Icon(icon, size: 18, color: ink),
              ),
              Expanded(child: AppText(label, variant: TextVariant.label, color: ink, maxLines: 2)),
            ],
          ),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText(value, variant: TextVariant.title, maxLines: 1, style: _tabular)),
          AppText(sub, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2, style: _tabular),
        ],
      ),
    );
  }
}

/// Today's attendance marks as one stacked bar (present / late / absent) plus legend.
class AttendanceTodayCard extends ConsumerWidget {
  final AttendanceCounts counts;
  /// Opens today's absentees (call / WhatsApp parents).
  final VoidCallback? onTap;
  const AttendanceTodayCard({super.key, required this.counts, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final a = counts;
    final rate = a.total == 0 ? 0 : (a.present / a.total * 100).round();
    final parts = [(label: 'Present', n: a.present, color: Palette.green[500]!), (label: 'Late', n: a.late, color: Palette.amber[500]!), (label: 'Absent', n: a.absent, color: Palette.rose[500]!)];
    return _Panel(
      onTap: onTap,
      semanticsLabel: "Today's attendance: $rate% present, ${a.absent} absent. Open absentees",
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.clipboardCheck, size: 18, color: c.mutedForeground),
              const Expanded(child: AppText("Today's attendance", variant: TextVariant.label, maxLines: 1)),
              if (a.total > 0) AppText('$rate% present', variant: TextVariant.label, color: rate >= 80 ? Palette.green[600] : rate >= 60 ? Palette.amber[600] : Palette.rose[600], style: _tabular),
              if (onTap != null) Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
            ],
          ),
          if (a.total == 0)
            const AppText('No attendance marked yet today.', variant: TextVariant.small, tone: TextTone.muted)
          else ...[
            RepaintBoundary(
              child: Container(
                height: 10,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(5)),
                child: Row(children: [for (final p in parts) if (p.n > 0) Expanded(flex: p.n, child: ColoredBox(color: p.color))]),
              ),
            ),
            Wrap(
              spacing: Spacing.md,
              runSpacing: Spacing.xs,
              children: [
                for (final p in parts)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: p.color, shape: BoxShape.circle)),
                      AppText('${p.label} ${p.n}', variant: TextVariant.small, tone: TextTone.muted, style: _tabular),
                    ],
                  ),
              ],
            ),
            if (onTap != null && a.absent > 0)
              AppText('Tap to call or WhatsApp the parents of ${a.absent} absent student${a.absent == 1 ? '' : 's'}', variant: TextVariant.small, color: Palette.rose[600], maxLines: 2),
          ],
        ],
      ),
    );
  }
}

typedef PeopleCount = ({String label, int value, IconData icon, Color color, String path});

class PeopleCountsCard extends ConsumerWidget {
  final List<PeopleCount> items;
  final void Function(String path) onOpen;
  const PeopleCountsCard({super.key, required this.items, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return _Panel(
      child: LayoutBuilder(
        builder: (context, box) {
          const gap = Spacing.sm;
          final cols = box.maxWidth >= 420 ? items.length.clamp(1, 4) : items.length.clamp(1, 2);
          final w = (box.maxWidth - gap * (cols - 1)) / cols - 0.01;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final p in items)
                SizedBox(
                  width: w,
                  child: Semantics(
                    button: true,
                    label: '${p.value} active ${p.label.toLowerCase()}',
                    excludeSemantics: true,
                    child: Tap(
                      onTap: () => onOpen(p.path),
                      scale: 0.97,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: kTouchTarget),
                        padding: const EdgeInsets.all(Spacing.sm),
                        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
                        child: Row(
                          spacing: Spacing.sm,
                          children: [
                            Icon(p.icon, size: 18, color: p.color),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText('${p.value}', variant: TextVariant.heading, maxLines: 1, style: _tabular)),
                                  AppText(p.label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Churn alert: flagged count + the three highest-risk names, tap through to the Analytics radar.
class AtRiskCard extends ConsumerWidget {
  final AdminRisk? risk;
  final bool loading;
  final VoidCallback onTap;
  const AtRiskCard({super.key, required this.risk, required this.loading, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final r = risk;
    final n = r?.risks.length ?? 0;
    final color = n == 0 ? Palette.emerald[600]! : Palette.rose[600]!;
    final top = r == null ? const <String>[] : [for (final s in r.risks.take(3)) r.names[s.studentId] ?? 'Student'];
    return _Panel(
      tint: r == null ? null : color,
      onTap: onTap,
      semanticsLabel: n == 0 ? 'At-risk students: none. Open analytics' : '$n at-risk students. Open analytics',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.xs,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(n == 0 && r != null ? LucideIcons.shieldCheck : LucideIcons.shieldAlert, size: 18, color: r == null ? c.mutedForeground : color),
              const Expanded(child: AppText('At-risk students', variant: TextVariant.label, maxLines: 1)),
              if (r != null) AppText('$n', variant: TextVariant.heading, color: color, style: _tabular),
              Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
            ],
          ),
          if (loading)
            const Column(spacing: Spacing.xs, children: [Skeleton(widthFactor: 0.7, height: 12), Skeleton(widthFactor: 0.5, height: 12)])
          else if (r == null)
            const AppText('Risk scan unavailable right now. Pull to refresh.', variant: TextVariant.small, tone: TextTone.muted)
          else if (n == 0)
            const AppText('No students show warning signs.', variant: TextVariant.small, tone: TextTone.muted)
          else ...[
            for (final name in top) AppText(name, variant: TextVariant.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (n > 3) AppText('+${n - 3} more on the risk radar', variant: TextVariant.small, tone: TextTone.muted, style: _tabular),
          ],
        ],
      ),
    );
  }
}

class QuickActionsCard extends ConsumerWidget {
  final List<QuickAction> actions;
  final void Function(String path) onOpen;
  const QuickActionsCard({super.key, required this.actions, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          const AppText('Quick actions', variant: TextVariant.label),
          LayoutBuilder(
            builder: (context, box) {
              const gap = Spacing.sm;
              final cols = ((box.maxWidth + gap) / (104 + gap)).floor().clamp(2, 6);
              final w = (box.maxWidth - gap * (cols - 1)) / cols - 0.01;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final a in actions)
                    SizedBox(
                      width: w,
                      child: Semantics(
                        button: true,
                        label: a.label,
                        excludeSemantics: true,
                        child: Tap(
                          onTap: () => onOpen(a.path),
                          scale: 0.96,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 84),
                            padding: const EdgeInsets.symmetric(horizontal: Spacing.xs, vertical: Spacing.sm),
                            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: 6,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(color: a.color.withValues(alpha: isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(Radii.sm)),
                                  child: Icon(a.icon, size: 18, color: isDark ? Color.lerp(a.color, Palette.white, 0.35) : a.color),
                                ),
                                AppText(a.label, variant: TextVariant.small, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
