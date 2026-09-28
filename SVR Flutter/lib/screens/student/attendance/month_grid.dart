/// Read-only month calendar on the student Attendance screen: present / late / absent per day, approved leave,
/// month totals and rate. One month-bounded, narrow query per month (cached per month); the paged history
/// list below it is unchanged.
library;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart';
import '../../../lib/haptics.dart';
import '../../../models/attendance.dart';
import '../../../models/enums.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'attendance_data.dart';

typedef YearMonth = ({int year, int month});

String _pad2(int n) => n.toString().padLeft(2, '0');

/// "2026-09".
String monthKey(YearMonth m) => '${m.year}-${_pad2(m.month)}';

/// The month [todayIso] (YYYY-MM-DD, IST) falls in and the [n] − 1 before it, newest first.
List<YearMonth> lastMonths(String todayIso, [int n = 12]) {
  final y = int.parse(todayIso.substring(0, 4)), m = int.parse(todayIso.substring(5, 7));
  return [for (var i = 0; i < n; i++) (year: y - ((12 - m + i) ~/ 12), month: (m - 1 - i) % 12 + 1)];
}

/// First and last calendar day of [m] as YYYY-MM-DD (dates, not instants: `attendance.date` is a DATE).
({String start, String end}) monthBounds(YearMonth m) => (start: '${monthKey(m)}-01', end: '${monthKey(m)}-${_pad2(DateTime.utc(m.year, m.month + 1, 0).day)}');

/// Approved leave ranges (`start_date`, `end_date`) → the days of [m] they cover.
Set<String> leaveDaysIn(List<Map<String, dynamic>> leaves, YearMonth m) {
  final b = monthBounds(m);
  final out = <String>{};
  for (final l in leaves) {
    final s = DateTime.tryParse('${l['start_date']}'), e = DateTime.tryParse('${l['end_date']}');
    if (s == null || e == null) continue;
    // ponytail: day-by-day walk, fine for the 60-day cap the table enforces.
    for (var d = DateTime.utc(s.year, s.month, s.day); !d.isAfter(DateTime.utc(e.year, e.month, e.day)); d = d.add(const Duration(days: 1))) {
      final iso = '${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';
      if (iso.compareTo(b.start) >= 0 && iso.compareTo(b.end) <= 0) out.add(iso);
    }
  }
  return out;
}

/// A day with several sessions (two batches) shows its worst: absent, then late, then present.
AttendanceStatus dayStatus(List<Attendance> sessions) => sessions.any((a) => a.status == AttendanceStatus.absent)
    ? AttendanceStatus.absent
    : sessions.any((a) => a.status == AttendanceStatus.late)
    ? AttendanceStatus.late
    : AttendanceStatus.present;

class MonthSummary {
  final Map<String, List<Attendance>> byDay;
  final int present, late, absent;
  final Set<String> leave;
  const MonthSummary({required this.byDay, required this.present, required this.late, required this.absent, required this.leave});
  int get total => present + late + absent;

  /// (present + late) / sessions, 0–100 rounded — the same rule as the screen's overall rate; null without sessions.
  int? get rate => total == 0 ? null : ((present + late) / total * 100).round();
}

MonthSummary summariseMonth(List<Attendance> rows, Set<String> leave) {
  final byDay = <String, List<Attendance>>{};
  var p = 0, l = 0, a = 0;
  for (final r in rows) {
    (byDay[r.date] ??= []).add(r);
    switch (r.status) {
      case AttendanceStatus.present:
        p++;
      case AttendanceStatus.late:
        l++;
      case AttendanceStatus.absent:
        a++;
    }
  }
  return MonthSummary(byDay: byDay, present: p, late: l, absent: a, leave: leave);
}

class _MonthData {
  final String key;
  final List<Map<String, dynamic>> rows;
  final List<String> leave;
  const _MonthData(this.key, this.rows, this.leave);
  Map<String, dynamic> toJson() => {'key': key, 'rows': rows, 'leave': leave};
  factory _MonthData.fromJson(Map<String, dynamic> j) => _MonthData(
    j['key'] as String,
    [for (final r in (j['rows'] as List?) ?? const []) Map<String, dynamic>.from(r as Map)],
    [for (final d in (j['leave'] as List?) ?? const []) d.toString()],
  );
}

/// Two requests in one wave: the month's sessions (with late minutes when the column exists) and approved
/// leave overlapping it. Leave degrades to none when `leave_requests` is not deployed or refused by RLS; a
/// dropped connection still fails the load so the cached month stays on screen.
Future<_MonthData> _loadMonth(String uid, YearMonth m) async {
  final b = monthBounds(m);
  final r = await Future.wait<List<Map<String, dynamic>>>([
    withLateMinutes(
      (late) => supabase
          .from('attendance')
          .select('id, student_id, batch_id, date, status$late, batch:batches(name)')
          .eq('student_id', uid)
          .gte('date', b.start)
          .lte('date', b.end)
          .order('date', ascending: true),
    ),
    supabase
        .from('leave_requests')
        .select('start_date, end_date')
        .eq('student_id', uid)
        .eq('status', 'approved')
        .lte('start_date', b.end)
        .gte('end_date', b.start)
        .then((v) => v, onError: (Object e) => e is PostgrestException ? const <Map<String, dynamic>>[] : throw e),
  ]);
  return _MonthData('$uid:${monthKey(m)}', r[0], leaveDaysIn(r[1], m).toList()..sort());
}

({Color color, IconData icon, String label}) _look(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => (color: Palette.emerald[600]!, icon: LucideIcons.check, label: 'Present'),
  AttendanceStatus.late => (color: Palette.amber[600]!, icon: LucideIcons.clock, label: 'Late'),
  AttendanceStatus.absent => (color: Palette.rose[600]!, icon: LucideIcons.x, label: 'Absent'),
};

final _leaveColor = Palette.violet[500]!;
const _weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const _monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// Month picker (this month and the 11 before it) + calendar + totals; tap a day for its sessions.
class StudentAttendanceMonthCard extends HookConsumerWidget {
  final String uid;
  const StudentAttendanceMonthCard({super.key, required this.uid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final today = getTodayIST();
    final months = useMemoized(() => lastMonths(today), [today.substring(0, 7)]);
    final idx = useState(0);
    final month = months[idx.value.clamp(0, months.length - 1)];
    final key = '$uid:${monthKey(month)}';
    final picked = useState<String?>(null);
    final q = useAsyncData<_MonthData>(
      () => _loadMonth(uid, month),
      cacheKey: 'student-attendance-month:$key',
      keys: [key],
      encode: (v) => v.toJson(),
      decode: (j) => _MonthData.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final data = q.data?.key == key ? q.data : null;
    final summary = useMemoized(() => data == null ? null : summariseMonth([for (final r in data.rows) Attendance.fromJson(r)], data.leave.toSet()), [data]);

    void step(int delta) {
      final next = idx.value - delta;
      if (next < 0 || next >= months.length) return;
      haptics.selection();
      picked.value = null;
      idx.value = next;
    }

    final title = '${_monthNames[month.month - 1]} ${month.year}';
    Widget body;
    if (summary == null) {
      body = q.error != null ? ErrorState(error: q.error, onRetry: q.refetch, title: 'Could not load $title') : const SkeletonCard(lines: 6);
    } else {
      final s = summary;
      final day = picked.value;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AttendanceMonthCalendar(month: month, summary: s, today: today, selected: day, onPick: (d) => picked.value = picked.value == d ? null : d),
          if (day != null) _DayDetail(day: day, sessions: s.byDay[day] ?? const [], onLeave: s.leave.contains(day)),
          _MonthTotals(summary: s),
          if (s.total == 0 && s.leave.isEmpty)
            AppText(
              idx.value == 0 ? 'No classes marked yet this month. Days fill in as your tutor takes attendance.' : 'No classes were marked in $title.',
              variant: TextVariant.caption,
              tone: TextTone.muted,
              textAlign: TextAlign.center,
            ),
        ],
      );
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            children: [
              AppIconButton(
                label: 'Previous month',
                onPressed: idx.value < months.length - 1 ? () => step(-1) : null,
                icon: Icon(LucideIcons.chevronLeft, size: 20, color: idx.value < months.length - 1 ? c.foreground : c.border),
              ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: AppText(title, variant: TextVariant.heading, fontWeight: FontWeight.w800, maxLines: 1),
                  ),
                ),
              ),
              AppIconButton(
                label: 'Next month',
                onPressed: idx.value > 0 ? () => step(1) : null,
                icon: Icon(LucideIcons.chevronRight, size: 20, color: idx.value > 0 ? c.foreground : c.border),
              ),
            ],
          ),
          body,
        ],
      ),
    );
  }
}

/// Weekday header + 7-column grid (Sunday first, as the parent calendar). Public so layout tests can pump it.
class AttendanceMonthCalendar extends ConsumerWidget {
  final YearMonth month;
  final MonthSummary summary;
  final String today;
  final String? selected;
  final ValueChanged<String> onPick;
  const AttendanceMonthCalendar({super.key, required this.month, required this.summary, required this.today, this.selected, required this.onPick});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final days = DateTime.utc(month.year, month.month + 1, 0).day;
    final lead = DateTime.utc(month.year, month.month, 1).weekday % 7; // Sunday = 0
    final prefix = monthKey(month);
    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.xs,
        children: [
          Row(
            children: [
              for (final d in _weekdays)
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: AppText(d, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center, maxLines: 1),
                  ),
                ),
            ],
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, mainAxisSpacing: 4, crossAxisSpacing: 4),
            itemCount: lead + days,
            itemBuilder: (_, i) {
              if (i < lead) return const SizedBox.shrink();
              final n = i - lead + 1;
              final iso = '$prefix-${_pad2(n)}';
              final sessions = summary.byDay[iso];
              final look = sessions == null ? null : _look(dayStatus(sessions));
              final leave = summary.leave.contains(iso);
              final color = look?.color ?? (leave ? _leaveColor : null);
              final isSel = selected == iso;
              final label = [
                '$n ${_monthNames[month.month - 1]}',
                if (sessions != null)
                  for (final a in sessions) a.lateLabel ?? _look(a.status).label,
                if (leave) 'On leave',
                if (sessions == null && !leave) 'No class',
              ].join(', ');
              return Semantics(
                key: ValueKey(iso),
                button: true,
                selected: isSel,
                label: label,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onPick(iso),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: color != null ? color.withValues(alpha: 0.16) : c.muted,
                      border: Border.all(
                        color: isSel ? c.primary : (color?.withValues(alpha: 0.35) ?? (iso == today ? c.primary.withValues(alpha: 0.5) : c.border)),
                        width: isSel ? 2 : 1,
                      ),
                      borderRadius: BorderRadius.circular(Radii.sm),
                    ),
                    child: ExcludeSemantics(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 1,
                          children: [
                            AppText('$n', variant: TextVariant.small, fontWeight: iso == today ? FontWeight.w800 : FontWeight.w500),
                            if (look != null)
                              Icon(look.icon, size: 13, color: look.color)
                            else if (leave)
                              Icon(LucideIcons.palmtree, size: 13, color: _leaveColor),
                          ],
                        ),
                      ),
                    ),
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

class _DayDetail extends ConsumerWidget {
  final String day;
  final List<Attendance> sessions;
  final bool onLeave;
  const _DayDetail({required this.day, required this.sessions, required this.onLeave});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    Widget line(Color color, IconData icon, String text) => Row(
      spacing: Spacing.sm,
      children: [
        Icon(icon, size: 16, color: color),
        Expanded(child: AppText(text, variant: TextVariant.caption, maxLines: 2)),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.xs,
        children: [
          AppText(formatDisplayDate(day), variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 1),
          for (final a in sessions)
            () {
              final l = _look(a.status);
              final batch = a.batch?['name'] as String?;
              return line(l.color, l.icon, '${batch?.isNotEmpty == true ? '$batch · ' : ''}${a.lateLabel ?? l.label}');
            }(),
          if (onLeave) line(_leaveColor, LucideIcons.palmtree, 'On approved leave'),
          if (sessions.isEmpty && !onLeave) line(c.mutedForeground, LucideIcons.calendarOff, 'No class marked on this day'),
        ],
      ),
    );
  }
}

class _MonthTotals extends ConsumerWidget {
  final MonthSummary summary;
  const _MonthTotals({required this.summary});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = summary;
    final parts = [
      (label: 'Present', n: s.present, color: Palette.emerald[600]!),
      (label: 'Late', n: s.late, color: Palette.amber[600]!),
      (label: 'Absent', n: s.absent, color: Palette.rose[600]!),
      (label: 'Leave', n: s.leave.length, color: _leaveColor),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Row(
          children: [
            Expanded(child: AppText('Sessions this month · ${s.total}', variant: TextVariant.label, maxLines: 2)),
            AppText(
              s.rate == null ? '—' : '${s.rate}%',
              variant: TextVariant.heading,
              color: s.rate == null ? c.mutedForeground : (s.rate! >= 75 ? Palette.emerald[600] : Palette.amber[600]),
              fontWeight: FontWeight.w800,
            ),
          ],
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
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: p.color, shape: BoxShape.circle),
                  ),
                  AppText('${p.label} ${p.n}', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
