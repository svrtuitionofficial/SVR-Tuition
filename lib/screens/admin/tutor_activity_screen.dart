import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/retry.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart' show perfProvider;
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/whatsapp.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart' hide formatDateISO;
import 'components/paged_select.dart';

// Port of web src/app/admin/tutor-activity/page.tsx + components/admin/insights/tutor-activity.ts, extended into a
// ranked scorecard: register compliance against the batch schedule, grading turnaround (graded_at − submitted_at),
// doubt first-response time (doubts.first_response_at − created_at) and batch average marks.

typedef DbRow = Map<String, dynamic>;

// ---------------------------------------------------------------- pure logic

/// Weekdays (DateTime.monday..sunday) from batches.schedule {"days": ["monday", "wed", ...]}; empty = no schedule.
Set<int> scheduleWeekdays(Object? schedule) {
  const names = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  final days = schedule is Map ? schedule['days'] : null;
  if (days is! List) return const {};
  return {
    for (final d in days)
      if (d is String && d.trim().length >= 3 && names.contains(d.trim().toLowerCase().substring(0, 3))) names.indexOf(d.trim().toLowerCase().substring(0, 3)) + 1,
  };
}

int _weekday(String ymd) => DateTime.utc(int.parse(ymd.substring(0, 4)), int.parse(ymd.substring(5, 7)), int.parse(ymd.substring(8, 10))).weekday;

/// The [days] calendar dates ending at [today] (YYYY-MM-DD), oldest first.
List<String> periodDates(String today, int days) {
  final end = DateTime.utc(int.parse(today.substring(0, 4)), int.parse(today.substring(5, 7)), int.parse(today.substring(8, 10)));
  return [for (var i = days - 1; i >= 0; i--) formatDateISO(end.subtract(Duration(days: i)))];
}

/// Class days a register was due. With a schedule: every scheduled weekday in the period before today (today only
/// once marked, the class may be later). Without one (web fallback): days the centre took attendance on a weekday
/// this batch met at least once.
// ponytail: holidays are not modelled; a closed centre day on a scheduled weekday reads as missed.
Set<String> dueDays({required Set<int> weekdays, required Set<String> marked, required Set<String> centreDays, required List<String> period, required String today}) {
  if (weekdays.isNotEmpty) {
    return {for (final d in period) if (weekdays.contains(_weekday(d)) && (d.compareTo(today) < 0 || marked.contains(d))) d};
  }
  final meets = {for (final d in marked) _weekday(d)};
  return {for (final d in {...centreDays, ...marked}) if (meets.contains(_weekday(d))) d};
}

double? median(List<double> xs) {
  if (xs.isEmpty) return null;
  final s = [...xs]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// 1 at or below [good], 0 at or beyond [bad], linear between.
double _ramp(double v, double good, double bad) => ((bad - v) / (bad - good)).clamp(0.0, 1.0);

typedef ScoreParts = ({int? score, double? attendance, double? grading, double? doubts, double? marks});

/// Score weights (sum 100). Each part is 0..1; a part with no data is left out and the rest re-weighted, so a tutor
/// with no doubts in the period is scored on registers, grading and marks alone. No parts at all → null score.
///  * attendance 40 — registers saved ÷ class days due.
///  * grading 25    — 0.7 × turnaround (median ≤ 24 h → 1, ≥ 7 days → 0) + 0.3 × backlog (0 → 1, ≥ 20 waiting → 0).
///  * doubts 20     — 0.7 × first reply (median ≤ 4 h → 1, ≥ 48 h → 0) + 0.3 × open (0 → 1, ≥ 10 open → 0).
///  * marks 15      — batch average marks %.
const scoreWeights = (attendance: 40, grading: 25, doubts: 20, marks: 15);

ScoreParts scoreTutor({double? compliance, double? gradingHours, int toGrade = 0, double? responseHours, int openDoubts = 0, double? marksPct}) {
  double blend(double? speed, double backlog) => speed == null ? backlog : 0.7 * speed + 0.3 * backlog;
  final backlog = 1 - math.min(toGrade, 20) / 20;
  final grading = gradingHours == null && toGrade == 0 ? null : blend(gradingHours == null ? null : _ramp(gradingHours, 24, 168), backlog);
  final open = 1 - math.min(openDoubts, 10) / 10;
  final doubts = responseHours == null && openDoubts == 0 ? null : blend(responseHours == null ? null : _ramp(responseHours, 4, 48), open);
  final marks = marksPct == null ? null : (marksPct / 100).clamp(0.0, 1.0);
  final attendance = compliance?.clamp(0.0, 1.0);
  var sum = 0.0, weight = 0;
  for (final (part, w) in [(attendance, scoreWeights.attendance), (grading, scoreWeights.grading), (doubts, scoreWeights.doubts), (marks, scoreWeights.marks)]) {
    if (part == null) continue;
    sum += part * w;
    weight += w;
  }
  return (score: weight == 0 ? null : (sum / weight * 100).round(), attendance: attendance, grading: grading, doubts: doubts, marks: marks);
}

enum ScoreBand { good, fair, low, none }

ScoreBand scoreBand(int? score) => score == null ? ScoreBand.none : score >= 80 ? ScoreBand.good : score >= 60 ? ScoreBand.fair : ScoreBand.low;

class BatchScore {
  final String id, name;
  final int students, due, marked, toGrade, openDoubts;
  final double? marksPct;
  const BatchScore({required this.id, required this.name, required this.students, required this.due, required this.marked, required this.toGrade, required this.openDoubts, this.marksPct});
  int get missed => due - marked;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'students': students, 'due': due, 'marked': marked, 'to_grade': toGrade, 'open_doubts': openDoubts, 'marks_pct': marksPct};
  factory BatchScore.fromJson(Map j) => BatchScore(
        id: j['id'] as String,
        name: j['name'] as String,
        students: j['students'] as int,
        due: j['due'] as int,
        marked: j['marked'] as int,
        toGrade: j['to_grade'] as int,
        openDoubts: j['open_doubts'] as int,
        marksPct: (j['marks_pct'] as num?)?.toDouble(),
      );
}

class TutorScore {
  final String id, name, email;
  final String? phone, lastActive;
  final bool active;
  final List<BatchScore> batches;
  /// Registers this tutor saved (a batch on a day counts once).
  final int students, sheets, homework, tests, graded;
  /// null = attendance_checkins / doubt_replies not readable.
  final int? qrSaves, manualSaves, doubtsAnswered;
  final double? gradingHours, responseHours, marksPct;
  const TutorScore({
    required this.id,
    required this.name,
    required this.email,
    this.phone,
    this.lastActive,
    required this.active,
    required this.batches,
    required this.students,
    required this.sheets,
    required this.homework,
    required this.tests,
    required this.graded,
    this.qrSaves,
    this.manualSaves,
    this.doubtsAnswered,
    this.gradingHours,
    this.responseHours,
    this.marksPct,
  });

  int get due => batches.fold(0, (a, b) => a + b.due);
  int get marked => batches.fold(0, (a, b) => a + b.marked);
  int get toGrade => batches.fold(0, (a, b) => a + b.toGrade);
  int get openDoubts => batches.fold(0, (a, b) => a + b.openDoubts);
  int get idleBatches => batches.where((b) => b.marked == 0 && b.due == 0 && b.students > 0).length;
  /// Registers saved ÷ class days due; a batch with students and no register at all (no schedule to infer from) reads 0.
  double? get compliance => due > 0 ? marked / due : idleBatches > 0 ? 0 : null;
  ScoreParts get parts => scoreTutor(compliance: compliance, gradingHours: gradingHours, toGrade: toGrade, responseHours: responseHours, openDoubts: openDoubts, marksPct: marksPct);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'phone': phone,
        'last_active': lastActive,
        'active': active,
        'batches': [for (final b in batches) b.toJson()],
        'students': students,
        'sheets': sheets,
        'homework': homework,
        'tests': tests,
        'graded': graded,
        'qr': qrSaves,
        'manual': manualSaves,
        'answered': doubtsAnswered,
        'grading_hours': gradingHours,
        'response_hours': responseHours,
        'marks_pct': marksPct,
      };

  factory TutorScore.fromJson(Map j) => TutorScore(
        id: j['id'] as String,
        name: j['name'] as String,
        email: j['email'] as String,
        phone: j['phone'] as String?,
        lastActive: j['last_active'] as String?,
        active: j['active'] == true,
        batches: [for (final b in j['batches'] as List) BatchScore.fromJson(b as Map)],
        students: j['students'] as int,
        sheets: j['sheets'] as int,
        homework: j['homework'] as int,
        tests: j['tests'] as int,
        graded: j['graded'] as int,
        qrSaves: j['qr'] as int?,
        manualSaves: j['manual'] as int?,
        doubtsAnswered: j['answered'] as int?,
        gradingHours: (j['grading_hours'] as num?)?.toDouble(),
        responseHours: (j['response_hours'] as num?)?.toDouble(),
        marksPct: (j['marks_pct'] as num?)?.toDouble(),
      );
}

/// Raw rows of one period. Nullable lists = optional source not available (table not migrated / not readable).
class ScorecardInput {
  /// [attendance]: rows with marked_by / created_at. With [registers] set they only credit tutors (a sample
  /// is enough); without it they also define the class days marked (the full period's rows).
  final List<DbRow> tutors, batchTutors, batches, enrollments, attendance;
  /// One row per register saved {batch_id, date} (batch_attendance_summary); null = derive from [attendance].
  final List<DbRow>? registers;
  final List<DbRow>? checkins, replies, doubts, exams;
  /// {kind: 'homework'|'test', by}
  final List<DbRow> created;
  final List<String> pendingBatchIds;
  /// {by, at, submitted_at?}
  final List<DbRow> graded;
  final String today;
  final int days;
  const ScorecardInput({
    required this.tutors,
    required this.batchTutors,
    required this.batches,
    required this.enrollments,
    required this.attendance,
    this.registers,
    this.checkins,
    this.replies,
    this.doubts,
    this.exams,
    this.created = const [],
    this.pendingBatchIds = const [],
    this.graded = const [],
    required this.today,
    required this.days,
  });

  int get size => attendance.length + (registers?.length ?? 0) + enrollments.length + graded.length + (doubts?.length ?? 0) + (exams?.length ?? 0) * 10;
}

double? _hoursBetween(Object? from, Object? to) {
  final a = from is String ? DateTime.tryParse(from) : null;
  final b = to is String ? DateTime.tryParse(to) : null;
  if (a == null || b == null || b.isBefore(a)) return null;
  return b.difference(a).inMinutes / 60;
}

Map<String, int> _tally(Iterable<Object?> keys) {
  final out = <String, int>{};
  for (final k in keys) {
    if (k is String) out[k] = (out[k] ?? 0) + 1;
  }
  return out;
}

/// Pure fold of the period's rows into one ranked record per tutor: active tutors by score (no-data last), then
/// deactivated ones; ties by name.
List<TutorScore> aggregateScorecard(ScorecardInput i) {
  final period = periodDates(i.today, i.days);
  final batchName = {for (final b in i.batches) '${b['id']}': '${b['name'] ?? 'Batch'}'};
  final weekdaysOf = {for (final b in i.batches) '${b['id']}': scheduleWeekdays(b['schedule'])};
  final studentsOf = <String, Set<String>>{};
  for (final e in i.enrollments) {
    final b = e['batch_id'], s = e['student_id'];
    if (b is String && s is String) (studentsOf[b] ??= {}).add(s);
  }

  final daysOf = <String, Set<String>>{};
  final centreDays = <String>{};
  final savedBy = <String, Set<String>>{};
  final last = <String, String>{};
  void seen(Object? who, Object? at) {
    if (who is String && at is String && at.compareTo(last[who] ?? '') > 0) last[who] = at;
  }

  for (final a in i.registers ?? i.attendance) {
    final b = a['batch_id'], d = a['date'];
    if (b is! String || d is! String || d.compareTo(i.today) > 0) continue;
    centreDays.add(d);
    (daysOf[b] ??= {}).add(d);
  }
  for (final a in i.attendance) {
    final b = a['batch_id'], d = a['date'];
    if (b is! String || d is! String || d.compareTo(i.today) > 0) continue;
    final by = a['marked_by'];
    if (by is String) {
      (savedBy[by] ??= {}).add('$b|$d');
      seen(by, a['created_at']);
    }
  }

  final turnaround = <String, List<double>>{};
  for (final g in i.graded) {
    seen(g['by'], g['at']);
    final h = _hoursBetween(g['submitted_at'], g['at']);
    final by = g['by'];
    if (h != null && by is String) (turnaround[by] ??= []).add(h);
  }

  final pending = _tally(i.pendingBatchIds);
  final open = <String, int>{};
  final response = <String, List<double>>{};
  final fromDate = period.first;
  for (final d in i.doubts ?? const <DbRow>[]) {
    final b = d['batch_id'];
    if (b is! String) continue;
    if (d['status'] == 'open') open[b] = (open[b] ?? 0) + 1;
    final created = d['created_at'];
    final h = _hoursBetween(created, d['first_response_at']);
    if (h != null && created is String && created.compareTo(fromDate) >= 0) (response[b] ??= []).add(h);
  }

  final marksOf = <String, List<double>>{};
  for (final e in i.exams ?? const <DbRow>[]) {
    final b = e['batch_id'], total = e['total_marks'];
    final list = e['marks'];
    if (b is! String || total is! num || total <= 0 || list is! List) continue;
    for (final m in list) {
      final score = m is Map ? m['score'] : null;
      if (score is num) (marksOf[b] ??= []).add(score / total * 100);
    }
  }

  final homework = _tally(i.created.where((c) => c['kind'] == 'homework').map((c) => c['by']));
  final tests = _tally(i.created.where((c) => c['kind'] == 'test').map((c) => c['by']));
  final qr = i.checkins == null ? null : _tally(i.checkins!.where((c) => c['source'] == 'save').map((c) => c['tutor_id']));
  final manual = i.checkins == null ? null : _tally(i.checkins!.where((c) => c['source'] == 'manual').map((c) => c['tutor_id']));
  final answered = <String, Set<String>>{};
  for (final r in i.replies ?? const <DbRow>[]) {
    final s = r['sender_id'], d = r['doubt_id'];
    if (s is String && d is String) (answered[s] ??= {}).add(d);
  }
  final batchesOf = <String, Set<String>>{};
  for (final l in i.batchTutors) {
    final t = l['tutor_id'], b = l['batch_id'];
    if (t is String && b is String && batchName.containsKey(b)) (batchesOf[t] ??= {}).add(b);
  }

  BatchScore batchScore(String b) {
    final marked = daysOf[b] ?? const <String>{};
    final due = dueDays(weekdays: weekdaysOf[b] ?? const {}, marked: marked, centreDays: centreDays, period: period, today: i.today);
    final marks = marksOf[b];
    return BatchScore(
      id: b,
      name: batchName[b]!,
      students: studentsOf[b]?.length ?? 0,
      due: due.length,
      marked: due.where(marked.contains).length,
      toGrade: pending[b] ?? 0,
      openDoubts: open[b] ?? 0,
      marksPct: marks == null || marks.isEmpty ? null : marks.reduce((a, c) => a + c) / marks.length,
    );
  }

  final out = [
    for (final t in i.tutors)
      () {
        final id = '${t['id']}';
        final mine = (batchesOf[id]?.toList() ?? <String>[])..sort((a, b) => batchName[a]!.toLowerCase().compareTo(batchName[b]!.toLowerCase()));
        final students = <String>{for (final b in mine) ...?studentsOf[b]};
        final name = t['full_name'] is String ? (t['full_name'] as String).trim() : '';
        final marks = [for (final b in mine) ...?marksOf[b]];
        return TutorScore(
          id: id,
          name: name.isNotEmpty ? name : '${t['email'] ?? 'Tutor'}',
          email: '${t['email'] ?? ''}',
          phone: t['phone'] is String ? t['phone'] as String : null,
          active: t['is_active'] != false,
          batches: [for (final b in mine) batchScore(b)],
          students: students.length,
          sheets: savedBy[id]?.length ?? 0,
          qrSaves: qr == null ? null : qr[id] ?? 0,
          manualSaves: manual == null ? null : manual[id] ?? 0,
          homework: homework[id] ?? 0,
          tests: tests[id] ?? 0,
          graded: turnaround[id]?.length ?? 0,
          gradingHours: median(turnaround[id] ?? const []),
          responseHours: median([for (final b in mine) ...?response[b]]),
          marksPct: marks.isEmpty ? null : marks.reduce((a, c) => a + c) / marks.length,
          doubtsAnswered: i.replies == null ? null : answered[id]?.length ?? 0,
          lastActive: last[id],
        );
      }(),
  ];
  int rank(TutorScore t) => !t.active ? 2 : t.parts.score == null ? 1 : 0;
  out.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    final s = (b.parts.score ?? -1).compareTo(a.parts.score ?? -1);
    return s != 0 ? s : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return out;
}

// ---------------------------------------------------------------- loading

Future<List<DbRow>?> _optional(Future<List<DbRow>> q) async {
  try {
    return await q;
  } catch (_) {
    return null; // any failure (not migrated, RLS) = "not available", as on the web
  }
}

/// Up to [perBatch] enrolled students of every batch: their attendance rows name who saved each register.
List<String> registerSample(List<DbRow> enrollments, {int perBatch = 2}) {
  final picked = <String, List<String>>{};
  for (final e in enrollments) {
    final b = e['batch_id'], s = e['student_id'];
    if (b is! String || s is! String) continue;
    final l = picked[b] ??= [];
    if (l.length < perBatch && !l.contains(s)) l.add(s);
  }
  return {for (final l in picked.values) ...l}.toList();
}

/// Registers {batch_id, date} of the period from batch_attendance_summary (one row per batch per day instead
/// of one per student) plus a light sample of attendance rows for marked_by. null = view not available.
// ponytail: marked_by comes from two sample students per batch; a register where neither was marked is not
// credited to a tutor (registers/compliance stay exact). A grouped RPC is the upgrade if that matters.
Future<({List<DbRow> registers, List<DbRow> savers})?> _registers(String start, String today, List<DbRow> enrollments) async {
  final List<DbRow> registers;
  try {
    registers = await selectAll((f, t) => supabase.from('batch_attendance_summary').select('batch_id, date').gte('date', start).lte('date', today).order('batch_id').order('date').range(f, t), cap: 50000);
  } catch (_) {
    return null;
  }
  final sample = registerSample(enrollments);
  final savers = <DbRow>[];
  for (final ids in idChunks(sample)) {
    savers.addAll(await selectAll((f, t) => supabase.from('attendance').select('batch_id, date, marked_by, created_at').inFilter('student_id', ids).gte('date', start).lte('date', today).order('id').range(f, t), cap: 50000));
  }
  return (registers: registers, savers: savers);
}

String? _embeddedBatch(DbRow r) {
  final v = r['parent'];
  final m = v is List ? (v.isEmpty ? null : v.first) : v;
  return m is Map && m['batch_id'] is String ? m['batch_id'] as String : null;
}

/// One parallel round of narrow, period-bounded queries; aggregation runs off the UI isolate.
Future<List<TutorScore>> loadScorecard(int days) async {
  final today = getTodayIST();
  final start = getDaysAgoIST(days - 1);
  final from = '${start}T00:00:00+05:30';
  // The grading backlog is "now", not the period: what is still waiting from the last 120 days (web).
  final backlogSince = '${getDaysAgoIST(120)}T00:00:00+05:30';

  Future<List<DbRow>> batches() async {
    try {
      return await supabase.from('batches').select('id, name, schedule').eq('is_active', true).order('name').limit(1000);
    } catch (e) {
      if (!isMissingSchema(e)) rethrow;
      return await supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(1000);
    }
  }

  Future<List<DbRow>?> createdIn(String table, String by) => _optional(supabase.from(table).select(by).gte('created_at', from).limit(5000));
  Future<List<DbRow>?> gradedIn(String table, String cols, String at) => _optional(supabase.from(table).select(cols).gte(at, from).not('graded_by', 'is', null).limit(5000));
  Future<List<DbRow>?> ungraded(String table, String embed) =>
      _optional(supabase.from(table).select('id, $embed').or('grade.is.null,grade.eq.').gte('submitted_at', backlogSince).limit(5000));

  final required = Future.wait([
    supabase.from('profiles').select('id, full_name, email, phone, is_active').eq('role', 'tutor').order('full_name').order('id').limit(500),
    supabase.from('batch_tutors').select('batch_id, tutor_id').limit(5000),
    batches(),
    selectAll((f, t) => supabase.from('enrollments').select('batch_id, student_id').eq('is_active', true).order('id').range(f, t), cap: 50000),
  ]);
  final optional = Future.wait([
    _optional(supabase.from('attendance_checkins').select('tutor_id, source').gte('checkin_date', start).lte('checkin_date', today).inFilter('source', ['save', 'manual']).limit(5000)),
    createdIn('homework', 'created_by'),
    createdIn('test_papers', 'uploaded_by'),
    createdIn('exams', 'created_by'),
    createdIn('quizzes', 'created_by'),
    ungraded('homework_submissions', 'parent:homework_id(batch_id)'),
    ungraded('test_submissions', 'parent:test_paper_id(batch_id)'),
    gradedIn('homework_submissions', 'graded_by, graded_at, submitted_at', 'graded_at'),
    gradedIn('test_submissions', 'graded_by, graded_at, submitted_at', 'graded_at'),
    gradedIn('marks', 'graded_by, updated_at', 'updated_at'),
    _optional(supabase.from('doubt_replies').select('sender_id, doubt_id').gte('created_at', from).limit(5000)),
    // Open now (any age) + everything raised in the period (first-response clock).
    _optional(supabase.from('doubts').select('batch_id, status, created_at, first_response_at').or('status.eq.open,created_at.gte.$from').limit(5000)),
    // Embedded marks: one request, no exam-id list to chunk.
    _optional(supabase.from('exams').select('batch_id, total_marks, marks(score)').gte('exam_date', start).lte('exam_date', today).limit(1000)),
  ]);
  final [tutors, links, batchRows, enrollments] = await required;
  // Was every attendance row of the period (30k+ on a 90-day view): now registers + a small marked_by sample.
  final reg = await _registers(start, today, enrollments);
  final attendance = reg?.savers ??
      await selectAll((f, t) => supabase.from('attendance').select('batch_id, date, marked_by, created_at').gte('date', start).lte('date', today).order('id').range(f, t), cap: 50000);
  final [checkins, hw, tp, ex, qz, hwPending, tsPending, hwGraded, tsGraded, mkGraded, replies, doubts, exams] = await optional;

  List<DbRow> rows(List<DbRow>? r) => r ?? const [];
  final input = ScorecardInput(
    tutors: tutors,
    batchTutors: links,
    batches: batchRows,
    enrollments: enrollments,
    attendance: attendance,
    registers: reg?.registers,
    checkins: checkins,
    replies: replies,
    doubts: doubts,
    exams: exams,
    created: [
      for (final h in rows(hw)) {'kind': 'homework', 'by': h['created_by']},
      for (final t in rows(tp)) {'kind': 'test', 'by': t['uploaded_by']},
      for (final t in [...rows(ex), ...rows(qz)]) {'kind': 'test', 'by': t['created_by']},
    ],
    pendingBatchIds: [for (final r in [...rows(hwPending), ...rows(tsPending)]) ?_embeddedBatch(r)],
    graded: [
      for (final g in [...rows(hwGraded), ...rows(tsGraded)]) {'by': g['graded_by'], 'at': g['graded_at'], 'submitted_at': g['submitted_at']},
      for (final g in rows(mkGraded)) {'by': g['graded_by'], 'at': g['updated_at']},
    ],
    today: today,
    days: days,
  );
  return runHeavy(() => aggregateScorecard(input), size: input.size);
}

// ---------------------------------------------------------------- UI

const _periods = [7, 30, 90];

String _pct(double? v) => v == null ? '—' : '${v.round()}%';
String _hours(double? h) => h == null ? '—' : h < 1 ? '${(h * 60).round()}m' : h < 48 ? '${h.round()}h' : '${(h / 24).round()}d';
const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

Color bandColor(ScoreBand band, bool dark) => switch (band) {
      ScoreBand.good => dark ? Palette.emerald[400]! : Palette.emerald[600]!,
      ScoreBand.fair => dark ? Palette.amber[400]! : Palette.amber[600]!,
      ScoreBand.low => dark ? Palette.rose[400]! : Palette.rose[600]!,
      ScoreBand.none => dark ? Palette.slate[400]! : Palette.slate[500]!,
    };

class AdminTutorActivityScreen extends HookConsumerWidget {
  const AdminTutorActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final layout = useLayout();
    final days = useState(30);
    final onlyLow = useState(false);
    final search = useTextEditingController();
    final q = useDebouncedText(search).trim().toLowerCase();

    final data = useAsyncData<List<TutorScore>>(
      () => loadScorecard(days.value),
      cacheKey: 'admin-tutor-scorecard:${days.value}',
      keys: [days.value],
      decode: (j) => [for (final t in j as List) TutorScore.fromJson(t as Map)],
      encode: (v) => [for (final t in v) t.toJson()],
    );
    final all = data.data;
    final flagged = useMemoized(() => all?.where((t) => t.active && scoreBand(t.parts.score) == ScoreBand.low).length ?? 0, [all]);
    final shown = useMemoized(
      () => (all ?? const <TutorScore>[])
          .where((t) => (!onlyLow.value || (t.active && scoreBand(t.parts.score) == ScoreBand.low)) && (q.isEmpty || t.name.toLowerCase().contains(q) || t.email.toLowerCase().contains(q)))
          .toList(),
      [all, onlyLow.value, q],
    );
    // A batch shared by two tutors shows in both cards: count each batch once in the totals.
    final summary = useMemoized(() {
      if (all == null || all.isEmpty) return null;
      final batches = {for (final t in all) for (final b in t.batches) b.id: b};
      final due = batches.values.fold(0, (a, b) => a + b.due);
      final marked = batches.values.fold(0, (a, b) => a + b.marked);
      final active = all.where((t) => t.active);
      return (
        // Deactivated tutors can neither work nor be expected to: out of both sides of the ratio.
        working: active.where((t) => t.lastActive != null).length,
        activeTotal: active.length,
        compliance: due == 0 ? null : marked / due * 100,
        toGrade: batches.values.fold(0, (a, b) => a + b.toGrade),
        open: batches.values.fold(0, (a, b) => a + b.openDoubts),
      );
    }, [all]);

    Future<void> refresh() async {
      haptics.lightClick();
      await data.refresh();
    }

    final cols = layout.width >= 1200 ? 3 : layout.width >= 600 ? 2 : 1;
    final side = cols == 1 ? math.max(layout.gutter, (layout.width - (layout.contentMaxWidth ?? layout.width)) / 2) : layout.gutter;
    final pad = EdgeInsets.symmetric(horizontal: side);
    Widget box(Widget child) => SliverPadding(padding: pad, sliver: SliverToBoxAdapter(child: child));
    const gap = SliverToBoxAdapter(child: SizedBox(height: Spacing.md));

    final slivers = <Widget>[
      gap,
      box(Segmented<int>(
        value: days.value,
        options: [for (final d in _periods) SegmentOption(value: d, label: '$d days')],
        onChanged: (d) {
          haptics.selection();
          days.value = d;
        },
      )),
      gap,
      box(AppInput(controller: search, placeholder: 'Search tutor by name or email...', left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground), textInputAction: TextInputAction.search)),
      gap,
      box(Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [
          AppChip(label: 'All${all != null ? ' (${all.length})' : ''}', selected: !onlyLow.value, onTap: () => onlyLow.value = false),
          AppChip(label: 'Needs a look${all != null ? ' ($flagged)' : ''}', selected: onlyLow.value, onTap: () => onlyLow.value = true),
        ],
      )),
      gap,
    ];

    if (all == null && data.error == null) {
      slivers.add(box(const SkeletonList(count: 4, lines: 3)));
    } else if (all == null) {
      slivers.add(box(ErrorState(error: errorMessage(data.error, 'Failed to load tutor activity'), onRetry: data.refetch)));
    } else {
      final s = summary;
      if (s != null) {
        slivers
          ..add(box(StatGrid(children: [
            StatTile(
              label: 'Tutors active',
              value: '${s.working}/${s.activeTotal}',
              sub: 'Saved a register or graded',
              color: Palette.emerald[600],
              onTap: () => showTutorBatchSheet(context, title: 'Idle tutors', subtitle: 'No register or grading in the last ${days.value} days', entries: idleTutorEntries(all), days: days.value, empty: 'Every active tutor saved a register or graded work.'),
            ),
            StatTile(
              label: 'Registers on time',
              value: _pct(s.compliance),
              sub: 'Class days marked',
              color: Palette.blue[600],
              onTap: () => showTutorBatchSheet(context, title: 'Missed registers', subtitle: 'Class days with no register, last ${days.value} days', entries: batchEntries(all, (b) => b.missed, 'missed'), days: days.value),
            ),
            StatTile(
              label: 'Waiting to be graded',
              value: s.toGrade,
              sub: 'Homework and tests',
              color: Palette.amber[600],
              onTap: () => showTutorBatchSheet(context, title: 'Waiting to be graded', subtitle: 'Submissions without a grade, by batch', entries: batchEntries(all, (b) => b.toGrade, 'to grade'), days: days.value),
            ),
            StatTile(label: 'Doubts still open', value: s.open, sub: 'Open the Doubt Desk', color: Palette.teal[600], onTap: () => context.push('/admin/doubts')),
          ])))
          ..add(gap)
          ..add(box(AppText(
            'Score: ${scoreWeights.attendance}% registers · ${scoreWeights.grading}% grading · ${scoreWeights.doubts}% doubts · ${scoreWeights.marks}% marks',
            variant: TextVariant.small,
            tone: TextTone.muted,
          )))
          ..add(gap);
      }
      if (shown.isEmpty) {
        slivers.add(box(EmptyState(
          icon: Icon(LucideIcons.userCog, size: 26, color: c.mutedForeground),
          title: all.isEmpty ? 'No tutors yet' : 'No tutor matches',
          description: all.isEmpty
              ? 'Add tutors from the Tutors page to see their activity here.'
              : onlyLow.value && q.isEmpty
                  ? 'Every tutor is doing fine for the last ${days.value} days.'
                  : 'Try another name, or switch back to All.',
          actionLabel: all.isEmpty ? 'Refresh' : 'Show all',
          action: all.isEmpty
              ? refresh
              : () {
                  search.clear();
                  onlyLow.value = false;
                },
        )));
      } else {
        final rowCount = (shown.length / cols).ceil();
        slivers.add(SliverPadding(
          padding: pad,
          sliver: SliverList.builder(
            itemCount: rowCount,
            addAutomaticKeepAlives: false,
            itemBuilder: (context, r) => Padding(
              padding: const EdgeInsets.only(bottom: Spacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.md,
                children: [
                  for (var k = 0; k < cols; k++)
                    Expanded(
                      child: r * cols + k < shown.length
                          ? TutorScoreCard(tutor: shown[r * cols + k], rank: r * cols + k + 1, onTap: () => showTutorScoreSheet(context, shown[r * cols + k], days.value))
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
          ),
        ));
      }
    }
    slivers.add(SliverToBoxAdapter(child: SizedBox(height: Spacing.xxl + MediaQuery.paddingOf(context).bottom)));

    return Scaffold(
      appBar: AppBar(title: const Text('Tutor Scorecard')),
      body: ColoredBox(
        color: c.background,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), scrollCacheExtent: ScrollCacheExtent.pixels(ref.watch(perfProvider.select((p) => p.listCacheExtent))), slivers: slivers),
        ),
      ),
    );
  }
}

class _Figure extends ConsumerWidget {
  final String label, value;
  final bool alert;
  const _Figure(this.label, this.value, {this.alert = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final red = ref.watch(isDarkProvider) ? Palette.rose[400]! : Palette.rose[700]!;
    return Container(
      constraints: const BoxConstraints(minWidth: 84),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 6),
      decoration: BoxDecoration(
        color: alert ? red.withValues(alpha: 0.1) : c.muted.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: alert ? red.withValues(alpha: 0.4) : c.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppText(value, variant: TextVariant.label, fontWeight: FontWeight.w800, color: alert ? red : null, maxLines: 1, style: _tabular),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
        ],
      ),
    );
  }
}

class _ScoreDial extends ConsumerWidget {
  final int? score;
  const _ScoreDial(this.score);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = bandColor(scoreBand(score), ref.watch(isDarkProvider));
    return Semantics(
      label: score == null ? 'No score yet' : 'Score $score out of 100',
      excludeSemantics: true,
      child: Container(
        width: 52,
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.12), border: Border.all(color: color, width: 2.5)),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: AppText(score == null ? '—' : '$score', variant: TextVariant.heading, color: color, fontWeight: FontWeight.w800, style: _tabular),
          ),
        ),
      ),
    );
  }
}

/// Ranked tutor card: score dial (coloured band), headline figures; tap opens the details sheet.
class TutorScoreCard extends ConsumerWidget {
  final TutorScore tutor;
  final int rank;
  final VoidCallback? onTap;
  const TutorScoreCard({super.key, required this.tutor, required this.rank, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = tutor;
    final parts = t.parts;
    final band = scoreBand(parts.score);
    final missed = t.due - t.marked;
    return AppCard(
      padding: const EdgeInsets.all(Spacing.md),
      onTap: onTap == null
          ? null
          : () {
              haptics.lightClick();
              onTap!();
            },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              _ScoreDial(parts.score),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('#$rank  ${t.name}', variant: TextVariant.subheading, fontWeight: FontWeight.w700, maxLines: 1),
                    AppText(t.lastActive != null ? 'Last active ${formatDisplayDate(t.lastActive)}' : 'No activity in this period', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                  ],
                ),
              ),
              if (!t.active)
                const Flexible(child: AppBadge(label: 'Inactive', tone: BadgeTone.destructive))
              else if (band == ScoreBand.low)
                const Flexible(child: AppBadge(label: 'Needs a look', tone: BadgeTone.warning)),
            ],
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              _Figure('Batches · students', '${t.batches.length} · ${t.students}'),
              _Figure('Registers', t.compliance == null ? '—' : _pct(t.compliance! * 100), alert: missed > 0),
              _Figure('Grading time', _hours(t.gradingHours), alert: (t.gradingHours ?? 0) > 72),
              _Figure('To grade', '${t.toGrade}', alert: t.toGrade >= 10),
              _Figure('First reply', _hours(t.responseHours), alert: (t.responseHours ?? 0) > 24),
              _Figure('Open doubts', '${t.openDoubts}', alert: t.openDoubts >= 5),
              _Figure('Avg marks', _pct(t.marksPct)),
            ],
          ),
        ],
      ),
    );
  }
}

typedef TutorBatchEntry = ({String title, String subtitle, int count, String unit, TutorScore? tutor});

/// One entry per batch with [count] > 0 (a batch shared by two tutors lists both), biggest first.
List<TutorBatchEntry> batchEntries(List<TutorScore> all, int Function(BatchScore b) count, String unit) {
  final byBatch = <String, ({BatchScore batch, List<TutorScore> tutors})>{};
  for (final t in all) {
    for (final b in t.batches) {
      if (count(b) <= 0) continue;
      (byBatch[b.id] ??= (batch: b, tutors: [])).tutors.add(t);
    }
  }
  final out = [
    for (final e in byBatch.values) (title: e.batch.name, subtitle: e.tutors.map((t) => t.name).join(', '), count: count(e.batch), unit: unit, tutor: e.tutors.length == 1 ? e.tutors.first : null),
  ]..sort((a, b) => b.count.compareTo(a.count));
  return out;
}

/// Active tutors with no register saved and nothing graded in the period.
List<TutorBatchEntry> idleTutorEntries(List<TutorScore> all) => [
      for (final t in all)
        if (t.active && t.lastActive == null) (title: t.name, subtitle: '${t.batches.length} batch${t.batches.length == 1 ? '' : 'es'} · ${t.students} students', count: t.batches.length, unit: 'batches', tutor: t),
    ];

/// Drill-down behind a summary tile; a row with one tutor opens that tutor's scorecard.
Future<void> showTutorBatchSheet(BuildContext context, {required String title, required String subtitle, required List<TutorBatchEntry> entries, required int days, String empty = 'Every batch is up to date for this period.'}) => showAppSheet<void>(
      context,
      title: title,
      subtitle: subtitle,
      builder: (sheet) => entries.isEmpty
          ? EmptyState(title: 'Nothing to follow up', description: empty)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                for (final e in entries)
                  ListRow(
                    title: e.title,
                    subtitle: e.subtitle.isEmpty ? null : e.subtitle,
                    right: AppBadge(label: '${e.count} ${e.unit}', tone: BadgeTone.warning),
                    onTap: e.tutor == null
                        ? null
                        : () {
                            Navigator.of(sheet).pop();
                            showTutorScoreSheet(context, e.tutor!, days);
                          },
                  ),
              ],
            ),
    );

Future<void> showTutorScoreSheet(BuildContext context, TutorScore t, int days) =>
    showAppSheet<void>(context, title: t.name, subtitle: 'Last $days days', builder: (_) => TutorScoreDetails(tutor: t));

/// Sheet body: score breakdown, per-batch figures, Call / WhatsApp. (No admin chat route exists, so no Message.)
class TutorScoreDetails extends ConsumerWidget {
  final TutorScore tutor;
  const TutorScoreDetails({super.key, required this.tutor});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final dark = ref.watch(isDarkProvider);
    final t = tutor;
    final p = t.parts;
    final phone = toWhatsAppNumber(t.phone);
    final saves = (t.qrSaves ?? 0) + (t.manualSaves ?? 0);

    Widget part(String label, double? v, int weight, String detail) {
      final color = bandColor(v == null ? ScoreBand.none : scoreBand((v * 100).round()), dark);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Row(children: [
            Expanded(child: AppText('$label · $weight%', variant: TextVariant.label, maxLines: 1)),
            AppText(v == null ? 'No data' : '${(v * 100).round()}', variant: TextVariant.label, color: color, style: _tabular),
          ]),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.full),
            child: LinearProgressIndicator(value: v ?? 0, minHeight: 6, color: color, backgroundColor: c.muted),
          ),
          AppText(detail, variant: TextVariant.small, tone: TextTone.muted),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.lg,
      children: [
        Row(spacing: Spacing.md, children: [
          _ScoreDial(p.score),
          Expanded(
            child: AppText(
              switch (scoreBand(p.score)) {
                ScoreBand.good => 'On track',
                ScoreBand.fair => 'Mostly on track',
                ScoreBand.low => 'Needs a look',
                ScoreBand.none => 'Not enough activity to score',
              },
              variant: TextVariant.subheading,
            ),
          ),
        ]),
        part('Registers', p.attendance, scoreWeights.attendance, '${t.marked} of ${t.due} class days marked · ${t.sheets} registers saved by ${t.name.split(' ').first}'),
        part('Grading', p.grading, scoreWeights.grading, 'Median ${_hours(t.gradingHours)} to grade (${t.graded} graded) · ${t.toGrade} waiting'),
        part('Doubts', p.doubts, scoreWeights.doubts, 'First reply in ${_hours(t.responseHours)} (median) · ${t.openDoubts} open${t.doubtsAnswered != null ? ' · ${t.doubtsAnswered} answered' : ''}'),
        part('Marks', p.marks, scoreWeights.marks, 'Batch average ${_pct(t.marksPct)} in exams this period'),
        AppText('Work set: ${t.homework} homework · ${t.tests} tests${saves > 0 ? ' · attendance ${t.qrSaves ?? 0} QR / ${t.manualSaves ?? 0} manual' : ''}', variant: TextVariant.caption, tone: TextTone.muted),
        const SectionHeader(title: 'Batches'),
        if (t.batches.isEmpty)
          const AppText('No active batches assigned.', variant: TextVariant.caption, tone: TextTone.muted)
        else
          for (final b in t.batches)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(b.name, variant: TextVariant.label, maxLines: 2),
                AppText(
                  [
                    '${b.students} students',
                    '${b.marked}/${b.due} days marked',
                    if (b.toGrade > 0) '${b.toGrade} to grade',
                    if (b.openDoubts > 0) '${b.openDoubts} open doubts',
                    if (b.marksPct != null) 'avg ${_pct(b.marksPct)}',
                  ].join(' · '),
                  variant: TextVariant.small,
                  tone: b.missed > 0 ? TextTone.destructive : TextTone.muted,
                  style: _tabular,
                ),
              ],
            ),
        if (phone != null)
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppButton(
                title: 'Call',
                variant: ButtonVariant.outline,
                icon: const Icon(LucideIcons.phone, size: 16),
                onPressed: () => launchUrl(Uri(scheme: 'tel', path: '+$phone')),
              ),
              AppButton(
                title: 'WhatsApp',
                variant: ButtonVariant.success,
                icon: const Icon(LucideIcons.messageCircle, size: 16),
                onPressed: () async {
                  if (!await openWhatsApp(t.phone, 'Hello ${t.name}, this is SVR Tuition.') && context.mounted) {
                    ref.read(toastProvider).error('Could not open WhatsApp');
                  }
                },
              ),
            ],
          ),
      ],
    );
  }
}
