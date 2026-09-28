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
import 'isolates.dart' show runHeavy;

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

/// `.in()` lists stay under ~7 KB of URL: a centre-wide roster is split and the chunks read in parallel.
const _inChunk = 200;

List<List<String>> _chunks(List<String> ids) => [for (var i = 0; i < ids.length; i += _inChunk) ids.sublist(i, i + _inChunk > ids.length ? ids.length : i + _inChunk)];

/// [_all] per id chunk ([ids] null = unscoped, one query). Rows of one student stay in one chunk, in query order.
Future<List<_Row>> _allIn(List<String>? ids, PostgrestTransformBuilder<List<_Row>> Function(List<String>? chunk, int from, int to) build) async {
  if (ids == null) return _all((f, t) => build(null, f, t));
  final parts = await Future.wait([for (final c in _chunks(ids)) _all((f, t) => build(c, f, t))]);
  return [for (final p in parts) ...p];
}

int _dayDiff(String from, String to) =>
    ((DateTime.parse('${to}T00:00:00Z').millisecondsSinceEpoch - DateTime.parse('${from}T00:00:00Z').millisecondsSinceEpoch) / 86400000).round();

/// Pass studentIds to scope (tutor); omit to scan every active enrollment (admin).
Future<List<StudentRisk>> loadChurnRisk([List<String>? studentIds]) async {
  if (studentIds != null && studentIds.isEmpty) return [];
  final today = getTodayIST();
  final d21 = getDaysAgoIST(21);
  final d42 = getDaysAgoIST(42);
  // Tutor rosters are scoped by student id (chunked); admin (studentIds null) reads what RLS allows, unscoped.
  PostgrestFilterBuilder<List<_Row>> scoped(PostgrestFilterBuilder<List<_Row>> q, List<String>? chunk) => chunk != null ? q.inFilter('student_id', chunk) : q;

  final enrollments = await _allIn(studentIds, (c, f, t) => scoped(supabase.from('enrollments').select('student_id, batch_id').eq('is_active', true), c).range(f, t));
  final ids = studentIds ?? enrollments.map((e) => e['student_id'] as String).toSet().toList();
  if (ids.isEmpty) return [];
  final batchIds = enrollments.map((e) => e['batch_id'] as String).toSet().toList();
  final nowIso = DateTime.now().toUtc().toIso8601String();

  final results = await Future.wait<List<_Row>>([
    _allIn(studentIds, (c, f, t) => scoped(supabase.from('attendance').select('student_id, date, status').gte('date', d42).lte('date', today), c).range(f, t)),
    batchIds.isNotEmpty
        ? _allIn(batchIds, (c, f, t) => supabase
            .from('homework')
            .select('id, batch_id, student_id, due_date')
            .eq('homework_type', 'write')
            .inFilter('batch_id', c!)
            .gte('due_date', '${d42}T00:00:00+05:30')
            .lte('due_date', nowIso)
            .range(f, t))
        : Future.value(<_Row>[]),
    _allIn(studentIds, (c, f, t) => scoped(supabase.from('marks').select('student_id, score, updated_at, exam:exam_id(total_marks)').gte('updated_at', '${getDaysAgoIST(120)}T00:00:00+05:30'), c)
        .order('updated_at', ascending: false)
        .range(f, t)),
    _allIn(studentIds, (c, f, t) => scoped(supabase.from('payments').select('student_id, due_date, month, year').eq('status', 'pending'), c).range(f, t)).catchError((_) => <_Row>[]),
  ]);
  final attendance = results[0], homework = results[1], marks = results[2], payments = results[3];

  // Submissions per homework chunk, chunks in parallel (they were one sequential round trip each).
  final hwIds = homework.map((h) => h['id'] as String).toList();
  final subParts = await Future.wait([
    for (final chunk in _chunks(hwIds))
      // Homework-id chunks already bound the read; the student scope only narrows it for tutors with small rosters.
      _all((f, t) => scoped(supabase.from('homework_submissions').select('homework_id, student_id').inFilter('homework_id', chunk), studentIds != null && studentIds.length <= _inChunk ? studentIds : null).range(f, t)),
  ]);
  final submitted = <String>{for (final rows in subParts) for (final r in rows) '${r['homework_id']}:${r['student_id']}'};

  final inputs = ChurnInputs(ids: ids, enrollments: enrollments, attendance: attendance, homework: homework, submitted: submitted, marks: marks, payments: payments, today: today, d21: d21);
  return _scoreOffThread(inputs, attendance.length + homework.length + marks.length + payments.length + submitted.length);
}

/// Everything [scoreChurnRisk] needs: plain lists/maps, so it can cross to a background isolate.
class ChurnInputs {
  final List<String> ids;
  final List<Map<String, dynamic>> enrollments, attendance, homework, marks, payments;
  /// `'<homeworkId>:<studentId>'` for every submission.
  final Set<String> submitted;
  final String today, d21;
  const ChurnInputs({required this.ids, required this.enrollments, required this.attendance, required this.homework, required this.submitted, required this.marks, required this.payments, required this.today, required this.d21});
}

// Top-level so the isolate closure captures only [inputs] (a closure inside loadChurnRisk would drag the query
// builders along). Row count × ~48 bytes approximates the work against the budget's isolate threshold.
Future<List<StudentRisk>> _scoreOffThread(ChurnInputs inputs, int rows) => runHeavy(() => scoreChurnRisk(inputs), size: rows * 48);

/// Pure scoring over already-fetched rows (unit-testable; runs in an isolate for big centres).
List<StudentRisk> scoreChurnRisk(ChurnInputs x) {
  final ids = x.ids, enrollments = x.enrollments, attendance = x.attendance, homework = x.homework, marks = x.marks, payments = x.payments, submitted = x.submitted;
  final today = x.today, d21 = x.d21;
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
  final attBy = byStudent(attendance);
  final marksBy = byStudent(marks);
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
    final due = [...(hwByStudent[id] ?? const <_Row>[]), ...batches.expand((b) => hwByBatch[b] ?? const <_Row>[])];
    mergeSort(due, compare: (a, b) => (b['due_date'] as String).compareTo(a['due_date'] as String));
    var missed = 0;
    for (final h in due) {
      if (submitted.contains('${h['id']}:$id')) break;
      missed++;
    }
    if (missed >= 2) {
      flags.add(RiskFlag.homework);
      reasons.add('$missed homework missed in a row');
    }

    final latest = (marksBy[id] ?? const <_Row>[]).firstOrNull;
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
