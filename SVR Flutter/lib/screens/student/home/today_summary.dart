/// Pure rules behind the dashboard's "Today" card and exam countdown: rows the dashboard already loaded in,
/// display-ready values out. No Flutter, no I/O.
library;

import '../../../lib/date_utils.dart';
import '../../../lib/tuition_dues.dart';

/// Whole IST days from [fromIso] to [toIso] (both `YYYY-MM-DD…`); UTC midnights so a DST phone never loses a day.
int daysBetween(String fromIso, String toIso) =>
    DateTime.parse('${toIso.substring(0, 10)}T00:00:00Z').difference(DateTime.parse('${fromIso.substring(0, 10)}T00:00:00Z')).inDays;

String dayLabel(int days) => days <= 0
    ? 'today'
    : days == 1
    ? 'tomorrow'
    : 'in $days days';

String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

/// The next exam (exams table) or test paper, whichever is sooner; an exam wins a tie.
class NextExam {
  /// Study-plan id: the exam id, or `paper-<id>` for a test paper.
  final String planId;
  final String title;
  final String date;
  final int days;
  final bool isExam;
  final String? description;
  final String? subject;
  const NextExam({required this.planId, required this.title, required this.date, required this.days, required this.isExam, this.description, this.subject});

  String get when => dayLabel(days);
}

/// [exams]: `{id, name, description, exam_date, batch:{subject}}`; [tests]: `{id, title, description, test_date}`.
NextExam? nextExam({required List<Map<String, dynamic>> exams, required List<Map<String, dynamic>> tests, required String todayIso}) {
  NextExam? best;
  void consider(NextExam e) {
    if (e.days < 0) return;
    if (best == null || e.date.compareTo(best!.date) < 0) best = e;
  }

  for (final e in exams) {
    final date = _str(e['exam_date']);
    final id = _str(e['id']?.toString());
    if (date == null || id == null) continue;
    consider(
      NextExam(
        planId: id,
        title: _str(e['name']) ?? 'Exam',
        date: date.substring(0, 10),
        days: daysBetween(todayIso, date),
        isExam: true,
        description: _str(e['description']),
        subject: _str(_map(e['batch'])?['subject']),
      ),
    );
  }
  for (final t in tests) {
    final date = _str(t['test_date']);
    final id = _str(t['id']?.toString());
    if (date == null || id == null) continue;
    consider(
      NextExam(
        planId: 'paper-$id',
        title: _str(t['title']) ?? 'Test paper',
        date: date.substring(0, 10),
        days: daysBetween(todayIso, date),
        isExam: false,
        description: _str(t['description']),
      ),
    );
  }
  return best;
}

/// Unsubmitted homework whose due day (IST) is today or tomorrow, soonest first.
List<Map<String, dynamic>> homeworkDueSoon(List<Map<String, dynamic>> homework, Set<String> submittedIds, String todayIso) {
  final tomorrow = addDaysIST(1, todayIso);
  final out = <({String day, Map<String, dynamic> row})>[];
  for (final h in homework) {
    if (submittedIds.contains(h['id'])) continue;
    final due = _str(h['due_date']);
    if (due == null) continue;
    final day = formatDateIST(due);
    if (day == todayIso || day == tomorrow) out.add((day: day, row: h));
  }
  out.sort((a, b) => a.day.compareTo(b.day));
  return [for (final e in out) e.row];
}

/// This month's fee when it is still unpaid (not paid, verifying, exempt or before joining), else null.
/// [rows]: this month's `payments` rows. JSON-shaped (`{month, amount?}`) so it rides in the dashboard cache.
Map<String, dynamic>? feeDueThisMonth(String? studentCreatedAt, List<Map<String, dynamic>> rows, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final dues = computeStudentDues(studentCreatedAt, rows, n.year);
  final m = dues.months.where((s) => s.month == n.month).firstOrNull;
  if (m == null || (m.status != MonthStatus.due && m.status != MonthStatus.overdue)) return null;
  final amount = (m.paymentRecord?['amount'] as num?)?.toInt() ?? 0;
  return {'month': m.monthName, if (amount > 0) 'amount': amount};
}

class TodayClass {
  final String name, time;
  const TodayClass(this.name, this.time);
}

class TodaySummary {
  final String? holiday;
  final List<TodayClass> classes;
  final int homeworkCount;
  final List<String> homeworkTitles;
  final NextExam? next;
  final String? feeMonth;
  final int? feeAmountPaise;
  const TodaySummary({
    this.holiday,
    this.classes = const [],
    this.homeworkCount = 0,
    this.homeworkTitles = const [],
    this.next,
    this.feeMonth,
    this.feeAmountPaise,
  });

  bool get isEmpty => holiday == null && classes.isEmpty && homeworkCount == 0 && next == null && feeMonth == null;
}

/// [classes]: the dashboard's `todayClasses` rows (`name`, `schedule_time`); [holidayReason] non-null on a holiday
/// (then no classes are listed); [dueSoon]: [homeworkDueSoon]; [fee]: [feeDueThisMonth].
TodaySummary buildTodaySummary({
  required List<Map<String, dynamic>> classes,
  String? holidayReason,
  required List<Map<String, dynamic>> dueSoon,
  required List<Map<String, dynamic>> exams,
  required List<Map<String, dynamic>> tests,
  Map<String, dynamic>? fee,
  required String todayIso,
}) => TodaySummary(
  holiday: holidayReason,
  classes: holidayReason != null
      ? const []
      : [
          for (final c in classes)
            if (_str(c['name']) case final name?) TodayClass(name, _str(c['schedule_time']) ?? 'Time TBD'),
        ],
  homeworkCount: dueSoon.length,
  homeworkTitles: [for (final h in dueSoon.take(2)) _str(h['title']) ?? 'Homework'],
  next: nextExam(exams: exams, tests: tests, todayIso: todayIso),
  feeMonth: _str(fee?['month']),
  feeAmountPaise: (fee?['amount'] as num?)?.toInt(),
);
