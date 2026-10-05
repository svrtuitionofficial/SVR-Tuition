import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption, PostgrestException;

import '../../auth/admin_scope.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/churn_risk.dart';
import '../../lib/confirm.dart';
import '../../lib/csv_export.dart';
import '../../lib/date_utils.dart' show formatRupees, getTodayIST;
import '../../lib/monitoring.dart';
import '../../models/analytics_daily.dart';
import '../../navigation/router.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'overview/student_contact_sheet.dart';
import 'overview/trend_chart.dart';

class _Stats {
  final int totalStudents, activeStudents, totalTutors, activeTutors, totalBatches, activeBatches, pendingPayments, totalPendingAmount, recentEnrollments, recentHomework, recentMessages;
  final double todayAttendanceRate;
  const _Stats({
    required this.totalStudents,
    required this.activeStudents,
    required this.totalTutors,
    required this.activeTutors,
    required this.totalBatches,
    required this.activeBatches,
    required this.pendingPayments,
    required this.totalPendingAmount,
    required this.todayAttendanceRate,
    required this.recentEnrollments,
    required this.recentHomework,
    required this.recentMessages,
  });

  factory _Stats.fromJson(Map m) => _Stats(
    totalStudents: (m['totalStudents'] as num?)?.toInt() ?? 0,
    activeStudents: (m['activeStudents'] as num?)?.toInt() ?? 0,
    totalTutors: (m['totalTutors'] as num?)?.toInt() ?? 0,
    activeTutors: (m['activeTutors'] as num?)?.toInt() ?? 0,
    totalBatches: (m['totalBatches'] as num?)?.toInt() ?? 0,
    activeBatches: (m['activeBatches'] as num?)?.toInt() ?? 0,
    pendingPayments: (m['pendingPayments'] as num?)?.toInt() ?? 0,
    totalPendingAmount: (m['totalPendingAmount'] as num?)?.toInt() ?? 0,
    todayAttendanceRate: (m['todayAttendanceRate'] as num?)?.toDouble() ?? 0,
    recentEnrollments: (m['recentEnrollments'] as num?)?.toInt() ?? 0,
    recentHomework: (m['recentHomework'] as num?)?.toInt() ?? 0,
    recentMessages: (m['recentMessages'] as num?)?.toInt() ?? 0,
  );
  Map<String, dynamic> toJson() => {
    'totalStudents': totalStudents,
    'activeStudents': activeStudents,
    'totalTutors': totalTutors,
    'activeTutors': activeTutors,
    'totalBatches': totalBatches,
    'activeBatches': activeBatches,
    'pendingPayments': pendingPayments,
    'totalPendingAmount': totalPendingAmount,
    'todayAttendanceRate': todayAttendanceRate,
    'recentEnrollments': recentEnrollments,
    'recentHomework': recentHomework,
    'recentMessages': recentMessages,
  };
}

class _Data {
  final _Stats stats;
  final List<AnalyticsDaily> analytics;
  const _Data({required this.stats, required this.analytics});
  factory _Data.fromJson(Object? j) {
    final m = j as Map;
    return _Data(stats: _Stats.fromJson(m['stats'] as Map), analytics: ((m['analytics'] as List?) ?? const []).map((e) => AnalyticsDaily.fromJson(Map<String, dynamic>.from(e as Map))).toList());
  }
  Map<String, dynamic> toJson() => {'stats': stats.toJson(), 'analytics': analytics.map((a) => a.toJson()).toList()};
}

/// Churn-risk scan plus display names. Shared by Analytics (full radar) and the dashboard alert card under the
/// same cache key, so whichever screen loads first warms the other.
class AdminRisk {
  final List<StudentRisk> risks;
  final Map<String, String> names;
  const AdminRisk({required this.risks, required this.names});
  factory AdminRisk.fromJson(Object? j) {
    final m = j as Map;
    return AdminRisk(
      risks: ((m['risks'] as List?) ?? const []).map((r) {
        final rm = r as Map;
        return StudentRisk(
          studentId: (rm['studentId'] ?? '').toString(),
          flags: ((rm['flags'] as List?) ?? const []).map((f) => RiskFlag.values.firstWhere((v) => v.name == f, orElse: () => RiskFlag.attendance)).toList(),
          reasons: ((rm['reasons'] as List?) ?? const []).map((s) => s.toString()).toList(),
        );
      }).toList(),
      names: Map<String, String>.from((m['names'] as Map?) ?? const {}),
    );
  }
  Map<String, dynamic> toJson() => {
    'risks': risks.map((r) => {'studentId': r.studentId, 'flags': r.flags.map((f) => f.name).toList(), 'reasons': r.reasons}).toList(),
    'names': names,
  };
}

const adminRiskCacheKey = 'admin-churn-risk';

typedef AttendanceCounts = ({int total, int present, int late, int absent});

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
int? _intOrNull(Object? v) => v == null ? null : _int(v);

/// Headline numbers from public.admin_overview() (SVR-TUITION 20261003_admin_overview.sql), JSON keys exactly as
/// the RPC returns them so the cached copy decodes with the same factory. Fields the pre-RPC fallback cannot
/// fill cheaply are null (their tiles hide).
class AdminOverview {
  final int studentsTotal, studentsActive, tutorsTotal, tutorsActive, batchesTotal, batchesActive, monthRevenue, enrollments7d, homework7d;
  final int? parentsTotal, pendingCount, pendingAmount;
  final AttendanceCounts? attendance;
  const AdminOverview({
    this.studentsTotal = 0,
    this.studentsActive = 0,
    this.tutorsTotal = 0,
    this.tutorsActive = 0,
    this.batchesTotal = 0,
    this.batchesActive = 0,
    this.monthRevenue = 0,
    this.enrollments7d = 0,
    this.homework7d = 0,
    this.parentsTotal,
    this.pendingCount,
    this.pendingAmount,
    this.attendance,
  });

  factory AdminOverview.fromJson(Map j) {
    final a = j['attendance_today'];
    return AdminOverview(
      studentsTotal: _int(j['students_total']),
      studentsActive: _int(j['students_active']),
      tutorsTotal: _int(j['tutors_total']),
      tutorsActive: _int(j['tutors_active']),
      batchesTotal: _int(j['batches_total']),
      batchesActive: _int(j['batches_active']),
      monthRevenue: _int(j['month_revenue']),
      enrollments7d: _int(j['enrollments_7d']),
      homework7d: _int(j['homework_7d']),
      parentsTotal: _intOrNull(j['parents_total']),
      pendingCount: _intOrNull(j['pending_count']),
      pendingAmount: _intOrNull(j['pending_amount']),
      attendance: a is Map ? (total: _int(a['total']), present: _int(a['present']), late: _int(a['late']), absent: _int(a['absent'])) : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'students_total': studentsTotal,
    'students_active': studentsActive,
    'tutors_total': tutorsTotal,
    'tutors_active': tutorsActive,
    'batches_total': batchesTotal,
    'batches_active': batchesActive,
    'month_revenue': monthRevenue,
    'enrollments_7d': enrollments7d,
    'homework_7d': homework7d,
    'parents_total': parentsTotal,
    'pending_count': pendingCount,
    'pending_amount': pendingAmount,
    'attendance_today': attendance == null ? null : {'total': attendance!.total, 'present': attendance!.present, 'late': attendance!.late, 'absent': attendance!.absent},
  };

  AdminOverview withPending(int? count, int? amount) => AdminOverview(
    studentsTotal: studentsTotal,
    studentsActive: studentsActive,
    tutorsTotal: tutorsTotal,
    tutorsActive: tutorsActive,
    batchesTotal: batchesTotal,
    batchesActive: batchesActive,
    monthRevenue: monthRevenue,
    enrollments7d: enrollments7d,
    homework7d: homework7d,
    parentsTotal: parentsTotal,
    pendingCount: count,
    pendingAmount: amount,
    attendance: attendance,
  );

  /// Present share of today's marks, 0-100. Late is not present (the analytics rate has always counted it so).
  double get attendanceRate {
    final a = attendance;
    return a == null || a.total == 0 ? 0 : a.present / a.total * 100;
  }
}

/// Missing function / not-yet-deployed schema: fall back to the per-table queries.
const _missingRpc = {'PGRST202', '42883', '42P01', 'PGRST205', '42703', 'PGRST204'};
bool isMissingRpc(Object e) => e is PostgrestException && _missingRpc.contains(e.code);

// ponytail: remembered per process so a missing RPC costs one failed round trip, not one per refresh; an app
// restart picks up a migration applied mid-session.
bool _overviewMissing = false;

/// One round trip for every headline number; null when admin_overview() is not deployed yet.
Future<AdminOverview?> fetchAdminOverview() async {
  if (_overviewMissing) return null;
  try {
    final r = await supabase.rpc('admin_overview');
    return r is Map ? AdminOverview.fromJson(r) : null;
  } catch (e) {
    if (!isMissingRpc(e)) rethrow;
    _overviewMissing = true;
    return null;
  }
}

class _Export {
  final ExportType type;
  final String label;
  final Color color;
  const _Export(this.type, this.label, this.color);
}

final _exports = <_Export>[
  _Export(ExportType.students, 'Students', Palette.cyan[600]!),
  _Export(ExportType.tutors, 'Tutors', Palette.emerald[600]!),
  _Export(ExportType.attendance, 'Attendance', Palette.green[600]!),
  _Export(ExportType.payments, 'Payments', Palette.amber[600]!),
  _Export(ExportType.marks, 'Results', Palette.indigo[600]!),
  _Export(ExportType.analytics, 'Analytics', Palette.blue[600]!),
];

Color _rateColor(double r) => r >= 80
    ? Palette.green[600]!
    : r >= 60
    ? Palette.amber[500]!
    : Palette.red[500]!;
int _pct(int a, int b) => b > 0 ? (a / b * 100).round() : 0;

/// Pre-RPC path (admin_overview not deployed): the original parallel count / ledger queries.
Future<AdminOverview> _overviewFallback(String weekAgo) async {
  // All independent: one parallel round. eagerError keeps the first failure's own type (a network error still
  // reaches useAsyncData's offline fallback).
  final r = await Future.wait<Object>([
    Future.wait<int>([
      supabase.from('profiles').count(CountOption.exact).eq('role', 'student'),
      supabase.from('profiles').count(CountOption.exact).eq('role', 'student').eq('is_active', true),
      supabase.from('profiles').count(CountOption.exact).eq('role', 'tutor'),
      supabase.from('profiles').count(CountOption.exact).eq('role', 'tutor').eq('is_active', true),
      supabase.from('batches').count(CountOption.exact),
      supabase.from('batches').count(CountOption.exact).eq('is_active', true),
    ]),
    supabase.from('payments').select('amount').eq('status', 'pending'),
    supabase.from('attendance').select('status').eq('date', getTodayIST()),
    Future.wait<int>([supabase.from('enrollments').count(CountOption.exact).gte('enrolled_at', weekAgo), supabase.from('homework_submissions').count(CountOption.exact).gte('submitted_at', weekAgo)]),
  ], eagerError: true);
  final counts = r[0] as List<int>;
  final pend = r[1] as List<Map<String, dynamic>>;
  final att = r[2] as List<Map<String, dynamic>>;
  final recent = r[3] as List<int>;
  int status(String s) => att.where((a) => a['status'] == s).length;
  return AdminOverview(
    studentsTotal: counts[0],
    studentsActive: counts[1],
    tutorsTotal: counts[2],
    tutorsActive: counts[3],
    batchesTotal: counts[4],
    batchesActive: counts[5],
    pendingCount: pend.length,
    pendingAmount: pend.fold<int>(0, (s, p) => s + ((p['amount'] as num?)?.toInt() ?? 0)),
    attendance: (total: att.length, present: status('present'), late: status('late'), absent: status('absent')),
    enrollments7d: recent[0],
    homework7d: recent[1],
  );
}

Future<_Data> _loadAnalytics() async {
  final weekAgo = DateTime.now().toUtc().subtract(const Duration(days: 7)).toIso8601String();
  // admin_overview() and the trend snapshot in parallel: two requests instead of eleven (and no pending ledger
  // or attendance rows downloaded just to be summed on the device).
  final r = await Future.wait<Object?>([
    fetchAdminOverview(),
    supabase.from('analytics_daily').select('date, active_students, attendance_rate, payments_collected, new_enrollments, messages_sent').order('date', ascending: false).limit(30),
  ], eagerError: true);
  final trend = r[1] as List<Map<String, dynamic>>;
  final o = (r[0] as AdminOverview?) ?? await _overviewFallback(weekAgo);
  // Counting `messages` directly runs under a policy that only exposes the admin's own messages, so the
  // tile always read near zero. analytics_daily is institution-wide and is already fetched here.
  final weekAgoDate = weekAgo.substring(0, 10);
  final recentMessages = trend.where((r) => (r['date'] as String? ?? '').compareTo(weekAgoDate) >= 0).fold<int>(0, (s, r) => s + ((r['messages_sent'] as num?)?.toInt() ?? 0));
  return _Data(
    stats: _Stats(
      totalStudents: o.studentsTotal,
      activeStudents: o.studentsActive,
      totalTutors: o.tutorsTotal,
      activeTutors: o.tutorsActive,
      totalBatches: o.batchesTotal,
      activeBatches: o.batchesActive,
      pendingPayments: o.pendingCount ?? 0,
      totalPendingAmount: o.pendingAmount ?? 0,
      todayAttendanceRate: o.attendanceRate,
      recentEnrollments: o.enrollments7d,
      recentHomework: o.homework7d,
      recentMessages: recentMessages,
    ),
    analytics: trend.map(AnalyticsDaily.fromJson).toList().reversed.toList(),
  );
}

/// WhatsApp text for a parent of a flagged student: an invitation to talk, never the internal risk wording.
String riskMessage(String name) => "Dear Parent, this is SVR Tuition. We'd like to have a quick word about $name's recent progress. Please call us or reply here when convenient. Thank you.";

/// Risk scan, then every flagged student's name: id chunks of 200 (URL length) fetched in parallel, one round.
Future<AdminRisk> loadAdminRisk() async {
  final risks = await loadChurnRisk();
  final ids = risks.map((r) => r.studentId).toSet().toList();
  final chunks = await Future.wait([
    for (var i = 0; i < ids.length; i += 200) supabase.from('profiles').select('id, full_name, email').inFilter('id', ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200)),
  ]);
  final names = <String, String>{};
  for (final rows in chunks) {
    for (final p in rows) {
      final name = p['full_name'] as String?;
      names[p['id'] as String] = name != null && name.isNotEmpty ? name : (p['email'] as String? ?? '');
    }
  }
  return AdminRisk(risks: risks, names: names);
}

/// Port of `screens/admin/AnalyticsScreen.tsx`.
class AdminAnalyticsScreen extends HookConsumerWidget {
  const AdminAnalyticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final data = useAsyncData<_Data>(_loadAnalytics, cacheKey: 'admin-analytics', decode: _Data.fromJson, encode: (v) => v.toJson());
    // The churn scan pages several tables: once per mount and on pull, never on every refocus.
    final risk = useAsyncData<AdminRisk>(loadAdminRisk, cacheKey: adminRiskCacheKey, decode: AdminRisk.fromJson, encode: (v) => v.toJson(), refetchOnFocus: false);
    final scope = ref.watch(adminScopeProvider);
    bool can(String path) => adminCanOpen(scope, path);
    final trendMetric = useState(TrendMetric.attendance);
    final refreshingAnalytics = useState(false);
    final exporting = useState<ExportType?>(null);
    final showAllRisk = useState(false);
    final sendingDigest = useState(false);

    Future<void> sendDigest() async {
      if (!await confirm(
        context,
        "Send this week's progress digest (attendance, homework, tests, fees) to every student and linked parent now? It also goes out automatically every Sunday.",
        title: 'Send weekly digest',
        confirmLabel: 'Send now',
      )) {
        return;
      }
      if (!context.mounted || sendingDigest.value) return;
      sendingDigest.value = true;
      try {
        // The job runs up to 60 s on the server: outwait it so a slow run is not shown as a failure (and re-sent).
        final r = await api<Map<String, dynamic>?>('/api/admin/engagement', body: {'job': 'digest'}, timeout: const Duration(seconds: 75));
        if (r?['skipped'] == true) {
          toast.info('Digest not sent', r?['reason']?.toString() ?? 'Nothing to send right now.');
        } else {
          toast.success('Digest sent for ${r?['students'] ?? 0} student(s): ${r?['notifications'] ?? 0} alerts, ${r?['pushSent'] ?? 0} push delivered');
        }
      } on TimeoutException {
        toast.info('Digest is still sending', 'The server is still working and finishes on its own. Do not send again.');
      } catch (e) {
        toast.error(e is ApiError && e.message.isNotEmpty ? e.message : 'Failed to send weekly digest');
      } finally {
        if (context.mounted) sendingDigest.value = false;
      }
    }

    Future<void> refreshAnalytics() async {
      refreshingAnalytics.value = true;
      try {
        await supabase.rpc('update_daily_analytics');
        await data.refetch();
        toast.success('Analytics refreshed successfully');
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to refresh analytics');
      } finally {
        refreshingAnalytics.value = false;
      }
    }

    Future<void> runExport(ExportType type) async {
      exporting.value = type;
      try {
        // A dismissed share sheet is not a completed export.
        final label = '${type.name[0].toUpperCase()}${type.name.substring(1)}';
        if (await exportData(type)) {
          toast.success('$label exported successfully');
        } else {
          toast.info('$label export cancelled');
        }
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to export data. Please try again.');
      } finally {
        exporting.value = null;
      }
    }

    final d = data.data;
    final s = d?.stats;
    final rate = s?.todayAttendanceRate ?? 0;
    final rc = _rateColor(rate);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Widget metric(String title, String value, String subtitle, String badge, bool up, Color color, String path) {
      final open = can(path);
      final tile = Container(
        constraints: const BoxConstraints(minHeight: kTouchTarget),
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.lg),
          border: Border.all(color: c.cardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: Spacing.sm,
              children: [
                Flexible(
                  child: AppText(title, variant: TextVariant.small, tone: TextTone.muted),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(Radii.full)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      Icon(up ? LucideIcons.arrowUpRight : LucideIcons.arrowDownRight, size: 12, color: color),
                      AppText(badge, variant: TextVariant.small, color: color),
                    ],
                  ),
                ),
              ],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: AppText(value, variant: TextVariant.title, maxLines: 1),
            ),
            Row(
              spacing: 4,
              children: [
                Expanded(
                  child: AppText(subtitle, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                ),
                if (open) Icon(LucideIcons.chevronRight, size: 14, color: c.mutedForeground),
              ],
            ),
          ],
        ),
      );
      if (!open) return tile;
      return Semantics(
        button: true,
        label: '$title $value, $subtitle. Open',
        excludeSemantics: true,
        child: Tap(onTap: () => openAdminPath(context, path), scale: 0.98, child: tile),
      );
    }

    Widget pulseTile(String label, int value) => Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          AppText('$value', variant: TextVariant.heading),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
          const AppText('Last 7 days', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Analytics'),
      body: AppScreen(
        refreshing: data.refreshing,
        onRefresh: () {
          risk.refetch();
          return data.refresh();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Container(
              padding: const EdgeInsets.all(Spacing.xl),
              decoration: BoxDecoration(color: Palette.cyan[600], borderRadius: BorderRadius.circular(Radii.xxl)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.xs,
                children: [
                  const AppText('ADMIN INSIGHTS', variant: TextVariant.small, tone: TextTone.inverse, style: TextStyle(letterSpacing: 1)),
                  const Row(
                    spacing: Spacing.sm,
                    children: [
                      Icon(LucideIcons.chartColumn, size: 22, color: Palette.white),
                      Expanded(
                        child: AppText('Analytics Dashboard', variant: TextVariant.title, tone: TextTone.inverse),
                      ),
                    ],
                  ),
                  const AppText('Live academic and payment performance snapshot with export-ready reports.', variant: TextVariant.caption, color: Color.fromRGBO(255, 255, 255, 0.85)),
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.xs),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AppButton(
                        title: refreshingAnalytics.value ? 'Refreshing...' : 'Refresh trend now (optional)',
                        variant: ButtonVariant.secondary,
                        size: ButtonSize.sm,
                        onPressed: refreshAnalytics,
                        loading: refreshingAnalytics.value,
                        icon: Icon(LucideIcons.refreshCw, size: 14, color: c.secondaryForeground),
                      ),
                    ),
                  ),
                  const AppText('The daily trend snapshot updates automatically every night.', variant: TextVariant.small, color: Color.fromRGBO(255, 255, 255, 0.85)),
                ],
              ),
            ),
            if (data.loading && d == null)
              const SkeletonList(count: 4)
            else if (data.error != null && d == null)
              ErrorState(error: data.error, onRetry: data.refetch, title: 'Unable to load analytics right now')
            else if (s != null) ...[
              StatGrid(
                gap: Spacing.sm,
                children: [
                  metric('Students', '${s.activeStudents}', 'of ${s.totalStudents} active', '${_pct(s.activeStudents, s.totalStudents)}%', true, Palette.cyan[600]!, '/admin/students'),
                  metric('Tutors', '${s.activeTutors}', 'of ${s.totalTutors} active', '${_pct(s.activeTutors, s.totalTutors)}%', true, Palette.emerald[600]!, '/admin/tutors'),
                  metric('Batches', '${s.activeBatches}', 'of ${s.totalBatches} active', '${_pct(s.activeBatches, s.totalBatches)}%', true, Palette.amber[600]!, '/admin/batches'),
                  metric('Pending Fees', formatRupees(s.totalPendingAmount), '${s.pendingPayments} payment(s)', '${s.pendingPayments}', false, Palette.rose[600]!, '/admin/payments'),
                ],
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const CardHeader(title: 'Operations Pulse'),
                    const AppText("Today's Attendance", variant: TextVariant.small, tone: TextTone.muted),
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        AppText('${rate.toStringAsFixed(1)}%', variant: TextVariant.display, color: rc),
                        Icon(rate >= 80 ? LucideIcons.trendingUp : LucideIcons.trendingDown, size: 22, color: rc),
                      ],
                    ),
                    RepaintBoundary(
                      child: Container(
                        height: 8,
                        margin: const EdgeInsets.only(top: Spacing.sm),
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(4)),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: rate.clamp(0, 100) / 100,
                            child: Container(
                              height: 8,
                              decoration: BoxDecoration(color: rc, borderRadius: BorderRadius.circular(4)),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: _ThreeGrid(children: [pulseTile('New Enrollments', s.recentEnrollments), pulseTile('Homework Submitted', s.recentHomework), pulseTile('Messages Sent', s.recentMessages)]),
                    ),
                  ],
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const CardHeader(title: 'Fee Risk Snapshot'),
                    const AppText('Pending Amount', variant: TextVariant.small, tone: TextTone.muted),
                    AppText(formatRupees(s.totalPendingAmount), variant: TextVariant.title, color: isDark ? Palette.rose[400] : Palette.rose[600]),
                    const Padding(
                      padding: EdgeInsets.only(top: Spacing.sm),
                      child: AppText('Pending Payments', variant: TextVariant.small, tone: TextTone.muted),
                    ),
                    AppText('${s.pendingPayments}', variant: TextVariant.heading),
                    Container(
                      margin: const EdgeInsets.only(top: Spacing.md),
                      width: double.infinity,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _DashedBorderPainter(c.border, Radii.md),
                          child: const Padding(
                            padding: EdgeInsets.all(Spacing.sm),
                            child: AppText('Follow up on unpaid fees from Payments, or email every family from the menu (Send fee reminders now).', variant: TextVariant.small, tone: TextTone.muted),
                          ),
                        ),
                      ),
                    ),
                    if (can('/admin/payments'))
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: AppButton(
                          title: s.pendingPayments > 0 ? 'Review ${s.pendingPayments} pending payment${s.pendingPayments == 1 ? '' : 's'}' : 'Open Payments',
                          variant: ButtonVariant.outline,
                          fullWidth: true,
                          icon: Icon(LucideIcons.creditCard, size: 16, color: c.foreground),
                          onPressed: () => openAdminPath(context, '/admin/payments'),
                        ),
                      ),
                  ],
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CardHeader(
                      title: 'Dropout Risk Radar',
                      subtitle: 'Attendance drop, missed homework, low scores, overdue fees. Tap a student to contact the parent.',
                      right: risk.data != null ? AppBadge(label: '${risk.data!.risks.length} flagged', tone: risk.data!.risks.isNotEmpty ? BadgeTone.warning : BadgeTone.success) : null,
                    ),
                    if (risk.loading && risk.data == null)
                      const Column(
                        spacing: Spacing.sm,
                        children: [Skeleton(widthFactor: 0.6), Skeleton(widthFactor: 0.85, height: 12), Skeleton(widthFactor: 0.5), Skeleton(widthFactor: 0.8, height: 12)],
                      )
                    else if (risk.error != null && risk.data == null)
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          const Expanded(
                            child: AppText('Could not compute risk right now.', variant: TextVariant.small, tone: TextTone.muted),
                          ),
                          AppButton(title: 'Retry', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: risk.refetch),
                        ],
                      )
                    else if (risk.data == null || risk.data!.risks.isEmpty)
                      const AppText('No students show warning signs. 🎉', variant: TextVariant.small, tone: TextTone.muted)
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.sm,
                        children: [
                          for (final r in showAllRisk.value ? risk.data!.risks : risk.data!.risks.take(8))
                            () {
                              final high = r.flags.length >= 2;
                              final name = risk.data!.names[r.studentId] ?? 'Student';
                              return Tap(
                                scale: 0.99,
                                semanticsLabel: '$name, ${high ? 'high risk' : 'watch'}. Contact parent',
                                key: ValueKey(r.studentId),
                                onTap: () => showStudentContactSheet(
                                  context,
                                  studentId: r.studentId,
                                  name: name,
                                  subtitle: high ? 'High risk · ${r.flags.length} warning signs' : 'Watch · 1 warning sign',
                                  reasons: r.reasons,
                                  message: riskMessage(name),
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                                  constraints: const BoxConstraints(minHeight: kTouchTarget),
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(color: c.border, width: hairline),
                                    ),
                                  ),
                                  child: Row(
                                    spacing: Spacing.sm,
                                    children: [
                                      Icon(LucideIcons.shieldAlert, size: 18, color: high ? Palette.rose[500] : Palette.amber[500]),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            AppText(name, variant: TextVariant.label, maxLines: 1),
                                            AppText(r.reasons.join(' · '), variant: TextVariant.small, tone: TextTone.muted, maxLines: 3),
                                          ],
                                        ),
                                      ),
                                      AppBadge(label: high ? 'High' : 'Watch', tone: high ? BadgeTone.destructive : BadgeTone.warning),
                                      Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                                    ],
                                  ),
                                ),
                              );
                            }(),
                          if (risk.data!.risks.length > 8)
                            AppButton(
                              title: showAllRisk.value ? 'Show fewer' : 'Show all ${risk.data!.risks.length}',
                              size: ButtonSize.sm,
                              variant: ButtonVariant.ghost,
                              onPressed: () => showAllRisk.value = !showAllRisk.value,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    const CardHeader(title: 'Parent Engagement', subtitle: 'Weekly digest goes out automatically every Sunday 9 AM'),
                    AppButton(
                      title: sendingDigest.value ? 'Sending...' : 'Send weekly digest now',
                      variant: ButtonVariant.outline,
                      onPressed: sendDigest,
                      loading: sendingDigest.value,
                      disabled: sendingDigest.value,
                      icon: Icon(LucideIcons.send, size: 16, color: c.foreground),
                    ),
                    AppButton(
                      title: 'Doubt Desk & reply times',
                      variant: ButtonVariant.outline,
                      onPressed: () => context.pushShared('doubts'),
                      icon: Icon(LucideIcons.messageCircleQuestionMark, size: 16, color: c.foreground),
                    ),
                  ],
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(title: 'Export Reports', subtitle: 'Download CSV files for operations, finance, and academic reviews'),
                    _ThreeGrid(
                      children: [
                        for (final e in _exports)
                          () {
                            // Dimmed by colour alpha, not an Opacity layer (offscreen pass per tile).
                            final dim = exporting.value != null && exporting.value != e.type;
                            final col = dim ? e.color.withValues(alpha: 0.5) : e.color;
                            return Tap(
                              onTap: exporting.value != null ? null : () => runExport(e.type),
                              scale: 1,
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 72),
                                padding: const EdgeInsets.all(Spacing.md),
                                decoration: BoxDecoration(
                                  color: e.color.withValues(alpha: dim ? 0.04 : 0.08),
                                  borderRadius: BorderRadius.circular(Radii.md),
                                  border: Border.all(color: e.color.withValues(alpha: dim ? 0.2 : 0.4)),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  spacing: 2,
                                  children: [
                                    Icon(LucideIcons.download, size: 16, color: col),
                                    AppText(e.label, variant: TextVariant.label, color: col),
                                    AppText(exporting.value == e.type ? 'Exporting...' : 'Download CSV', variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
                                  ],
                                ),
                              ),
                            );
                          }(),
                      ],
                    ),
                  ],
                ),
              ),
              if (d != null && d.analytics.isNotEmpty)
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CardHeader(title: '${d.analytics.length}-Day Trend', subtitle: 'Tap a bar to see that day'),
                      Segmented<TrendMetric>(
                        value: trendMetric.value,
                        scrollable: true,
                        options: [for (final m in TrendMetric.values) SegmentOption(value: m, label: m.label)],
                        onChanged: (m) => trendMetric.value = m,
                      ),
                      const SizedBox(height: Spacing.md),
                      TrendChart(key: ValueKey(trendMetric.value), rows: d.analytics, metric: trendMetric.value),
                      const SizedBox(height: Spacing.lg),
                      const AppText('Last 10 days', variant: TextVariant.label, tone: TextTone.muted),
                      TrendTable(rows: d.analytics),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _trendRow(ThemeColors c, double hairline, List<Widget> cells) => Container(
  padding: const EdgeInsets.symmetric(vertical: 6),
  decoration: BoxDecoration(
    border: Border(
      bottom: BorderSide(color: c.border, width: hairline),
    ),
  ),
  child: Row(children: cells),
);

/// Last 10 days of `analytics_daily`. Five columns need ~420 dp (more at large text): narrower screens scroll
/// the table sideways instead of wrapping rupee figures mid-word.
class TrendTable extends ConsumerWidget {
  final List<AnalyticsDaily> rows;
  const TrendTable({super.key, required this.rows});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);
    final minWidth = 420 * MediaQuery.textScalerOf(context).scale(1);
    final shown = rows.length > 10 ? rows.sublist(rows.length - 10) : rows;
    Widget cell(String text, {int flex = 10, Color? color, TextTone tone = TextTone.defaultTone}) => Expanded(
      flex: flex,
      child: AppText(text, variant: TextVariant.small, color: color, tone: tone, maxLines: 1),
    );
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const ClampingScrollPhysics(),
        child: SizedBox(
          width: box.maxWidth < minWidth ? minWidth : box.maxWidth,
          child: RepaintBoundary(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _trendRow(c, hairline, [
                  for (final h in const ['Date', 'Students', 'Attend.', 'Collections', 'Enroll.']) cell(h, flex: h == 'Collections' ? 14 : 10, tone: TextTone.muted),
                ]),
                for (final r in shown)
                  () {
                    final ar = r.attendanceRate ?? 0;
                    return _trendRow(c, hairline, [
                      cell(DateFormat('d MMM yy').format(DateTime.parse('${r.date}T12:00:00'))),
                      cell('${r.activeStudents}'),
                      cell('${ar.toStringAsFixed(1)}%', color: _rateColor(ar)),
                      cell(formatRupees(r.paymentsCollected), flex: 14, color: isDark ? Palette.emerald[400] : Palette.emerald[700]),
                      cell('${r.newEnrollments}'),
                    ]);
                  }(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// RN `flexBasis: 30%; flexGrow: 1` wrap: three tiles per row, gap sm; two per row on 320 dp phones.
class _ThreeGrid extends StatelessWidget {
  final List<Widget> children;
  const _ThreeGrid({required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = Spacing.sm;
      final cols = layoutOf(context).isSmall ? 2 : 3;
      final w = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final ch in children) SizedBox(width: w, child: ch)],
      );
    },
  );
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedBorderPainter(this.color, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.5));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 5), paint);
        d += 9;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color || old.radius != radius;
}
