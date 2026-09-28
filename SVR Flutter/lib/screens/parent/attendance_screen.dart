import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../models/attendance.dart';
import '../../models/enums.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../student/attendance/attendance_data.dart' show withLateMinutes;
import 'components/read_only_notice.dart';
import 'components/student_selector.dart';
import 'hooks/use_linked_students.dart';

String _monthKeyOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

class _MonthData {
  final String key;
  final List<Attendance> rows; // `batch:batches(name)` embed on `.batch`
  const _MonthData(this.key, this.rows);
  Map<String, dynamic> toJson() => {'key': key, 'rows': rows.map((r) => r.raw).toList()};
  factory _MonthData.fromJson(Map<String, dynamic> j) =>
      _MonthData(j['key'] as String, ((j['rows'] as List?) ?? const []).map((e) => Attendance.fromJson((e as Map).cast<String, dynamic>())).toList());
}

Future<_MonthData> _loadMonth(String studentId, DateTime month) async {
  final data = await withLateMinutes((late) => supabase
      .from('attendance')
      .select('id, student_id, batch_id, date, status, notes$late, batch:batches(name)')
      .eq('student_id', studentId)
      .gte('date', getStartOfMonthIST(month))
      .lte('date', getEndOfMonthIST(month))
      .order('date', ascending: true));
  return _MonthData('$studentId:${_monthKeyOf(month)}', data.map(Attendance.fromJson).toList());
}

({Color color, IconData icon, String label}) _status(AttendanceStatus s) => switch (s) {
      AttendanceStatus.present => (color: Palette.green[500]!, icon: LucideIcons.circleCheckBig, label: 'Present'),
      AttendanceStatus.absent => (color: Palette.red[500]!, icon: LucideIcons.circleX, label: 'Absent'),
      AttendanceStatus.late => (color: Palette.amber[500]!, icon: LucideIcons.clock, label: 'Late'),
    };

const _weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

// Built once: DateFormat parses its pattern on construction.
final _monthTitle = DateFormat('MMMM y');

class ParentAttendanceScreen extends HookConsumerWidget {
  const ParentAttendanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ls = useLinkedStudents(ref);
    final month = useState(DateTime.now());
    final sid = ls.selectedId;
    final key = '$sid:${_monthKeyOf(month.value)}';
    final q = useAsyncData<_MonthData>(
      () => _loadMonth(sid!, month.value),
      cacheKey: 'parent-attendance:${ls.uid}:$key',
      keys: [key],
      enabled: sid != null,
      encode: (v) => v.toJson(),
      decode: (j) => _MonthData.fromJson((j as Map).cast<String, dynamic>()),
    );
    final rows = q.data?.key == key ? q.data!.rows : null;
    Future<void> refresh() async {
      await Future.wait([ls.refresh(), q.refresh()]);
    }

    void stepMonth(int delta) => month.value = DateTime(month.value.year, month.value.month + delta, 1);

    Widget grid() {
      if (rows == null) return q.error != null ? ErrorState(error: q.error, onRetry: q.refetch) : const SkeletonCard(lines: 6);
      return AttendanceMonthGrid(month: month.value, rows: rows);
    }

    final present = rows?.where((a) => a.status == AttendanceStatus.present).length ?? 0;
    final absent = rows?.where((a) => a.status == AttendanceStatus.absent).length ?? 0;
    final late = rows?.where((a) => a.status == AttendanceStatus.late).length ?? 0;
    final total = rows?.length ?? 0;
    final rate = total > 0 ? (present / total) * 100 : 0.0;

    return AppScreen(
      refreshing: ls.refreshing || q.refreshing,
      onRefresh: refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: const Color.fromRGBO(34, 197, 94, 0.15), borderRadius: BorderRadius.circular(Radii.md)),
                child: Icon(LucideIcons.calendar, size: 24, color: Palette.green[500]),
              ),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('Attendance Records', variant: TextVariant.title),
                    AppText("View your child's attendance history", variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
            ],
          ),
          StudentSelector(students: ls.students, value: ls.selectedId, onChange: ls.select),
          if (ls.loading && ls.students.isEmpty)
            const LoadingState()
          else if (ls.error != null && ls.students.isEmpty)
            ErrorState(error: ls.error, onRetry: ls.refetch)
          else if (sid == null)
            const NoStudentsLinked()
          else ...[
            StatGrid(children: [
              StatTile(label: 'Present', value: present, color: Palette.green[500], icon: Icon(LucideIcons.circleCheckBig, size: 20, color: Palette.green[500])),
              StatTile(label: 'Absent', value: absent, color: Palette.red[500], icon: Icon(LucideIcons.circleX, size: 20, color: Palette.red[500])),
              StatTile(label: 'Late', value: late, color: Palette.amber[500], icon: Icon(LucideIcons.clock, size: 20, color: Palette.amber[500])),
              StatTile(label: 'Rate', value: '${rate.toStringAsFixed(1)}%', color: Palette.blue[500], icon: Icon(LucideIcons.calendar, size: 20, color: Palette.blue[500])),
            ]),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: Spacing.md),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        AppIconButton(label: 'Previous month', onPressed: () => stepMonth(-1), icon: Icon(LucideIcons.chevronLeft, size: 20, color: c.foreground)),
                        Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: AppText(_monthTitle.format(month.value), variant: TextVariant.heading, maxLines: 1))),
                        AppIconButton(label: 'Next month', onPressed: () => stepMonth(1), icon: Icon(LucideIcons.chevronRight, size: 20, color: c.foreground)),
                      ],
                    ),
                  ),
                  grid(),
                  // How late, per day: the grid cell only has room for the clock icon.
                  if (rows != null && rows.any((a) => (a.lateMinutes ?? 0) > 0 && a.status == AttendanceStatus.late))
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.xs,
                        children: [
                          for (final a in rows)
                            if ((a.lateMinutes ?? 0) > 0 && a.status == AttendanceStatus.late)
                              Row(
                                spacing: Spacing.sm,
                                children: [
                                  Icon(LucideIcons.clock, size: 14, color: Palette.amber[500]),
                                  Expanded(child: AppText(formatDisplayDate(a.date, 'EEE, d MMM'), variant: TextVariant.small, maxLines: 1)),
                                  AppText(a.lateLabel!, variant: TextVariant.small, color: Palette.amber[600], fontWeight: FontWeight.w700, maxLines: 1),
                                ],
                              ),
                        ],
                      ),
                    ),
                  Container(
                    margin: const EdgeInsets.only(top: Spacing.md),
                    padding: const EdgeInsets.only(top: Spacing.md),
                    decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: Spacing.lg,
                      runSpacing: Spacing.xs,
                      children: [
                        for (final k in AttendanceStatus.values)
                          () {
                            final s = _status(k);
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [Icon(s.icon, size: 14, color: s.color), AppText(s.label, variant: TextVariant.small, tone: TextTone.muted)],
                            );
                          }(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const ReadOnlyNotice(text: 'This is a read-only view. Contact the tuition center for any attendance corrections.'),
          ],
        ],
      ),
    );
  }
}

/// Weekday header + 7-column month grid. Cells are squares (~33 dp on a 320 dp phone), so the day number
/// and status icon shrink to fit at large text scales instead of overflowing.
class AttendanceMonthGrid extends ConsumerWidget {
  final DateTime month;
  final List<Attendance> rows;
  const AttendanceMonthGrid({super.key, required this.month, required this.rows});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final year = month.year;
    final m = month.month;
    final daysInMonth = DateTime(year, m + 1, 0).day;
    final lead = DateTime(year, m, 1).weekday % 7; // JS getDay(): Sunday = 0
    final byDate = {for (final a in rows) a.date: a.status};
    final cells = <({int day, AttendanceStatus? status})?>[for (var i = 0; i < lead; i++) null];
    for (var day = 1; day <= daysInMonth; day++) {
      cells.add((day: day, status: byDate['$year-${m.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}']));
    }
    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.xs),
            child: Row(
              children: [
                for (final d in _weekdays)
                  Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: AppText(d, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center, maxLines: 1))),
              ],
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, mainAxisSpacing: 4, crossAxisSpacing: 4),
            itemCount: cells.length,
            itemBuilder: (_, i) {
              final cell = cells[i];
              if (cell == null) return const SizedBox.shrink();
              final s = cell.status != null ? _status(cell.status!) : null;
              return Container(
                key: ValueKey(cell.day),
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: s != null ? s.color.withValues(alpha: 0.2) : c.muted,
                  border: Border.all(color: s != null ? s.color.withValues(alpha: 0.3) : c.border),
                  borderRadius: BorderRadius.circular(Radii.sm),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      AppText('${cell.day}', variant: TextVariant.small),
                      if (s != null) Icon(s.icon, size: 14, color: s.color),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
