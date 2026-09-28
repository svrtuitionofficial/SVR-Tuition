import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/badges/badge_chips.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/haptics.dart';
import '../../lib/my_batches.dart';
import '../../lib/progress_stats.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'attendance/attendance_data.dart' show loadAttendanceCounts;
import 'results/results_data.dart' show numStr;

typedef _Row = Map<String, dynamic>;

List<_Row> _rows(Object? v) => [for (final e in (v as List?) ?? const []) Map<String, dynamic>.from(e as Map)];

Future<_Row> _loadHomework(String sid) async {
  final batchIds = [for (final e in await studentEnrollmentRows(sid)) e['batch_id'] as String];
  if (batchIds.isEmpty) return {'homework': const [], 'submissions': const []};
  final r = await Future.wait([
    supabase.from('homework').select('id, due_date, student_id').inFilter('batch_id', batchIds).not('due_date', 'is', null).order('due_date', ascending: false),
    // Every submission of this student (same query as the dashboard) instead of an `in (...)` list of homework ids.
    supabase.from('homework_submissions').select('homework_id, submitted_at').eq('student_id', sid),
  ]);
  return {'homework': r[0], 'submissions': r[1]};
}

Future<List<_Row>> _loadMarks(String sid) => supabase.from('marks').select('id, score, exam:exams(name, total_marks, exam_date)').eq('student_id', sid);

// The rates and this month's badges only look back 90 days; the all-time present/late/absent totals are HEAD
// counts, so years of attendance rows no longer cross the wire on every open.
Future<List<_Row>> _loadAttendance(String sid) => supabase.from('attendance').select('date, status').eq('student_id', sid).gte('date', getDaysAgoIST(90));

/// Homework streak, marks over time and attendance. [studentId] null = the signed-in student; a parent passes
/// a linked child's id (each section fails on its own if RLS refuses one of the reads).
class StudentProgressScreen extends HookConsumerWidget {
  final String? studentId;
  const StudentProgressScreen({super.key, this.studentId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(profileProvider.select((p) => p?.id));
    final sid = studentId ?? me ?? '';
    final today = getTodayIST();
    // Next-step buttons in the empty states lead into the student's own screens; a parent viewing a child gets none.
    final own = studentId == null || studentId == me;

    final hw = useAsyncData<_Row>(() => _loadHomework(sid), cacheKey: 'progress-homework:$sid', keys: [sid], enabled: sid.isNotEmpty, decode: (j) => Map<String, dynamic>.from(j as Map));
    final marks = useAsyncData<List<_Row>>(() => _loadMarks(sid), cacheKey: 'progress-marks:$sid', keys: [sid], enabled: sid.isNotEmpty, decode: _rows);
    final att = useAsyncData<List<_Row>>(() => _loadAttendance(sid), cacheKey: 'progress-attendance:v2:$sid', keys: [sid], enabled: sid.isNotEmpty, decode: _rows);
    final totals = useAsyncData<Map<String, dynamic>>(
      () => loadAttendanceCounts(sid).then((n) => {'present': n.present, 'late': n.late, 'absent': n.absent}),
      cacheKey: 'progress-attendance-counts:$sid',
      keys: [sid],
      enabled: sid.isNotEmpty,
      decode: (j) => Map<String, dynamic>.from(j as Map),
    );

    final streak = useMemoized(() => hw.data == null ? null : homeworkStreak(_rows(hw.data!['homework']), _rows(hw.data!['submissions']), studentId: sid, todayIso: today), [hw.data, sid, today]);
    final series = useMemoized(() => marks.data == null ? null : marksSeries(marks.data!), [marks.data]);
    final t = totals.data;
    final attendance = useMemoized(
      () => att.data == null || t == null
          ? null
          : attendanceProgress(att.data!, todayIso: today, totals: (present: (t['present'] as num).toInt(), late: (t['late'] as num).toInt(), absent: (t['absent'] as num).toInt())),
      [att.data, t, today],
    );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Progress'),
      body: AppScreen(
        onRefresh: () => Future.wait([hw.refresh(), marks.refresh(), att.refresh(), totals.refresh()]),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            StudentBadgesSection(studentId: sid, homeworkStreak: streak?.current, attendance: att.data),
            const SectionHeader(title: 'Homework streak', subtitle: 'Assignments handed in by the end of their due day'),
            Reveal(
              child: DataState<HomeworkStreak>(
                loading: hw.loading,
                error: hw.error,
                data: streak,
                onRetry: hw.refetch,
                loader: const SkeletonCard(),
                isEmpty: (s) => s.total == 0,
                empty: EmptyState(
                  title: 'No homework due yet',
                  description: 'Your streak starts with the first assignment you hand in on time.',
                  icon: Icon(LucideIcons.flame, size: 26, color: Palette.amber[500]),
                  action: own ? () => context.go('/student/homework') : null,
                  actionLabel: 'Open homework',
                ),
                builder: (s) => HomeworkStreakSection(streak: s),
              ),
            ),
            const SectionHeader(title: 'Marks over time', subtitle: 'Percentage in each exam, oldest to newest'),
            Reveal(
              delay: 50,
              child: DataState<List<ExamPoint>>(
                loading: marks.loading,
                error: marks.error,
                data: series,
                onRetry: marks.refetch,
                loader: const SkeletonCard(lines: 5),
                empty: EmptyState(
                  title: 'No marks yet',
                  description: 'Exam scores appear here once your tutor grades them.',
                  action: own ? () => context.push('/student/exams') : null,
                  actionLabel: 'See upcoming exams',
                ),
                builder: (p) => AppCard(child: MarksChart(points: p)),
              ),
            ),
            const SectionHeader(title: 'Attendance'),
            Reveal(
              delay: 100,
              child: DataState<AttendanceProgress>(
                loading: att.loading || totals.loading,
                error: att.error ?? totals.error,
                data: attendance,
                onRetry: () => Future.wait([att.refetch(), totals.refetch()]),
                loader: const SkeletonCard(),
                isEmpty: (a) => a.total == 0,
                empty: EmptyState(
                  title: 'No sessions yet',
                  description: 'Attendance appears once your first class is marked.',
                  action: own ? () => context.push('/student/calendar') : null,
                  actionLabel: 'Open calendar',
                ),
                builder: (a) => AttendanceProgressSection(summary: a),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HomeworkStreakSection extends StatelessWidget {
  final HomeworkStreak streak;
  const HomeworkStreakSection({super.key, required this.streak});

  @override
  Widget build(BuildContext context) {
    final s = streak;
    return StatGrid(children: [
      StatTile(
        label: 'Current streak',
        value: s.current,
        color: Palette.amber[600],
        icon: Icon(LucideIcons.flame, size: 20, color: Palette.amber[600]),
        sub: s.current > 0 && s.current == s.best ? 'Personal best' : null,
      ),
      StatTile(label: 'Best streak', value: s.best, color: Palette.violet[600], icon: Icon(LucideIcons.trophy, size: 20, color: Palette.violet[600])),
      StatTile(label: 'On-time rate', value: '${s.onTimeRate}%', color: Palette.emerald[600], icon: Icon(LucideIcons.clock, size: 20, color: Palette.emerald[600]), sub: '${s.onTime} of ${s.total} on time'),
    ]);
  }
}

class AttendanceProgressSection extends ConsumerWidget {
  final AttendanceProgress summary;
  const AttendanceProgressSection({super.key, required this.summary});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final a = summary;
    String pct(int? v) => v == null ? '—' : '$v%';
    final parts = [
      (label: 'Present', n: a.present, color: Palette.emerald[500]!),
      (label: 'Late', n: a.late, color: Palette.amber[500]!),
      (label: 'Absent', n: a.absent, color: Palette.rose[500]!),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        StatGrid(children: [
          StatTile(label: 'Last 30 days', value: pct(a.rate30), icon: Icon(LucideIcons.calendarCheck, size: 20, color: c.primary), sub: a.rate30 == null ? 'No sessions' : null),
          StatTile(label: 'Last 90 days', value: pct(a.rate90), icon: Icon(LucideIcons.trendingUp, size: 20, color: c.primary), sub: a.rate90 == null ? 'No sessions' : null),
        ]),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              AppText('All sessions · ${a.total}', variant: TextVariant.label),
              Semantics(
                label: '${a.present} present, ${a.late} late, ${a.absent} absent',
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.full),
                  child: SizedBox(
                    height: 10,
                    child: Row(children: [for (final p in parts) if (p.n > 0) Expanded(flex: p.n, child: ColoredBox(color: p.color))]),
                  ),
                ),
              ),
              Wrap(
                spacing: Spacing.lg,
                runSpacing: Spacing.xs,
                children: [
                  for (final p in parts)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Container(width: 8, height: 8, decoration: BoxDecoration(color: p.color, shape: BoxShape.circle)),
                        AppText('${p.label} ${p.n}', variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Percentage per exam as a line chart (0–100 %), dashed average, tap a point for its exam below.
class MarksChart extends HookConsumerWidget {
  final List<ExamPoint> points;
  final double height;
  const MarksChart({super.key, required this.points, this.height = 180});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final n = points.length;
    final selected = useState(n - 1);
    // A refresh that adds an exam jumps the selection to the new latest point.
    useEffect(() {
      selected.value = n - 1;
      return null;
    }, [n]);
    final pcts = useMemoized(() => [for (final x in points) x.percentage], [points]);
    final summary = seriesSummary(points);
    if (summary == null) return const SizedBox.shrink();
    final sel = selected.value.clamp(0, n - 1);
    final p = points[sel];
    final avgColor = Palette.amber[500]!;
    void select(int i) {
      if (i == sel) return;
      haptics.selection();
      selected.value = i;
    }

    String describe(ExamPoint x) => '${x.name}, ${x.percentage.round()}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Wrap(
          spacing: Spacing.md,
          runSpacing: Spacing.xs,
          children: [
            _Legend(color: c.primary, label: 'Latest ${summary.latest}%'),
            _Legend(color: avgColor, label: 'Average ${summary.average}%', dashed: true),
          ],
        ),
        Semantics(
          slider: true,
          label: 'Marks chart, $n exam${n == 1 ? '' : 's'}. Average ${summary.average}%, latest ${summary.latest}%',
          value: describe(p),
          increasedValue: sel < n - 1 ? describe(points[sel + 1]) : null,
          decreasedValue: sel > 0 ? describe(points[sel - 1]) : null,
          onIncrease: sel < n - 1 ? () => select(sel + 1) : null,
          onDecrease: sel > 0 ? () => select(sel - 1) : null,
          child: LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => select(nearestIndex((d.localPosition.dx - _MarksPainter.padL) / (box.maxWidth - _MarksPainter.padL - _MarksPainter.padR), n)),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(box.maxWidth, height),
                  painter: _MarksPainter(
                    pcts: pcts,
                    selected: sel,
                    average: summary.average.toDouble(),
                    line: c.primary,
                    grid: c.border,
                    label: c.mutedForeground,
                    avg: avgColor,
                    surface: c.card,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                  ),
                ),
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg)),
          child: Row(
            spacing: Spacing.md,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(p.name, variant: TextVariant.label, maxLines: 2),
                    AppText('${numStr(p.score)}/${numStr(p.total)}${p.date != null ? ' · ${formatDisplayDate(p.date)}' : ''}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                  ],
                ),
              ),
              AppText('${p.percentage.round()}%', variant: TextVariant.heading, color: c.primary, fontWeight: FontWeight.w800),
            ],
          ),
        ),
      ],
    );
  }
}

class _Legend extends ConsumerWidget {
  final Color color;
  final String label;
  final bool dashed;
  const _Legend({required this.color, required this.label, this.dashed = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: [for (var i = 0; i < (dashed ? 3 : 1); i++) Container(width: dashed ? 4 : 14, height: 3, color: color)]),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted),
        ],
      );
}

class _MarksPainter extends CustomPainter {
  static const padL = 36.0, padR = 14.0, padT = 22.0, padB = 8.0;
  final List<double> pcts;
  final int selected;
  final double average;
  final Color line, grid, label, avg, surface;
  final TextScaler textScaler;
  const _MarksPainter({required this.pcts, required this.selected, required this.average, required this.line, required this.grid, required this.label, required this.avg, required this.surface, required this.textScaler});

  TextPainter _text(String s, Color color, {FontWeight weight = FontWeight.w500, double size = 10}) =>
      TextPainter(text: TextSpan(text: s, style: TextStyle(fontSize: size, color: color, fontWeight: weight)), textDirection: TextDirection.ltr, textScaler: textScaler)..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final n = pcts.length;
    final w = size.width - padL - padR;
    final h = size.height - padT - padB;
    if (n == 0 || w <= 0 || h <= 0) return;
    double yOf(double v) => padT + chartY(v) * h;
    Offset at(int i) => Offset(padL + chartX(i, n) * w, yOf(pcts[i]));

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final v in const [0, 50, 100]) {
      final y = yOf(v.toDouble());
      canvas.drawLine(Offset(padL, y), Offset(size.width - padR, y), gridPaint);
      final t = _text('$v%', label);
      t.paint(canvas, Offset(padL - t.width - 6, y - t.height / 2));
    }

    final avgPaint = Paint()
      ..color = avg
      ..strokeWidth = 1.5;
    final ay = yOf(average);
    for (var x = padL; x < size.width - padR; x += 8) {
      canvas.drawLine(Offset(x, ay), Offset((x + 4).clamp(padL, size.width - padR), ay), avgPaint);
    }

    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    if (n > 1) {
      final path = Path()..moveTo(at(0).dx, at(0).dy);
      for (var i = 1; i < n; i++) {
        path.lineTo(at(i).dx, at(i).dy);
      }
      canvas.drawPath(path, stroke);
    }

    final fill = Paint()..color = line;
    final ring = Paint()..color = surface;
    for (var i = 0; i < n; i++) {
      final o = at(i);
      if (i == selected) {
        canvas.drawCircle(o, 7, fill);
        canvas.drawCircle(o, 3.5, ring);
      } else {
        canvas.drawCircle(o, n > 24 ? 2.5 : 4, fill);
      }
    }

    // Value label over the newest point, kept inside the plot horizontally.
    final last = at(n - 1);
    final t = _text('${pcts.last.round()}%', line, weight: FontWeight.w700, size: 11);
    final lx = (last.dx - t.width / 2).clamp(0.0, size.width - t.width);
    t.paint(canvas, Offset(lx, (last.dy - t.height - 9).clamp(0.0, size.height - t.height)));
  }

  @override
  bool shouldRepaint(_MarksPainter old) =>
      old.pcts != pcts || old.selected != selected || old.average != average || old.line != line || old.grid != grid || old.label != label || old.avg != avg || old.surface != surface || old.textScaler != textScaler;
}
