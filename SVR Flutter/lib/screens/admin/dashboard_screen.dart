import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../components/timings/today_tuition_schedule_widget.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/payment_status.dart';
import '../../models/profile.dart';
import '../../models/tuition_timing.dart';
import '../../navigation/role_nav.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/today_board.dart';

class _Dashboard {
  final int students, tutors, batches, monthRevenue;
  final TuitionTiming? todayTiming;
  const _Dashboard({required this.students, required this.tutors, required this.batches, required this.monthRevenue, required this.todayTiming});

  factory _Dashboard.fromJson(Map<String, dynamic> j) => _Dashboard(
        students: (j['students'] as num?)?.toInt() ?? 0,
        tutors: (j['tutors'] as num?)?.toInt() ?? 0,
        batches: (j['batches'] as num?)?.toInt() ?? 0,
        monthRevenue: (j['monthRevenue'] as num?)?.toInt() ?? 0,
        todayTiming: j['todayTiming'] == null ? null : TuitionTiming.fromJson(Map<String, dynamic>.from(j['todayTiming'] as Map)),
      );

  Map<String, dynamic> toJson() => {'students': students, 'tutors': tutors, 'batches': batches, 'monthRevenue': monthRevenue, 'todayTiming': todayTiming?.toJson()};
}

Future<_Dashboard> _load() async {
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
    // `payments.status` is the `payment_status` enum (pending|paid|failed|refunded) — there is no legacy
    // 'confirmed' value to filter on, and sending one would fail the whole query with a 22P02. The
    // paid-like normalisation below runs on the fetched rows and is defensive only.
    // Same predicate the loop below applies, pushed to Postgres: the whole paid ledger (10k+ rows after a
    // few years) was downloaded on the admin's first screen to sum one month.
    supabase.from('payments').select('amount, month, year, paid_at, status').eq('status', 'paid').or('and(month.eq.$month,year.eq.$year),and(paid_at.gte.$monthStart,paid_at.lt.$nextMonthStart)'),
    supabase.from('tuition_timings').select().eq('date', getTodayIST()).isFilter('batch_id', null).maybeSingle(),
  ]);
  final payments = results[3] as List<Map<String, dynamic>>;
  var monthRevenue = 0;
  for (final p in payments) {
    if (!isPaidLikePaymentStatus(p['status'])) continue;
    final paidAt = p['paid_at'] as String?;
    final inMonth = (p['month'] == month && p['year'] == year) || (paidAt != null && paidAt.compareTo(monthStart) >= 0 && paidAt.compareTo(nextMonthStart) < 0);
    if (inMonth) monthRevenue += ((p['amount'] as num?) ?? 0).toInt();
  }
  final timing = results[4] as Map<String, dynamic>?;
  return _Dashboard(
    students: results[0] as int,
    tutors: results[1] as int,
    batches: results[2] as int,
    monthRevenue: monthRevenue,
    todayTiming: timing == null ? null : TuitionTiming.fromJson(timing),
  );
}

class AdminDashboardScreen extends HookConsumerWidget {
  const AdminDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final admin = roleTheme[UserRole.admin]!;
    final data = useAsyncData<_Dashboard>(
      _load,
      cacheKey: 'admin-dashboard',
      decode: (j) => _Dashboard.fromJson(Map<String, dynamic>.from(j as Map)),
      encode: (v) => v.toJson(),
    );
    final today = useTodayBoard();
    final d = data.data;

    final utilities = [
      (label: 'Analytics', icon: LucideIcons.chartColumn, onTap: () => context.push('/admin/analytics')),
      (label: 'Exports', icon: LucideIcons.fileSpreadsheet, onTap: () => context.push('/admin/sheets')),
      (label: 'Link Audit', icon: LucideIcons.link2, onTap: () => context.push('/admin/linking')),
    ];
    final coreActions = [
      (title: 'Tuition Timings', description: 'Morning & Evening schedule', icon: LucideIcons.clock, color: Palette.emerald[600]!, onTap: () => context.push('/admin/timings')),
      (title: 'Students', description: 'Admissions and profiles', icon: LucideIcons.users, color: Palette.blue[600]!, onTap: () => context.go('/admin/students')),
      (title: 'Tutors', description: 'Availability and records', icon: LucideIcons.userCog, color: Palette.teal[600]!, onTap: () => context.go('/admin/tutors')),
      (title: 'Batches', description: 'Timetable and roster', icon: LucideIcons.calendar, color: Palette.indigo[600]!, onTap: () => context.go('/admin/batches')),
      (title: 'Payments', description: 'Collections and dues', icon: LucideIcons.creditCard, color: Palette.amber[600]!, onTap: () => context.go('/admin/payments')),
      (title: 'Announcements', description: 'Notify batches and families', icon: LucideIcons.megaphone, color: Palette.rose[600]!, onTap: () => context.push('/admin/announcements')),
      (title: 'Monthly Register', description: 'Month grid, PDF and CSV', icon: LucideIcons.table, color: Palette.blue[600]!, onTap: () => context.push('/admin/attendance-register')),
      (title: 'Tutor Activity', description: 'Registers, grading, doubts', icon: LucideIcons.userCheck, color: Palette.violet[600]!, onTap: () => context.push('/admin/tutor-activity')),
    ];
    final amber = isDark ? Palette.amber[400]! : Palette.amber[700]!;

    Widget link(String label, VoidCallback onTap) => Semantics(
          link: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              margin: const EdgeInsets.only(top: Spacing.sm),
              child: Row(
                spacing: 6,
                children: [
                  AppText(label, variant: TextVariant.label, tone: TextTone.primary),
                  Icon(LucideIcons.arrowRight, size: 14, color: c.primary),
                ],
              ),
            ),
          ),
        );

    return AppScreen(
      refreshing: data.refreshing,
      onRefresh: () => Future.wait([data.refresh(), today.refresh()]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          FieldTrigger(
            semanticsLabel: 'Search students, parents, tutors and batches',
            onTap: () => context.push('/admin/search'),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
                const Expanded(child: AppText('Search students, parents, tutors, batches', tone: TextTone.muted, maxLines: 1)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(Spacing.xl),
            decoration: BoxDecoration(color: admin.primary, borderRadius: BorderRadius.circular(Radii.xxl)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: const Color.fromRGBO(255, 255, 255, 0.2), borderRadius: BorderRadius.circular(Radii.full)),
                  child: const AppText('ADMIN COMMAND CENTER', variant: TextVariant.small, tone: TextTone.inverse, style: TextStyle(letterSpacing: 1)),
                ),
                const AppText('SVR Tuition Admin', variant: TextVariant.title, tone: TextTone.inverse),
                const AppText('Monitor admissions, tutoring capacity, batch activity, and collections in one streamlined mobile view.', variant: TextVariant.caption, color: Color.fromRGBO(255, 255, 255, 0.85)),
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      for (final u in utilities)
                        Expanded(
                          child: Tap(
                            onTap: u.onTap,
                            scale: 1,
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                              decoration: BoxDecoration(
                                color: const Color.fromRGBO(255, 255, 255, 0.16),
                                border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.25)),
                                borderRadius: BorderRadius.circular(Radii.lg),
                              ),
                              child: Column(
                                spacing: 4,
                                children: [
                                  Icon(u.icon, size: 18, color: Palette.white),
                                  AppText(u.label, variant: TextVariant.small, tone: TextTone.inverse, maxLines: 2, textAlign: TextAlign.center),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (data.loading && d == null)
            const SkeletonList(count: 4)
          else if (data.error != null && d == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else if (d != null) ...[
            StatGrid(children: [
              StatTile(label: 'Students', value: d.students, sub: 'Active admissions', color: Palette.blue[600], icon: Icon(LucideIcons.users, size: 20, color: Palette.blue[600]), onTap: () => context.go('/admin/students')),
              StatTile(label: 'Tutors', value: d.tutors, sub: 'Teaching workforce', color: Palette.emerald[600], icon: Icon(LucideIcons.userCog, size: 20, color: Palette.emerald[600]), onTap: () => context.go('/admin/tutors')),
              StatTile(label: 'Batches', value: d.batches, sub: 'Running currently', color: Palette.indigo[600], icon: Icon(LucideIcons.calendar, size: 20, color: Palette.indigo[600]), onTap: () => context.go('/admin/batches')),
              StatTile(label: 'This Month', value: formatRupees(d.monthRevenue), sub: 'Collected revenue', color: Palette.amber[600], icon: Icon(LucideIcons.indianRupee, size: 20, color: Palette.amber[600]), onTap: () => context.go('/admin/payments')),
            ]),
            TodayCommandCenter(board: today),
            TodayTuitionScheduleWidget(timing: d.todayTiming, role: UserRole.admin, onManage: () => context.push('/admin/timings')),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CardHeader(title: 'Core Actions', subtitle: 'High-frequency workflows optimized for mobile speed.', right: Icon(LucideIcons.activity, size: 18, color: c.mutedForeground)),
                  StatGrid(
                    gap: Spacing.sm,
                    children: [
                      for (final a in coreActions)
                        Semantics(
                          button: true,
                          child: Tap(
                            onTap: a.onTap,
                            scale: 1,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 100),
                              padding: const EdgeInsets.all(Spacing.md),
                              decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 2,
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    margin: const EdgeInsets.only(bottom: 4),
                                    decoration: BoxDecoration(color: a.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                                    child: Center(child: Icon(a.icon, size: 20, color: a.color)),
                                  ),
                                  AppText(a.title, variant: TextVariant.label, maxLines: 2),
                                  AppText(a.description, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const CardHeader(title: 'Institution Snapshot'),
                  KeyValue(label: 'Students managed', value: '${d.students}'),
                  KeyValue(label: 'Tutors available', value: '${d.tutors}'),
                  KeyValue(label: 'Active batches', value: '${d.batches}'),
                  link('Open detailed analytics', () => context.push('/admin/analytics')),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const CardHeader(title: 'Collections Overview'),
                  Container(
                    padding: const EdgeInsets.all(Spacing.lg),
                    decoration: BoxDecoration(
                      color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
                      border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.4) : Palette.amber[200]!),
                      borderRadius: BorderRadius.circular(Radii.lg),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        AppText('MONTH TO DATE', variant: TextVariant.small, color: amber, style: const TextStyle(letterSpacing: 1)),
                        AppText(formatRupees(d.monthRevenue), variant: TextVariant.display, color: amber),
                        const AppText('Based on payments marked as paid in the current month.', variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  ),
                  link('Review payment records', () => context.go('/admin/payments')),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
