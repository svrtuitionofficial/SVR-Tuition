/// Pure maths behind the student Progress screen: homework streaks, marks-over-time series (plus the chart's
/// 0..1 geometry) and attendance windows. No Flutter, no I/O — rows come in as the JSON Supabase returns.
library;

import 'date_utils.dart';

String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
num? _num(Object? v) => v is num ? v : (v is String ? num.tryParse(v) : null);

// ---------------------------------------------------------------- homework streak

class HomeworkStreak {
  /// Most-recent consecutive assignments handed in by the end of their due day (IST).
  final int current;
  final int best;
  final int onTime;
  /// Assignments that count: due on/before today (IST), minus ones due today that are still open.
  final int total;
  const HomeworkStreak({this.current = 0, this.best = 0, this.onTime = 0, this.total = 0});

  /// 0–100, rounded; 0 when nothing has come due yet.
  int get onTimeRate => total == 0 ? 0 : (onTime / total * 100).round();
}

/// [homework]: `{id, due_date, student_id}` rows; [submissions]: `{homework_id, submitted_at}` rows.
/// Undated homework and homework assigned to a different student are ignored. An assignment due today
/// without a submission is still open, so it neither counts nor breaks the streak.
HomeworkStreak homeworkStreak(List<Map<String, dynamic>> homework, List<Map<String, dynamic>> submissions, {required String studentId, required String todayIso}) {
  final submittedDay = <String, String>{};
  for (final s in submissions) {
    final id = _str(s['homework_id']);
    final at = _str(s['submitted_at']);
    if (id != null && at != null) submittedDay[id] = formatDateIST(at);
  }
  final due = <({String day, bool onTime})>[];
  for (final h in homework) {
    final target = _str(h['student_id']);
    if (target != null && target != studentId) continue;
    final raw = _str(h['due_date']);
    if (raw == null) continue;
    final day = formatDateIST(raw);
    if (day.isEmpty || day.compareTo(todayIso) > 0) continue;
    final sub = submittedDay[_str(h['id']) ?? ''];
    final onTime = sub != null && sub.compareTo(day) <= 0;
    if (!onTime && day == todayIso) continue;
    due.add((day: day, onTime: onTime));
  }
  due.sort((a, b) => b.day.compareTo(a.day));
  var current = 0;
  while (current < due.length && due[current].onTime) {
    current++;
  }
  var best = 0, run = 0, onTime = 0;
  for (final d in due) {
    if (d.onTime) {
      onTime++;
      run++;
      if (run > best) best = run;
    } else {
      run = 0;
    }
  }
  return HomeworkStreak(current: current, best: best, onTime: onTime, total: due.length);
}

// ---------------------------------------------------------------- marks over time

class ExamPoint {
  final String name;
  final String? date;
  final num score;
  final num total;
  final double percentage;
  const ExamPoint({required this.name, required this.date, required this.score, required this.total, required this.percentage});
}

/// `marks.select('score, exam:exams(name, total_marks, exam_date)')` rows → one point per exam, oldest first.
/// A missing/zero total counts as 100 (same rule as the Results screen); rows without a score or exam are skipped.
List<ExamPoint> marksSeries(List<Map<String, dynamic>> rows) {
  final out = <ExamPoint>[];
  for (final m in rows) {
    final raw = m['exam'];
    final exam = raw is List ? (raw.isNotEmpty ? raw.first : null) : raw;
    final score = _num(m['score']);
    if (exam is! Map || score == null) continue;
    final t = _num(exam['total_marks']);
    final total = t == null || t == 0 ? 100 : t;
    out.add(ExamPoint(name: _str(exam['name']) ?? 'Exam', date: _str(exam['exam_date']), score: score, total: total, percentage: score / total * 100));
  }
  // Undated exams go last; the sort is stable, so equal dates keep their query order.
  out.sort((a, b) => (a.date ?? '9999').compareTo(b.date ?? '9999'));
  return out;
}

/// Rounded average and latest percentage; null for an empty series.
({int average, int latest})? seriesSummary(List<ExamPoint> points) {
  if (points.isEmpty) return null;
  final sum = points.fold<double>(0, (a, p) => a + p.percentage);
  return (average: (sum / points.length).round(), latest: points.last.percentage.round());
}

/// Chart x as a 0..1 fraction: a single point sits in the middle, otherwise evenly spaced edge to edge.
double chartX(int i, int n) => n <= 1 ? 0.5 : i / (n - 1);

/// Chart y as a 0..1 fraction from the top (100 % → 0, 0 % → 1). Out-of-range data is clamped to the plot.
double chartY(double percentage) => 1 - percentage.clamp(0, 100) / 100;

/// Index of the point closest to a tap at fraction [fx] across the plot.
int nearestIndex(double fx, int n) => n <= 1 ? 0 : (fx.clamp(0.0, 1.0) * (n - 1)).round();

// ---------------------------------------------------------------- attendance

class AttendanceProgress {
  /// (present + late) / sessions in the window, 0–100 rounded; null when the window has no sessions.
  final int? rate30;
  final int? rate90;
  final int present, late, absent;
  const AttendanceProgress({this.rate30, this.rate90, this.present = 0, this.late = 0, this.absent = 0});
  int get total => present + late + absent;
}

/// [rows]: `attendance.select('date, status')`. Windows are inclusive of today and [days] days back (IST),
/// matching the parent dashboard's `gte('date', getDaysAgoIST(30))`. Late counts as attended, as on the
/// Attendance screen's rate. [totals] (whole-history HEAD counts) replaces the row tallies, so [rows] only has
/// to cover the 90-day window.
AttendanceProgress attendanceProgress(List<Map<String, dynamic>> rows, {required String todayIso, ({int present, int late, int absent})? totals}) {
  int? rate(int days) {
    final from = addDaysIST(-days, todayIso);
    var n = 0, came = 0;
    for (final r in rows) {
      final d = _str(r['date']);
      if (d == null || d.compareTo(from) < 0 || d.compareTo(todayIso) > 0) continue;
      n++;
      if (r['status'] == 'present' || r['status'] == 'late') came++;
    }
    return n == 0 ? null : (came / n * 100).round();
  }

  return AttendanceProgress(
    rate30: rate(30),
    rate90: rate(90),
    present: totals?.present ?? rows.where((r) => r['status'] == 'present').length,
    late: totals?.late ?? rows.where((r) => r['status'] == 'late').length,
    absent: totals?.absent ?? rows.where((r) => r['status'] == 'absent').length,
  );
}
