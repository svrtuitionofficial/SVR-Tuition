/// Dropout / churn early-warning heuristic shared by admin Analytics and tutor Batches.
/// A student is flagged on any of:
///  - attendance: last 3 weeks dropped >20 points vs the 3 weeks before, or is under 50%
///  - homework:   2+ most recent written homework in a row not submitted
///  - scores:     latest test below 40%
///  - fees:       a pending fee overdue by more than 15 days
/// RLS scopes what each role can read, so a tutor simply sees fewer inputs (e.g. no fee flag without the tutor payments policy).
library;

import 'package:collection/collection.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/supabase.dart';
import 'date_utils.dart';

enum RiskFlag { attendance, homework, scores, fees }

class StudentRisk {
  final String studentId;
  final List<RiskFlag> flags;
  final List<String> reasons;
  const StudentRisk({required this.studentId, required this.flags, required this.reasons});
}

typedef _Row = Map<String, dynamic>;

const _page = 1000;
const _deadlineDay = 10; // default due day when a fee row has no due_date (matches backend reminders)

Future<List<_Row>> _all(PostgrestTransformBuilder<List<_Row>> Function(int from, int to) build) async {
  final rows = <_Row>[];
  for (var from = 0;; from += _page) {
    final data = await build(from, from + _page - 1);
    rows.addAll(data);
    if (data.length < _page) return rows;
  }
}

int _dayDiff(String from, String to) =>
    ((DateTime.parse('${to}T00:00:00Z').millisecondsSinceEpoch - DateTime.parse('${from}T00:00:00Z').millisecondsSinceEpoch) / 86400000).round();

/// Pass studentIds to scope (tutor); omit to scan every active enrollment (admin).
Future<List<StudentRisk>> loadChurnRisk([List<String>? studentIds]) async {
  if (studentIds != null && studentIds.isEmpty) return [];
  final today = getTodayIST();
  final d21 = getDaysAgoIST(21);
  final d42 = getDaysAgoIST(42);
  // ponytail: .in() lists are fine for a tutor's roster; chunk them if one tutor ever has several hundred students.
  PostgrestFilterBuilder<List<_Row>> scoped(PostgrestFilterBuilder<List<_Row>> q) => studentIds != null ? q.inFilter('student_id', studentIds) : q;

  final enrollments = await _all((f, t) => scoped(supabase.from('enrollments').select('student_id, batch_id').eq('is_active', true)).order('id').range(f, t));
  final ids = studentIds ?? enrollments.map((e) => e['student_id'] as String).toSet().toList();
  if (ids.isEmpty) return [];
  final batchIds = enrollments.map((e) => e['batch_id'] as String).toSet().toList();

  final results = await Future.wait<List<_Row>>([
    _all((f, t) => scoped(supabase.from('attendance').select('student_id, date, status').gte('date', d42).lte('date', today)).order('id').range(f, t)),
    batchIds.isNotEmpty
        ? _all((f, t) => supabase
            .from('homework')
            .select('id, batch_id, student_id, due_date')
            .eq('homework_type', 'write')
            .inFilter('batch_id', batchIds)
            .gte('due_date', '${d42}T00:00:00+05:30')
            .lte('due_date', DateTime.now().toUtc().toIso8601String())
            .order('id').range(f, t))
        : Future.value(<_Row>[]),
    _all((f, t) => scoped(supabase.from('marks').select('student_id, score, updated_at, exam:exam_id(total_marks)').gte('updated_at', '${getDaysAgoIST(120)}T00:00:00+05:30'))
        .order('updated_at', ascending: false)
        .order('id').range(f, t)),
    _all((f, t) => scoped(supabase.from('payments').select('student_id, due_date, month, year').eq('status', 'pending')).order('id').range(f, t)).catchError((_) => <_Row>[]),
  ]);
  final attendance = results[0], homework = results[1], marks = results[2], payments = results[3];

  final submitted = <String>{};
  final hwIds = homework.map((h) => h['id'] as String).toList();
  // Keep at most three chunks in flight, with sequential pagination inside each.
  for (final group in hwIds.slices(600)) {
    await Future.wait(group.slices(200).map((chunk) async {
      final rows = await _all((f, t) => scoped(supabase.from('homework_submissions').select('homework_id, student_id').inFilter('homework_id', chunk)).order('id').range(f, t));
      for (final r in rows) {
        submitted.add('${r['homework_id']}:${r['student_id']}');
      }
    }));
  }

  final batchesOf = <String, Set<String>>{};
  for (final e in enrollments) {
    (batchesOf[e['student_id'] as String] ??= <String>{}).add(e['batch_id'] as String);
  }
  Map<String, List<_Row>> byStudent(List<_Row> rows) {
    final m = <String, List<_Row>>{};
    for (final r in rows) {
      (m[r['student_id'] as String] ??= []).add(r);
    }
    return m;
  }

  // Index homework once instead of filtering the full list per student (O(students x homework) on a 3-year dataset).
  final hwByStudent = <String, List<_Row>>{};
  final hwByBatch = <String, List<_Row>>{};
  for (final h in homework) {
    final key = h['student_id'] != null ? hwByStudent : hwByBatch;
    final id = (h['student_id'] ?? h['batch_id']) as String;
    (key[id] ??= []).add(h);
  }
  int newestFirst(_Row a, _Row b) => (b['due_date'] as String).compareTo(a['due_date'] as String);
  for (final rows in hwByBatch.values) {
    mergeSort(rows, compare: newestFirst);
  }
  final attBy = byStudent(attendance);
  final latestByStudent = <String, _Row>{};
  for (final row in marks) {
    latestByStudent.putIfAbsent(row['student_id'] as String, () => row);
  }
  final payBy = byStudent(payments);

  final result = <StudentRisk>[];
  for (final id in ids) {
    final flags = <RiskFlag>[];
    final reasons = <String>[];

    final att = attBy[id] ?? const [];
    double? rate(List<_Row> rows) => rows.isNotEmpty ? rows.where((a) => a['status'] != 'absent').length / rows.length : null;
    final recentRows = att.where((a) => (a['date'] as String).compareTo(d21) >= 0).toList();
    final recent = rate(recentRows);
    final prior = rate(att.where((a) => (a['date'] as String).compareTo(d21) < 0).toList());
    if (recent != null && prior != null && recentRows.length >= 2 && prior - recent > 0.2) {
      flags.add(RiskFlag.attendance);
      reasons.add('Attendance ${(recent * 100).round()}% (was ${(prior * 100).round()}%)');
    } else if (recent != null && recentRows.length >= 3 && recent < 0.5) {
      flags.add(RiskFlag.attendance);
      reasons.add('Attendance ${(recent * 100).round()}% last 3 weeks');
    }

    final batches = batchesOf[id] ?? const <String>{};
    final List<_Row> due;
    if (batches.length == 1 && !hwByStudent.containsKey(id)) {
      due = hwByBatch[batches.single] ?? const [];
    } else {
      due = [...?hwByStudent[id], ...batches.expand((b) => hwByBatch[b] ?? const <_Row>[])];
      mergeSort(due, compare: newestFirst);
    }
    var missed = 0;
    for (final h in due) {
      if (submitted.contains('${h['id']}:$id')) break;
      missed++;
    }
    if (missed >= 2) {
      flags.add(RiskFlag.homework);
      reasons.add('$missed homework missed in a row');
    }

    final latest = latestByStudent[id];
    final totalMarks = latest == null ? null : ((latest['exam'] as Map?)?['total_marks'] as num?);
    if (totalMarks != null && totalMarks != 0) {
      final pct = (((latest!['score'] as num?) ?? 0) / totalMarks * 100).round();
      if (pct < 40) {
        flags.add(RiskFlag.scores);
        reasons.add('Last test $pct%');
      }
    }

    final overdueDays = (payBy[id] ?? const <_Row>[]).fold<int>(0, (max, p) {
      final rawDue = p['due_date'] as String?;
      final year = p['year'] as num?, month = p['month'] as num?;
      final dueDate = rawDue != null && rawDue.isNotEmpty
          ? rawDue.substring(0, rawDue.length < 10 ? rawDue.length : 10)
          : (year != null && year != 0 && month != null && month != 0 ? '${year.toInt()}-${month.toInt().toString().padLeft(2, '0')}-$_deadlineDay' : null);
      final d = dueDate != null ? _dayDiff(dueDate, today) : 0;
      return d > max ? d : max;
    });
    if (overdueDays > 15) {
      flags.add(RiskFlag.fees);
      reasons.add('Fee overdue $overdueDays days');
    }

    if (flags.isNotEmpty) result.add(StudentRisk(studentId: id, flags: flags, reasons: reasons));
  }
  mergeSort(result, compare: (a, b) => b.flags.length - a.flags.length);
  return result;
}
