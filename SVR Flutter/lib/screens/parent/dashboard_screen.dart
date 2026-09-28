import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../components/timings/today_tuition_schedule_widget.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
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
import '../student/homework/homework_shared.dart' show AmbientOrb;
import '../student/attendance/attendance_data.dart' show withLateMinutes;
import 'components/student_selector.dart';
import 'components/weekly_summary_card.dart';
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

/// Marks shown (and averaged) per child.
const kDashboardMarks = 5;

/// Rows to ask for so one newest-first read covers [kDashboardMarks] per child in the usual case.
int dashboardMarksWindow(int children) => children <= 1 ? kDashboardMarks : children * kDashboardMarks * 2;

/// Children whose newest [kDashboardMarks] are not guaranteed to be inside [rows] (newest first across all
/// children, cut at [window]): only a full window can have pushed a child's marks out of it.
List<String> childrenNeedingOwnMarks(List<Map<String, dynamic>> rows, List<String> studentIds, int window) {
  if (rows.length < window) return const [];
  final seen = <Object?, int>{};
  for (final r in rows) {
    seen[r['student_id']] = (seen[r['student_id']] ?? 0) + 1;
  }
  return [for (final id in studentIds) if ((seen[id] ?? 0) < kDashboardMarks) id];
}

const _marksCols = 'id, exam_id, student_id, score, created_at, exam:exams(name, total_marks)';

/// The newest 5 marks of every child from ONE read; a child crowded out of it by a sibling with many recent
/// marks gets a targeted read of its own (was: one request per child, always).
Future<List<Map<String, dynamic>>> _recentMarks(List<String> studentIds) async {
  final window = dashboardMarksWindow(studentIds.length);
  final rows = await supabase.from('marks').select(_marksCols).inFilter('student_id', studentIds).order('created_at', ascending: false).limit(window);
  final missing = childrenNeedingOwnMarks(rows, studentIds, window);
  if (missing.isEmpty) return rows;
  final own = await Future.wait([
    for (final id in missing) supabase.from('marks').select(_marksCols).eq('student_id', id).order('created_at', ascending: false).limit(kDashboardMarks),
  ]);
  final gone = missing.toSet();
  return [
    for (final r in rows)
      if (!gone.contains(r['student_id'])) r,
    for (final page in own) ...page,
  ];
}

/// Only what the dues maths reads (lib/lib/tuition_dues.dart): no proof / gateway / audit columns.
const _duesCols = 'id, student_id, amount, status, month, year, description, notes, waived_at, waived_by, created_at';

Future<List<Map<String, dynamic>>> _duesPayments(List<String> studentIds) async {
  Future<List<Map<String, dynamic>>> read(String cols) => supabase.from('payments').select(cols).inFilter('student_id', studentIds).order('created_at', ascending: false);
  try {
    return await read(_duesCols);
  } on PostgrestException {
    // A named column is missing on an older schema: every column, as before.
    return read('*');
  }
}

Future<_Dashboard> _loadDashboard(List<String> studentIds) async {
  // Four reads in one round trip, whatever the number of children.
  final results = await Future.wait<Object?>([
    // Only the columns the cards read (late_minutes once migrated) — `*` shipped notes/marked_by for 30 days × children.
    withLateMinutes((late) => supabase.from('attendance').select('id, student_id, batch_id, date, status$late').inFilter('student_id', studentIds).gte('date', getDaysAgoIST(30)).order('date', ascending: false)),
    _recentMarks(studentIds),
    _duesPayments(studentIds),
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
      recentAttendance: rows, // all 30 days: the "This week" card needs every row of the last 7
      recentMarks: marks.where((m) => m.studentId == id).take(kDashboardMarks).toList(),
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
    final curData = cur;
    final week = useMemoized(
      () => curData == null ? null : computeWeeklySummary(attendance: curData.recentAttendance, marks: curData.recentMarks, fee: dues.currentMonthState?.status),
      [curData, dues],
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
      final late30 = d.recentAttendance.where((a) => a.status == AttendanceStatus.late).length;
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

          // Parent Quick Actions Hub
          _SectionCard(
            title: 'Parent Actions',
            accent: accent.primary,
            right: const AppBadge(label: 'Direct Shortcuts', tone: BadgeTone.indigo),
            child: Column(
              spacing: Spacing.md,
              children: [
                Row(
                  spacing: Spacing.md,
                  children: [
                    Expanded(
                      child: _ParentAction(
                        onTap: () => context.go('/parent/payments'),
                        label: 'Tuition Fees',
                        icon: LucideIcons.indianRupee,
                        color: Palette.indigo[600]!,
                        soft: isDark ? const Color.fromRGBO(99, 102, 241, 0.08) : const Color(0xFFF8F9FF),
                        border: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : Palette.indigo[200]!,
                        ringColor: isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : Palette.indigo[100]!,
                        badge: totalDue > 0 ? '${formatRupees(totalDue)} Due' : 'All Clear',
                        badgeTone: totalDue > 0 ? BadgeTone.destructive : BadgeTone.success,
                      ),
                    ),
                    Expanded(
                      child: _ParentAction(
                        onTap: () => context.go('/parent/calendar'),
                        label: 'Attendance & Days',
                        icon: LucideIcons.calendarDays,
                        color: Palette.emerald[600]!,
                        soft: isDark ? const Color.fromRGBO(16, 185, 129, 0.08) : const Color(0xFFF6FCF8),
                        border: isDark ? const Color.fromRGBO(16, 185, 129, 0.25) : Palette.emerald[200]!,
                        ringColor: isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[100]!,
                        badge: '${d.attendanceRate.toStringAsFixed(0)}% Rate',
                        badgeTone: goodAtt ? BadgeTone.success : BadgeTone.warning,
                      ),
                    ),
                  ],
                ),
                Row(
                  spacing: Spacing.md,
                  children: [
                    Expanded(
                      child: _ParentAction(
                        onTap: () => context.go('/parent/results'),
                        label: 'Exam Reports',
                        icon: LucideIcons.award,
                        color: Palette.blue[600]!,
                        soft: isDark ? const Color.fromRGBO(59, 130, 246, 0.08) : const Color(0xFFF0F7FF),
                        border: isDark ? const Color.fromRGBO(59, 130, 246, 0.25) : Palette.blue[200]!,
                        ringColor: isDark ? const Color.fromRGBO(59, 130, 246, 0.18) : Palette.blue[100]!,
                        badge: avg == null ? 'Pending' : '${avg.toStringAsFixed(0)}% Avg',
                        badgeTone: avg != null && avg >= 60 ? BadgeTone.primary : BadgeTone.warning,
                      ),
                    ),
                    Expanded(
                      child: _ParentAction(
                        onTap: () => context.pushShared('contact'),
                        label: 'Admin Desk',
                        icon: LucideIcons.phone,
                        color: Palette.amber[600]!,
                        soft: isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : const Color(0xFFFFFDF5),
                        border: isDark ? const Color.fromRGBO(245, 158, 11, 0.25) : Palette.amber[200]!,
                        ringColor: isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : Palette.amber[100]!,
                        badge: 'Direct Help',
                        badgeTone: BadgeTone.neutral,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (week != null) WeeklySummaryCard(summary: week),
          // Full picture for this child: homework streak, marks trend, attendance.
          AppButton(
            title: 'View progress',
            variant: ButtonVariant.outline,
            icon: Icon(LucideIcons.trendingUp, size: 16, color: c.foreground),
            onPressed: () => context.push(Uri(path: '/parent/progress', queryParameters: {'studentId': d.studentId}).toString()),
          ),

          // Key metric stat cards
          StatGrid(children: [
            StatTile(
              label: 'Attendance (30 days)',
              value: '${d.attendanceRate.toStringAsFixed(0)}%',
              color: attColor,
              icon: Icon(LucideIcons.clipboardCheck, size: 20, color: attColor),
              sub: '${goodAtt ? 'Regular Attendance' : 'Attendance Alert'}${late30 > 0 ? ' · $late30 late' : ''}',
              onTap: () => context.go('/parent/calendar'),
            ),
            StatTile(
              label: 'Average Score',
              value: avg == null ? 'N/A' : '${avg.toStringAsFixed(0)}%',
              color: Palette.blue[600],
              icon: Icon(LucideIcons.trophy, size: 20, color: Palette.blue[600]),
              sub: avg == null ? 'No tests recorded' : avg >= 75 ? 'Distinction' : avg >= 60 ? 'First Class' : 'Pass',
              onTap: () => context.go('/parent/results'),
            ),
            StatTile(
              label: 'Pending Payments',
              value: pendingCount,
              color: pendColor,
              icon: Icon(LucideIcons.creditCard, size: 20, color: pendColor),
              sub: pendingCount > 0 ? '$pendingCount month(s) pending' : 'All months paid',
              onTap: () => context.go('/parent/payments'),
            ),
            StatTile(
              label: 'Total Outstanding',
              value: formatRupees(totalDue),
              color: dueColor,
              icon: Icon(LucideIcons.wallet, size: 20, color: dueColor),
              sub: totalDue > 0 ? 'Clear arrears' : 'Zero dues 🎉',
              onTap: () => context.go('/parent/payments'),
            ),
          ]),

          // Recent Attendance
          AppCard(
            padded: false,
            radius: BorderRadius.circular(Radii.xxl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(Spacing.lg),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: Spacing.sm,
                        children: [
                          Container(width: 4, height: 20, decoration: BoxDecoration(color: Palette.emerald[500], borderRadius: BorderRadius.circular(2))),
                          const AppText('Recent Attendance', variant: TextVariant.heading, fontWeight: FontWeight.w800),
                        ],
                      ),
                      Tap(
                        onTap: () => context.go('/parent/calendar'),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            AppText('Full Calendar', variant: TextVariant.small, color: Palette.emerald[isDark ? 400 : 700], fontWeight: FontWeight.w700),
                            Icon(LucideIcons.arrowRight, size: 13, color: Palette.emerald[isDark ? 400 : 700]),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: c.border),
                Padding(
                  padding: const EdgeInsets.all(Spacing.lg),
                  child: d.recentAttendance.isNotEmpty
                      ? Column(
                          spacing: Spacing.sm,
                          children: [
                            for (final a in d.recentAttendance.take(5))
                              () {
                                final s = _att(a.status);
                                final label = a.lateLabel ?? a.status.name[0].toUpperCase() + a.status.name.substring(1);
                                return Container(
                                  padding: const EdgeInsets.all(Spacing.md),
                                  decoration: BoxDecoration(
                                    color: isDark ? c.surface : c.surface,
                                    borderRadius: BorderRadius.circular(Radii.lg),
                                    border: Border.all(color: c.border),
                                  ),
                                  child: Row(
                                    spacing: Spacing.sm,
                                    children: [
                                      Container(
                                        width: 34,
                                        height: 34,
                                        decoration: BoxDecoration(
                                          color: s.color.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Icon(s.icon, size: 16, color: s.color),
                                      ),
                                      Expanded(
                                        child: AppText(formatDisplayDate(a.date, 'EEEE, d MMM yyyy'), variant: TextVariant.body, fontWeight: FontWeight.w600),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: s.color.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(Radii.full),
                                          border: Border.all(color: s.color.withValues(alpha: 0.25)),
                                        ),
                                        child: AppText(label, variant: TextVariant.small, fontWeight: FontWeight.w800, color: s.color),
                                      ),
                                    ],
                                  ),
                                );
                              }(),
                          ],
                        )
                      : EmptyState(title: 'No recent attendance records', icon: Icon(LucideIcons.calendar, size: 26, color: c.mutedForeground)),
                ),
              ],
            ),
          ),

          // Recent Results
          AppCard(
            padded: false,
            radius: BorderRadius.circular(Radii.xxl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(Spacing.lg),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: Spacing.sm,
                        children: [
                          Container(width: 4, height: 20, decoration: BoxDecoration(color: Palette.blue[500], borderRadius: BorderRadius.circular(2))),
                          const AppText('Recent Exam Results', variant: TextVariant.heading, fontWeight: FontWeight.w800),
                        ],
                      ),
                      Tap(
                        onTap: () => context.go('/parent/results'),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            AppText('All Results', variant: TextVariant.small, color: Palette.blue[isDark ? 400 : 700], fontWeight: FontWeight.w700),
                            Icon(LucideIcons.arrowRight, size: 13, color: Palette.blue[isDark ? 400 : 700]),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: c.border),
                Padding(
                  padding: const EdgeInsets.all(Spacing.lg),
                  child: d.recentMarks.isNotEmpty
                      ? Column(
                          spacing: Spacing.sm,
                          children: [
                            for (final m in d.recentMarks)
                              () {
                                final total = _totalMarks(m);
                                final pct = (m.score / total) * 100;
                                final col = _scoreColor(pct);
                                final examName = m.exam?['name'];
                                final grade = pct >= 85 ? 'Grade A+' : pct >= 70 ? 'Grade A' : pct >= 55 ? 'Grade B' : 'Grade C';
                                return Container(
                                  padding: const EdgeInsets.all(Spacing.md),
                                  decoration: BoxDecoration(
                                    color: isDark ? c.surface : c.surface,
                                    borderRadius: BorderRadius.circular(Radii.lg),
                                    border: Border.all(color: c.border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 8),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  AppText(examName is String && examName.isNotEmpty ? examName : 'Exam Assessment', variant: TextVariant.label, fontWeight: FontWeight.w800, maxLines: 1),
                                                  AppText(grade, variant: TextVariant.caption, color: col, fontWeight: FontWeight.w700),
                                                ],
                                              ),
                                            ),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                              decoration: BoxDecoration(
                                                color: col.withValues(alpha: 0.12),
                                                borderRadius: BorderRadius.circular(Radii.full),
                                                border: Border.all(color: col.withValues(alpha: 0.25)),
                                              ),
                                              child: AppText('${_n(m.score)}/${_n(total)} (${pct.toStringAsFixed(0)}%)', variant: TextVariant.small, fontWeight: FontWeight.w800, color: col),
                                            ),
                                          ],
                                        ),
                                      ),
                                      _Bar(pct: pct, color: col, track: c.border, height: 7),
                                    ],
                                  ),
                                );
                              }(),
                          ],
                        )
                      : EmptyState(title: 'No recent exam results', icon: Icon(LucideIcons.bookOpen, size: 26, color: c.mutedForeground)),
                ),
              ],
            ),
          ),

          // Tuition fees card
          if (dues.totalDuePaise > 0)
            _AccentCard(
              accent: Palette.rose[500]!,
              border: c.cardBorder,
              color: c.card,
              shadow: ref.watch(perfProvider.select((p) => p.shadows)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: Spacing.md),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(LucideIcons.triangleAlert, size: 20, color: Palette.rose[600]),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppText('Tuition Dues Pending', variant: TextVariant.heading, color: isDark ? Palette.rose[200] : Palette.rose[800], fontWeight: FontWeight.w800),
                              AppText('${dues.unpaidMonths.length} unpaid month(s) • Total ${formatRupees(dues.totalDuePaise)}', variant: TextVariant.caption, color: Palette.rose[isDark ? 300 : 700]),
                            ],
                          ),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(Radii.full),
                          child: AppButton(
                            title: 'Pay with UPI',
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
            )
          else
            Container(
              padding: const EdgeInsets.all(Spacing.lg),
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(16, 185, 129, 0.08) : Palette.emerald[50],
                borderRadius: BorderRadius.circular(Radii.xxl),
                border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.25) : Palette.emerald[200]!),
              ),
              child: Row(
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100],
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(LucideIcons.circleCheckBig, size: 22, color: Palette.emerald[600]),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        AppText('Tuition Fees Fully Up-to-Date', variant: TextVariant.label, fontWeight: FontWeight.w800, color: Palette.emerald[isDark ? 300 : 800]),
                        AppText('All payments are cleared. Thank you for your continued support! 🎉', variant: TextVariant.caption, tone: TextTone.muted),
                      ],
                    ),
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
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : Palette.amber[50],
                    borderRadius: BorderRadius.circular(Radii.full),
                    border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Icon(LucideIcons.sparkles, size: 13, color: Palette.amber[500]),
                      AppText('PARENT ACADEMIC PORTAL', variant: TextVariant.small, color: Palette.amber[isDark ? 300 : 800], fontWeight: FontWeight.w800, fontSize: 10, style: const TextStyle(letterSpacing: 0.5)),
                    ],
                  ),
                ),
              ),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: kMaxFontScale,
                child: Text.rich(TextSpan(
                  text: 'Monitor ',
                  style: textStyleFor(TextVariant.title, c).copyWith(fontWeight: FontWeight.w800),
                  children: [
                    TextSpan(text: 'Progress', style: TextStyle(color: accent.primary, fontWeight: FontWeight.w900)),
                    const TextSpan(text: ' 🌟'),
                  ],
                )),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: AppText("Real-time updates on your child's attendance, marks, and tuition schedule", variant: TextVariant.caption, tone: TextTone.muted),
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

/// Selected child card with avatar, badges, and quick links
class ChildHeaderCard extends ConsumerWidget {
  final Profile student;
  final Color avatarColor;
  const ChildHeaderCard({super.key, required this.student, required this.avatarColor});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final issue = accountIssueOf(student);
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.xxl),
        border: Border.all(color: issue != null ? (isDark ? Palette.rose[400]!.withValues(alpha: 0.5) : Palette.rose[300]!) : c.cardBorder),
        boxShadow: ref.watch(perfProvider.select((p) => p.shadows)) ? Shadows.card : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.xxl),
        child: Stack(
          children: [
            AmbientOrb(
              top: -30,
              right: -30,
              size: 110,
              color: issue != null ? Palette.rose[500]! : avatarColor,
              opacity: isDark ? 0.16 : 0.08,
            ),
            Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    spacing: Spacing.md,
                    children: [
                      SizedBox(
                        width: 58,
                        height: 58,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Avatar(name: student.fullName, email: student.email, url: student.avatarUrl, size: 56),
                            Positioned(
                              right: -1,
                              bottom: -1,
                              child: Container(
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  color: issue != null ? Palette.rose[500] : Palette.emerald[500],
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: c.card, width: 2.5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: AppText(student.fullName ?? 'Student', variant: TextVariant.heading, fontWeight: FontWeight.w800, maxLines: 1),
                                ),
                                if (issue == null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50],
                                      borderRadius: BorderRadius.circular(Radii.full),
                                      border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 4,
                                      children: [
                                        Container(width: 5, height: 5, decoration: BoxDecoration(color: Palette.emerald[500], shape: BoxShape.circle)),
                                        AppText('Active Student', fontSize: 10, fontWeight: FontWeight.w800, color: Palette.emerald[isDark ? 300 : 700], maxLines: 1),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                            AppText(student.email, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                            if (issue != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: AppBadge(
                                  label: '${issue.label}: ${issue.reason}',
                                  tone: BadgeTone.destructive,
                                  icon: Icon(LucideIcons.triangleAlert, size: 12, color: Palette.rose[500]),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  // Quick child action buttons
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: AppButton(
                          title: 'Exam Results',
                          variant: ButtonVariant.outline,
                          size: ButtonSize.sm,
                          icon: const Icon(LucideIcons.award, size: 14),
                          onPressed: () => context.go('/parent/results'),
                        ),
                      ),
                      Expanded(
                        child: AppButton(
                          title: 'Tuition Schedule',
                          variant: ButtonVariant.outline,
                          size: ButtonSize.sm,
                          icon: const Icon(LucideIcons.calendar, size: 14),
                          onPressed: () => context.go('/parent/calendar'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Section card with accent marker
class _SectionCard extends ConsumerWidget {
  final String title;
  final Color accent;
  final Widget? right;
  final Widget child;
  const _SectionCard({required this.title, required this.accent, this.right, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      padded: false,
      radius: BorderRadius.circular(Radii.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(Spacing.lg),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Spacing.md,
              runSpacing: Spacing.xs,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Spacing.md,
                  children: [
                    Container(width: 5, height: 22, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3))),
                    Flexible(child: AppText(title, variant: TextVariant.heading, fontWeight: FontWeight.w800, maxLines: 1, style: const TextStyle(letterSpacing: -0.2))),
                  ],
                ),
                ?right,
              ],
            ),
          ),
          Padding(padding: const EdgeInsets.all(Spacing.lg), child: child),
        ],
      ),
    );
  }
}

/// Tappable action button for parent dashboard
class _ParentAction extends ConsumerWidget {
  final VoidCallback onTap;
  final String label;
  final IconData icon;
  final Color color, soft, border, ringColor;
  final String badge;
  final BadgeTone badgeTone;
  const _ParentAction({
    required this.onTap,
    required this.label,
    required this.icon,
    required this.color,
    required this.soft,
    required this.border,
    required this.ringColor,
    required this.badge,
    required this.badgeTone,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final b = badgeColors(badgeTone, isDark);
    return Semantics(
      button: true,
      label: '$label, $badge',
      child: Tap(
        onTap: onTap,
        child: Container(
          clipBehavior: Clip.antiAlias,
          constraints: const BoxConstraints(minHeight: 120),
          decoration: BoxDecoration(
            color: soft,
            borderRadius: BorderRadius.circular(Radii.xxl),
            border: Border.all(color: border),
            boxShadow: shadows ? Shadows.card : null,
          ),
          child: Stack(
            children: [
              AmbientOrb(top: -20, right: -20, size: 80, color: color, opacity: isDark ? 0.16 : 0.08),
              Padding(
                padding: const EdgeInsets.all(Spacing.md),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: BoxDecoration(
                            color: ringColor,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: border, width: 1.5),
                          ),
                          child: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(11), boxShadow: shadows ? Shadows.raised : null),
                            child: Icon(icon, size: 20, color: Palette.white),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: b.bg,
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(color: b.fg.withValues(alpha: 0.25)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              Container(width: 5, height: 5, decoration: BoxDecoration(color: b.fg, shape: BoxShape.circle)),
                              Flexible(child: AppText(badge, fontSize: 10, fontWeight: FontWeight.w800, color: b.fg, maxLines: 1)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Spacing.sm),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AppText(
                        label,
                        variant: TextVariant.label,
                        maxLines: 1,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Palette.slate[100] : Palette.slate[900],
                        style: const TextStyle(letterSpacing: -0.2),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Card with a 4px left accent border, rounded corners, optional card shadow.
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

/// Progress bar with a percentage-width fill.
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
