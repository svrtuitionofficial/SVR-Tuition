/// Batch leaderboards: tests and quizzes ranked separately by the `batch_leaderboard` RPC
/// (SVR-TUITION/supabase/migrations/20260929_leaderboards.sql). Students cannot read classmates' marks under
/// RLS, so ranking happens server-side; this file holds the row model, the period maths and the fetches.
/// Before the migration runs every fetch reports `unavailable` instead of throwing.
library;

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../core/supabase.dart';
import '../models/profile.dart' show UserRole;
import 'date_utils.dart' show formatDateISO;
import 'my_batches.dart';

enum BoardKind {
  tests('Tests'),
  quizzes('Quizzes');

  final String label;
  const BoardKind(this.label);
}

enum BoardPeriod {
  month('This month'),
  quarter('3 months'),
  all('All time');

  final String label;
  const BoardPeriod(this.label);
}

num? _num(Object? v) => v is num ? v : (v is String ? num.tryParse(v) : null);

class LeaderboardEntry {
  final int rank;
  final String studentId;
  final String name;
  final double avgPercent;
  final int attempts;
  final double bestPercent;
  /// Same student over the equal-length window right before the period; null for all-time or no scores then.
  final double? prevAvg;
  final int prevAttempts;
  final bool isMe;

  const LeaderboardEntry({
    required this.rank,
    required this.studentId,
    required this.name,
    required this.avgPercent,
    required this.attempts,
    double? bestPercent,
    this.prevAvg,
    this.prevAttempts = 0,
    this.isMe = false,
  }) : bestPercent = bestPercent ?? avgPercent;

  factory LeaderboardEntry.fromJson(Map<String, dynamic> j) => LeaderboardEntry(
        rank: _num(j['rank'])?.toInt() ?? 0,
        studentId: (j['student_id'] ?? '').toString(),
        name: (j['display_name'] as String?)?.trim().isNotEmpty == true ? (j['display_name'] as String).trim() : 'Student',
        avgPercent: _num(j['avg_percent'])?.toDouble() ?? 0,
        attempts: _num(j['attempts'])?.toInt() ?? 0,
        bestPercent: _num(j['best_percent'])?.toDouble(),
        prevAvg: _num(j['prev_avg'])?.toDouble(),
        prevAttempts: _num(j['prev_attempts'])?.toInt() ?? 0,
        isMe: j['is_me'] == true,
      );

  Map<String, dynamic> toJson() => {
        'rank': rank,
        'student_id': studentId,
        'display_name': name,
        'avg_percent': avgPercent,
        'attempts': attempts,
        'best_percent': bestPercent,
        'prev_avg': prevAvg,
        'prev_attempts': prevAttempts,
        'is_me': isMe,
      };
}

/// `87.5%`, `90%` — one decimal at most, no trailing `.0`.
String formatPct(double v) {
  final r = (v * 10).round() / 10;
  return '${r == r.truncateToDouble() ? r.toInt() : r}%';
}

/// Inclusive IST date window sent to the RPC. Month = this calendar month; quarter = this month and the two
/// before; both run to the month's last day so the server's "previous equal period" is the month(s) before.
({String? from, String? to}) periodRange(BoardPeriod p, String todayIso) {
  final y = int.parse(todayIso.substring(0, 4)), m = int.parse(todayIso.substring(5, 7));
  final end = formatDateISO(DateTime.utc(y, m + 1, 0));
  return switch (p) {
    BoardPeriod.month => (from: formatDateISO(DateTime.utc(y, m, 1)), to: end),
    BoardPeriod.quarter => (from: formatDateISO(DateTime.utc(y, m - 2, 1)), to: end),
    BoardPeriod.all => (from: null, to: null),
  };
}

/// The leaderboard row for [studentId], if ranked.
LeaderboardEntry? entryFor(List<LeaderboardEntry> rows, String? studentId) {
  if (studentId == null) return null;
  for (final r in rows) {
    if (r.studentId == studentId) return r;
  }
  return null;
}

/// PostgREST ≥ 12 answers an unknown function with PGRST202; older servers pass Postgres' 42883 through.
bool isLeaderboardUnavailable(Object e) =>
    e is PostgrestException &&
    (e.code == 'PGRST202' || e.code == '42883' || (e.message.contains('batch_leaderboard') && (e.message.contains('does not exist') || e.message.contains('schema cache'))));

/// Both boards for one batch + period.
class Board {
  final List<LeaderboardEntry> tests;
  final List<LeaderboardEntry> quizzes;
  /// The RPC is not deployed yet (migration pending).
  final bool unavailable;
  const Board({this.tests = const [], this.quizzes = const [], this.unavailable = false});

  List<LeaderboardEntry> of(BoardKind k) => k == BoardKind.tests ? tests : quizzes;

  static List<LeaderboardEntry> _list(Object? v) => [for (final e in (v as List?) ?? const []) LeaderboardEntry.fromJson(Map<String, dynamic>.from(e as Map))];

  factory Board.fromJson(Map<String, dynamic> j) => Board(tests: _list(j['tests']), quizzes: _list(j['quizzes']), unavailable: j['unavailable'] == true);

  Map<String, dynamic> toJson() => {
        'tests': [for (final e in tests) e.toJson()],
        'quizzes': [for (final e in quizzes) e.toJson()],
        'unavailable': unavailable,
      };
}

Future<List<LeaderboardEntry>> _rpc(String batchId, BoardKind kind, ({String? from, String? to}) range) async {
  final rows = await supabase.rpc('batch_leaderboard', params: {'p_batch': batchId, 'p_kind': kind.name, 'p_from': range.from, 'p_to': range.to});
  return [for (final r in (rows as List? ?? const [])) LeaderboardEntry.fromJson(Map<String, dynamic>.from(r as Map))];
}

/// Tests and quizzes in parallel (switching the segment is then instant). A missing RPC → `unavailable`.
Future<Board> fetchBoard(String batchId, BoardPeriod period, String todayIso) async {
  final range = periodRange(period, todayIso);
  try {
    final [tests, quizzes] = await Future.wait([_rpc(batchId, BoardKind.tests, range), _rpc(batchId, BoardKind.quizzes, range)]);
    return Board(tests: tests, quizzes: quizzes);
  } catch (e) {
    if (isLeaderboardUnavailable(e)) return const Board(unavailable: true);
    rethrow;
  }
}

/// A batch the viewer can open a board for. [studentId]: the child this batch belongs to (parents) — the
/// row highlighted as "yours".
class BoardBatch {
  final String id;
  final String name;
  final String? studentId;
  const BoardBatch({required this.id, required this.name, this.studentId});

  factory BoardBatch.fromJson(Map<String, dynamic> j) => BoardBatch(id: j['id'] as String, name: j['name'] as String? ?? 'Batch', studentId: j['student_id'] as String?);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'student_id': studentId};
}

Future<List<BoardBatch>> _named(Map<String, String?> studentByBatch) async {
  if (studentByBatch.isEmpty) return const [];
  final rows = await supabase.from('batches').select('id, name').inFilter('id', studentByBatch.keys.toList());
  final out = [
    for (final r in rows) BoardBatch(id: r['id'] as String, name: (r['name'] as String?)?.trim().isNotEmpty == true ? r['name'] as String : 'Batch', studentId: studentByBatch[r['id']]),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
}

/// Enrollment rows with a `batch(name)` embed → one entry per batch (first child wins, as in the two-read path),
/// by name. A batch the viewer may not read (null embed) is left out, exactly like a lookup that found no row.
List<BoardBatch> boardBatchesFromEnrollments(Iterable<Map<String, dynamic>> rows) {
  final seen = <String>{};
  return [
    for (final e in rows)
      if (e['batch'] case final Map b when seen.add(e['batch_id'] as String))
        BoardBatch(id: e['batch_id'] as String, name: (b['name'] as String?)?.trim().isNotEmpty == true ? b['name'] as String : 'Batch', studentId: e['student_id'] as String?),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Students: own active batches. Parents: [studentId]'s batches, or every linked child's. Tutors: batches they
/// teach. Admins: every active batch.
Future<List<BoardBatch>> leaderboardBatches(UserRole role, String uid, {String? studentId}) async {
  switch (role) {
    case UserRole.student:
      return _named({for (final e in await studentEnrollmentRows(uid)) e['batch_id'] as String: uid});
    case UserRole.parent:
      final kids = studentId != null
          ? [studentId]
          : [for (final l in await supabase.from('parent_student').select('student_id').eq('parent_id', uid)) l['student_id'] as String];
      if (kids.isEmpty) return const [];
      try {
        // Batch names ride on the enrollments read: one round trip less before the board itself can load.
        final rows = await supabase.from('enrollments').select('batch_id, student_id, batch:batches(name)').inFilter('student_id', kids).eq('is_active', true);
        return boardBatchesFromEnrollments(rows);
      } on PostgrestException {
        // Embed refused (relationship not in the schema cache): the two plain reads below.
      }
      final enr = await supabase.from('enrollments').select('batch_id, student_id').inFilter('student_id', kids).eq('is_active', true);
      final map = <String, String?>{};
      for (final e in enr) {
        map.putIfAbsent(e['batch_id'] as String, () => e['student_id'] as String?);
      }
      return _named(map);
    case UserRole.tutor:
      return _named({for (final e in await tutorBatchLinkRows(uid)) e['batch_id'] as String: null});
    case UserRole.admin:
      final rows = await supabase.from('batches').select('id, name').eq('is_active', true).order('name', ascending: true);
      return [for (final r in rows) BoardBatch(id: r['id'] as String, name: (r['name'] as String?) ?? 'Batch')];
  }
}

/// This month's boards for every batch [studentId] is actively enrolled in (Progress-screen badges).
class StudentBoard {
  final String batchName;
  final Board board;
  const StudentBoard(this.batchName, this.board);
}

Future<List<StudentBoard>> fetchStudentBoards(String studentId, String todayIso) async {
  final batches = await _named({for (final e in await studentEnrollmentRows(studentId)) e['batch_id'] as String: studentId});
  final boards = await Future.wait([for (final b in batches) fetchBoard(b.id, BoardPeriod.month, todayIso)]);
  return [for (var i = 0; i < batches.length; i++) StudentBoard(batches[i].name, boards[i])];
}
