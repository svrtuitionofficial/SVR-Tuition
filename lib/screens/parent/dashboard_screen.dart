import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../components/timings/today_tuition_schedule_widget.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/tuition_dues.dart';
import '../../models/attendance.dart';
import '../../models/enums.dart';
import '../../models/marks.dart';
import '../../models/profile.dart';
import '../../models/tuition_timing.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/student_selector.dart';
import 'hooks/use_linked_students.dart';

class _StudentData {
  final String studentId;
  final List<Attendance> recentAttendance;
  final List<Marks> recentMarks; // `exam:exams(name, total_marks)` embed on `.exam`
  final List<Map<String, dynamic>> payments;
  final double attendanceRate;
  const _StudentData({required this.studentId, required this.recentAttendance, required this.recentMarks, required this.payments, required this.attendanceRate});

  Map<String, dynamic> toJson() => {
        'studentId': studentId,
        'recentAttendance': recentAttendance.map((a) => a.raw).toList(),
        'recentMarks': recentMarks.map((m) => m.raw).toList(),
        'payments': payments,
        'attendanceRate': attendanceRate,
      };
  factory _StudentData.fromJson(Map<String, dynamic> j) => _StudentData(
        studentId: j['studentId'] as String,
        recentAttendance: _rows(j['recentAttendance']).map(Attendance.fromJson).toList(),
        recentMarks: _rows(j['recentMarks']).map(Marks.fromJson).toList(),
        payments: _rows(j['payments']),
        attendanceRate: (j['attendanceRate'] as num).toDouble(),
      );
}

List<Map<String, dynamic>> _rows(Object? v) => ((v as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

class _Dashboard {
  final List<_StudentData> students;
  final TuitionTiming? timing;
  const _Dashboard({required this.students, required this.timing});

  Map<String, dynamic> toJson() => {'students': students.map((s) => s.toJson()).toList(), 'timing': timing?.raw};
  factory _Dashboard.fromJson(Map<String, dynamic> j) => _Dashboard(
        students: _rows(j['students']).map(_StudentData.fromJson).toList(),
        timing: j['timing'] == null ? null : TuitionTiming.fromJson((j['timing'] as Map).cast<String, dynamic>()),
      );
}

Future<_Dashboard> _loadDashboard(List<String> studentIds) async {
  final results = await Future.wait<Object?>([
    supabase.from('attendance').select('*').inFilter('student_id', studentIds).gte('date', getDaysAgoIST(30)).order('date', ascending: false),
    supabase.from('marks').select('*, exam:exams(name, total_marks)').inFilter('student_id', studentIds).order('created_at', ascending: false),
    supabase.from('payments').select('*').inFilter('student_id', studentIds).order('created_at', ascending: false),
    supabase.from('tuition_timings').select('*').eq('date', getTodayIST()).isFilter('batch_id', null).maybeSingle(),
  ]);
  final attendance = (results[0] as List).map((e) => Attendance.fromJson((e as Map).cast<String, dynamic>())).toList();
  final marks = (results[1] as List).map((e) => Marks.fromJson((e as Map).cast<String, dynamic>())).toList();
  final payments = (results[2] as List).map((e) => (e as Map).cast<String, dynamic>()).toList();
  final timingRow = results[3] as Map<String, dynamic>?;
  final students = studentIds.map((id) {
    final rows = attendance.where((a) => a.studentId == id).toList();
    final present = rows.where((a) => a.status == AttendanceStatus.present).length;
    return _StudentData(
      studentId: id,
      recentAttendance: rows.take(10).toList(),
      recentMarks: marks.where((m) => m.studentId == id).take(5).toList(),
      payments: payments.where((p) => p['student_id'] == id).toList(),
      attendanceRate: rows.isNotEmpty ? (present / rows.length) * 100 : 0,
    );
  }).toList();
  return _Dashboard(students: students, timing: timingRow == null ? null : TuitionTiming.fromJson(timingRow));
}

Color _scoreColor(double pct) => pct >= 80 ? Palette.green[600]! : pct >= 60 ? Palette.blue[600]! : pct >= 40 ? Palette.amber[600]! : Palette.red[600]!;

({Color color, IconData icon}) _att(AttendanceStatus s) => switch (s) {
      AttendanceStatus.present => (color: Palette.green[600]!, icon: LucideIcons.circleCheckBig),
      AttendanceStatus.absent => (color: Palette.red[600]!, icon: LucideIcons.circleX),
      AttendanceStatus.late => (color: Palette.amber[600]!, icon: LucideIcons.clock),
    };

/// JS prints 46 as "46" and 46.5 as "46.5".
String _n(num v) => v == v.truncate() ? v.toInt().toString() : v.toString();

num _totalMarks(Marks m) {
  final t = m.exam?['total_marks'];
  return (t is num && t != 0) ? t : 100;
}

class ParentDashboardScreen extends HookConsumerWidget {
  const ParentDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final accent = roleTheme[UserRole.parent]!;
    final ls = useLinkedStudents(ref);
    final ids = ls.students.map((s) => s.id).toList();
    final idsKey = ids.join(',');
    final dash = useAsyncData<_Dashboard>(
      () => _loadDashboard(ids),
      cacheKey: 'parent-dashboard:${ls.uid}',
      keys: [idsKey],
      enabled: ids.isNotEmpty,
      encode: (v) => v.toJson(),
      decode: (j) => _Dashboard.fromJson((j as Map).cast<String, dynamic>()),
    );

    final student = ls.selected;
    _StudentData? cur;
    for (final d in dash.data?.students ?? const <_StudentData>[]) {
      if (d.studentId == student?.id) cur = d;
    }
    final currentYear = DateTime.now().year;
    final dues = useMemoized(
      () => computeStudentDues(student?.createdAt, cur?.payments ?? const [], currentYear),
      [student?.createdAt, cur?.payments, currentYear],
    );

    final refreshing = ls.refreshing || dash.refreshing;
    Future<void> refresh() async {
      await Future.wait([ls.refresh(), dash.refresh()]);
    }

    Widget body() {
      if (ls.loading && ls.students.isEmpty) return const LoadingState(label: "Loading your children's data...");
      if (ls.error != null && ls.students.isEmpty) return ErrorState(error: ls.error, onRetry: ls.refetch);
      if (ls.students.isEmpty) {
        return EmptyState(
          title: 'No Students Linked',
          description: "Contact the administrator to link your account with your child's profile.",
          icon: Icon(LucideIcons.users, size: 26, color: Palette.amber[600]),
          actionLabel: 'Contact Admin',
          action: () => context.pushShared('contact'),
        );
      }
      if (student == null) return const SizedBox.shrink();
      if (dash.loading && dash.data == null) return const LoadingState(label: "Loading your children's data...");
      if (dash.error != null && dash.data == null) return ErrorState(error: dash.error, onRetry: dash.refetch);
      final d = cur;
      if (d == null) return const SizedBox.shrink();
      final avg = d.recentMarks.isNotEmpty ? d.recentMarks.fold<double>(0, (a, m) => a + (m.score / _totalMarks(m)) * 100) / d.recentMarks.length : null;
      final goodAtt = d.attendanceRate >= 75;
      final pendingCount = dues.unpaidMonths.length;
      final totalDue = dues.totalDuePaise;
      final attColor = goodAtt ? Palette.green[600]! : Palette.red[600]!;
      final pendColor = pendingCount > 0 ? Palette.amber[600]! : Palette.emerald[600]!;
      final dueColor = totalDue > 0 ? Palette.rose[600]! : Palette.emerald[600]!;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          ChildHeaderCard(student: student, avatarColor: accent.primary),

          TodayTuitionScheduleWidget(timing: dash.data?.timing, role: UserRole.parent, onManage: () => context.go('/parent/calendar')),

          StatGrid(children: [
            StatTile(label: 'Attendance (30 days)', value: '${d.attendanceRate.toStringAsFixed(0)}%', color: attColor, icon: Icon(LucideIcons.calendar, size: 20, color: attColor), sub: goodAtt ? null : 'Needs attention'),
            StatTile(label: 'Average Score', value: avg == null ? 'N/A' : '${avg.toStringAsFixed(0)}%', color: Palette.blue[600], icon: Icon(LucideIcons.bookOpen, size: 20, color: Palette.blue[600])),
            StatTile(label: 'Pending Payments', value: pendingCount, color: pendColor, icon: Icon(LucideIcons.creditCard, size: 20, color: pendColor), sub: pendingCount > 0 ? '$pendingCount month(s) due' : null),
            StatTile(label: 'Total Due', value: formatRupees(totalDue), color: dueColor, icon: Icon(LucideIcons.wallet, size: 20, color: dueColor), sub: totalDue > 0 ? 'Clear arrears' : 'Zero dues'),
          ]),

          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(
                  title: 'Recent Attendance',
                  right: goodAtt ? Icon(LucideIcons.trendingUp, size: 18, color: Palette.green[500]) : Icon(LucideIcons.trendingDown, size: 18, color: Palette.red[500]),
                ),
                if (d.recentAttendance.isNotEmpty)
                  Column(
                    spacing: Spacing.sm,
                    children: [
                      for (final a in d.recentAttendance.take(5))
                        () {
                          final s = _att(a.status);
                          final label = a.status.name[0].toUpperCase() + a.status.name.substring(1);
                          return Container(
                            padding: const EdgeInsets.all(Spacing.md),
                            decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg)),
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Expanded(child: AppText(formatDisplayDate(a.date, 'EEE, d MMM'))),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(color: s.color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(Radii.full)),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 4,
                                    children: [Icon(s.icon, size: 14, color: s.color), AppText(label, variant: TextVariant.small, color: s.color)],
                                  ),
                                ),
                              ],
                            ),
                          );
                        }(),
                    ],
                  )
                else
                  EmptyState(title: 'No recent attendance records', icon: Icon(LucideIcons.calendar, size: 26, color: c.mutedForeground)),
              ],
            ),
          ),

          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(title: 'Recent Results'),
                if (d.recentMarks.isNotEmpty)
                  Column(
                    spacing: Spacing.sm,
                    children: [
                      for (final m in d.recentMarks)
                        () {
                          final total = _totalMarks(m);
                          final pct = (m.score / total) * 100;
                          final col = _scoreColor(pct);
                          final examName = m.exam?['name'];
                          return Container(
                            padding: const EdgeInsets.all(Spacing.md),
                            decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      Expanded(child: AppText(examName is String && examName.isNotEmpty ? examName : 'Exam', variant: TextVariant.label, maxLines: 1)),
                                      AppText('${_n(m.score)}/${_n(total)}', variant: TextVariant.label, color: col),
                                    ],
                                  ),
                                ),
                                _Bar(pct: pct, color: col, track: c.border, height: 8),
                              ],
                            ),
                          );
                        }(),
                    ],
                  )
                else
                  EmptyState(title: 'No recent results', icon: Icon(LucideIcons.bookOpen, size: 26, color: c.mutedForeground)),
              ],
            ),
          ),

          if (dues.totalDuePaise > 0)
            _AccentCard(
              accent: Palette.rose[500]!,
              border: c.cardBorder,
              color: c.card,
              shadow: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: Spacing.md),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(LucideIcons.triangleAlert, size: 18, color: Palette.rose[600]),
                        Expanded(
                          child: AppText('Pending Tuition Dues (${dues.unpaidMonths.length} Months)', variant: TextVariant.heading, color: isDark ? Palette.rose[200] : Palette.rose[800]),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(Radii.full),
                          child: AppButton(
                            title: 'View & Pay',
                            size: ButtonSize.sm,
                            onPressed: () => context.go('/parent/payments'),
                            icon: const Icon(LucideIcons.creditCard, size: 14, color: Palette.white),
                            color: Palette.rose[600],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    spacing: Spacing.sm,
                    children: [
                      for (final m in dues.unpaidMonths.take(3))
                        Container(
                          padding: const EdgeInsets.all(Spacing.md),
                          decoration: BoxDecoration(
                            color: isDark ? const Color.fromRGBO(244, 63, 94, 0.08) : const Color(0xfffff1f2),
                            border: Border.all(color: isDark ? const Color.fromRGBO(244, 63, 94, 0.3) : const Color(0xfffecdd3)),
                            borderRadius: BorderRadius.circular(Radii.lg),
                          ),
                          child: Row(
                            spacing: Spacing.md,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AppText('${m.monthName} ${m.year}', variant: TextVariant.label, fontWeight: FontWeight.w700),
                                    AppText(m.status == MonthStatus.overdue ? 'Past Due' : 'Current Month Fee', variant: TextVariant.caption, tone: TextTone.muted),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                spacing: 4,
                                children: [AppText(formatRupees(m.amountPaise), variant: TextVariant.heading, color: Palette.rose[600], fontWeight: FontWeight.w800)],
                              ),
                            ],
                          ),
                        ),
                      if (dues.unpaidMonths.length > 3)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: AppText(
                            '+ ${dues.unpaidMonths.length - 3} more unpaid months • Total ${formatRupees(dues.totalDuePaise)}',
                            variant: TextVariant.caption,
                            tone: TextTone.muted,
                            textAlign: TextAlign.center,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return AppScreen(
      refreshing: refreshing,
      onRefresh: refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Spacing.xs,
                  children: [
                    Icon(LucideIcons.sparkles, size: 14, color: Palette.amber[500]),
                    AppText('Parent Dashboard', variant: TextVariant.small, color: Palette.amber[600]),
                  ],
                ),
              ),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: kMaxFontScale,
                child: Text.rich(TextSpan(
                  text: 'Monitor ',
                  style: textStyleFor(TextVariant.title, c),
                  children: [
                    TextSpan(text: 'Progress', style: textStyleFor(TextVariant.title, c).copyWith(color: accent.primary)),
                    const TextSpan(text: ' 👁️'),
                  ],
                )),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: AppText("Track your child's academic journey", variant: TextVariant.caption, tone: TextTone.muted),
              ),
            ],
          ),
          StudentSelector(students: ls.students, value: ls.selectedId, onChange: ls.select),
          body(),
        ],
      ),
    );
  }
}

/// Admin-set restriction on a child's profile. Without this the parent tree shows no reason why a
/// deactivated / suspended / payment-locked child cannot chat or is being chased for fees.
({String label, String reason})? accountIssueOf(Profile s) {
  String pick(String? given, String fallback) => (given != null && given.trim().isNotEmpty) ? given.trim() : fallback;
  if (!s.isActive) return (label: 'Deactivated', reason: 'This account has been deactivated by the administrator.');
  if (s.isSuspended) return (label: 'Suspended', reason: pick(s.suspensionReason, 'This account is currently suspended.'));
  if (s.isPaymentLocked) return (label: 'Payment Locked', reason: pick(s.paymentLockReason, 'Access is restricted due to pending payments.'));
  return null;
}

/// Selected child: name, email and — when the admin has restricted the account — a destructive badge
/// with the reason.
class ChildHeaderCard extends ConsumerWidget {
  final Profile student;
  final Color avatarColor;
  const ChildHeaderCard({super.key, required this.student, required this.avatarColor});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final issue = accountIssueOf(student);
    final initial = (student.fullName != null && student.fullName!.isNotEmpty) ? student.fullName![0].toUpperCase() : 'S';
    return _AccentCard(
      accent: issue != null ? Palette.rose[500]! : Palette.amber[500]!,
      border: c.cardBorder,
      color: issue != null
          ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.08) : const Color(0xfffff1f2))
          : (isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : Palette.amber[50]!),
      child: Row(
        spacing: Spacing.md,
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: avatarColor, borderRadius: BorderRadius.circular(Radii.lg)),
            child: AppText(initial, variant: TextVariant.title, tone: TextTone.inverse),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(student.fullName ?? '', variant: TextVariant.heading, maxLines: 1),
                AppText(student.email, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                if (issue != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: AppBadge(label: issue.label, tone: BadgeTone.destructive, icon: Icon(LucideIcons.triangleAlert, size: 12, color: Palette.rose[500])),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: AppText(issue.reason, variant: TextVariant.small, tone: TextTone.muted),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Card with a 4px left accent border (RN `borderLeftWidth: 4`), rounded corners, optional card shadow.
class _AccentCard extends StatelessWidget {
  final Color accent, border, color;
  final Widget child;
  final bool shadow;
  const _AccentCard({required this.accent, required this.border, required this.color, required this.child, this.shadow = false});

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.xl), boxShadow: shadow ? Shadows.card : null),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Radii.xl),
          child: Container(
            padding: const EdgeInsets.all(Spacing.lg),
            decoration: BoxDecoration(
              color: color,
              border: Border(
                left: BorderSide(color: accent, width: 4),
                top: BorderSide(color: border),
                right: BorderSide(color: border),
                bottom: BorderSide(color: border),
              ),
            ),
            child: child,
          ),
        ),
      );
}

/// Progress bar (RN `styles.bar` with a percentage-width fill).
class _Bar extends StatelessWidget {
  final double pct;
  final Color color, track;
  final double height;
  const _Bar({required this.pct, required this.color, required this.track, required this.height});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Radii.full),
          child: Container(
            height: height,
            color: track,
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: pct.clamp(0, 100) / 100,
              child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(Radii.full))),
            ),
          ),
        ),
      );
}
