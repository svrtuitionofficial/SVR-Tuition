import 'dart:async';

import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption, PostgrestException;

import '../core/api.dart';
import '../core/supabase.dart';

/// Student leave request (`leave_requests` table, migration 20260929_leave_requests.sql).
class LeaveRequest {
  final String id;
  final String studentId;
  final String requestedBy;
  /// Inclusive IST dates, `yyyy-MM-dd`.
  final String startDate;
  final String endDate;
  final String reason;
  /// pending | approved | rejected | cancelled
  final String status;
  final String? reviewedBy;
  final String? reviewedAt;
  final String? reviewNote;
  final String createdAt;

  /// Display names from the `student` / `requester` embeds of the approvals queue; null on plain rows.
  final String? studentName;
  final String? requesterName;

  const LeaveRequest({
    required this.id,
    required this.studentId,
    required this.requestedBy,
    required this.startDate,
    required this.endDate,
    required this.reason,
    required this.status,
    this.reviewedBy,
    this.reviewedAt,
    this.reviewNote,
    required this.createdAt,
    this.studentName,
    this.requesterName,
  });

  factory LeaveRequest.fromJson(Map<String, dynamic> j) => LeaveRequest(
        id: (j['id'] ?? '').toString(),
        studentId: (j['student_id'] ?? '').toString(),
        requestedBy: (j['requested_by'] ?? '').toString(),
        startDate: ((j['start_date'] ?? '') as Object).toString().padRight(10).substring(0, 10).trim(),
        endDate: ((j['end_date'] ?? '') as Object).toString().padRight(10).substring(0, 10).trim(),
        reason: (j['reason'] ?? '').toString(),
        status: (j['status'] ?? 'pending').toString(),
        reviewedBy: j['reviewed_by'] as String?,
        reviewedAt: j['reviewed_at'] as String?,
        reviewNote: j['review_note'] as String?,
        createdAt: (j['created_at'] ?? '').toString(),
        studentName: _embedName(j['student']) ?? j['student_name'] as String?,
        requesterName: _embedName(j['requester']) ?? j['requester_name'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'student_id': studentId,
        'requested_by': requestedBy,
        'start_date': startDate,
        'end_date': endDate,
        'reason': reason,
        'status': status,
        'reviewed_by': reviewedBy,
        'reviewed_at': reviewedAt,
        'review_note': reviewNote,
        'created_at': createdAt,
        'student_name': ?studentName,
        'requester_name': ?requesterName,
      };

  bool get isApproved => status == 'approved';

  /// True when [dateIso] (`yyyy-MM-dd`) falls inside this request's inclusive range.
  bool covers(String dateIso) => startDate.compareTo(dateIso) <= 0 && endDate.compareTo(dateIso) >= 0;
}

/// Full name, else email, of a `profiles(full_name, email)` embed.
String? _embedName(Object? embed) {
  if (embed is! Map) return null;
  final name = (embed['full_name'] as String?)?.trim() ?? '';
  if (name.isNotEmpty) return name;
  final email = (embed['email'] as String?)?.trim() ?? '';
  return email.isEmpty ? null : email;
}

/// Ids (among [studentIds]) with an APPROVED leave covering [dateIso] (`yyyy-MM-dd`, IST).
/// Attendance marking uses this to show "On leave" and skip absence alerts. Never throws: an error or a
/// missing table (migration not applied yet) reads as "nobody on leave".
Future<Set<String>> approvedLeaveStudentIds(List<String> studentIds, String dateIso) async {
  if (studentIds.isEmpty) return const {};
  try {
    final rows = await supabase
        .from('leave_requests')
        .select('student_id')
        .inFilter('student_id', studentIds)
        .eq('status', 'approved')
        .lte('start_date', dateIso)
        .gte('end_date', dateIso);
    return {for (final r in rows) (r['student_id'] ?? '').toString()}..remove('');
  } catch (_) {
    return const {};
  }
}

// ---------------------------------------------------------------- apply / review rules (pure)

const leaveQuickReasons = ['Sick', 'Family function', 'Exam at school', 'Travel'];

/// Longest leave, inclusive days (the table allows end - start <= 60, i.e. 61; the app asks for 60).
const leaveMaxDays = 60;

/// How far back a start date may go: a sick day is often reported after the fact.
const leaveBackdateDays = 7;

DateTime _day(String iso) => DateTime.parse('${iso}T00:00:00Z');
String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

/// Inclusive day count of `yyyy-MM-dd` [start]..[end].
int leaveDays(String start, String end) => _day(end).difference(_day(start)).inDays + 1;

/// True when [r] shares at least one day with [start]..[end].
bool leaveOverlaps(LeaveRequest r, String start, String end) => r.startDate.compareTo(end) <= 0 && r.endDate.compareTo(start) >= 0;

/// Apply-form validation; null when the request may be sent. [todayIso] is today's IST date and
/// [existing] the same student's requests (a pending/approved one on the same days blocks a duplicate).
String? validateLeave({String? start, String? end, required String reason, required String todayIso, Iterable<LeaveRequest> existing = const []}) {
  if (start == null || end == null || start.isEmpty || end.isEmpty) return 'Choose the leave dates';
  if (end.compareTo(start) < 0) return 'The last day must be on or after the first day';
  if (leaveDays(start, end) > leaveMaxDays) return 'Leave can be at most $leaveMaxDays days';
  if (start.compareTo(_iso(_day(todayIso).subtract(const Duration(days: leaveBackdateDays)))) < 0) {
    return 'The first day cannot be more than $leaveBackdateDays days ago';
  }
  final r = reason.trim();
  if (r.length < 3) return 'Add a reason (at least 3 characters)';
  if (r.length > 500) return 'Keep the reason under 500 characters';
  if (existing.any((x) => (x.status == 'pending' || x.status == 'approved') && leaveOverlaps(x, start, end))) {
    return 'A leave request already covers some of these days';
  }
  return null;
}

/// "14 Oct 2026", "14 – 16 Oct 2026", "30 Oct – 2 Nov 2026", "30 Dec 2026 – 2 Jan 2027".
String leaveRangeLabel(String start, String end) {
  final s = _day(start), e = _day(end);
  if (start == end) return DateFormat('d MMM y').format(s);
  if (s.year != e.year) return '${DateFormat('d MMM y').format(s)} – ${DateFormat('d MMM y').format(e)}';
  if (s.month != e.month) return '${DateFormat('d MMM').format(s)} – ${DateFormat('d MMM y').format(e)}';
  return '${s.day} – ${DateFormat('d MMM y').format(e)}';
}

/// Attendance already recorded inside [r]'s range from `attendance` rows (`student_id`, `date`, `status`):
/// distinct days marked, and of those the days marked absent. Approving such a leave usually means the
/// register needs a look.
({int marked, int absent}) attendanceInRange(LeaveRequest r, Iterable<Map<String, dynamic>> rows) {
  final marked = <String>{}, absent = <String>{};
  for (final a in rows) {
    if (a['student_id'] != r.studentId) continue;
    final d = (a['date'] ?? '').toString();
    if (d.length < 10 || !r.covers(d.substring(0, 10))) continue;
    marked.add(d.substring(0, 10));
    if (a['status'] == 'absent') absent.add(d.substring(0, 10));
  }
  return (marked: marked.length, absent: absent.length);
}

// ---------------------------------------------------------------- data

/// The table is not there yet (app shipped before the migration). Screens show an "unavailable" state.
class LeaveUnavailable implements Exception {
  const LeaveUnavailable();
  @override
  String toString() => 'Leave requests are not available yet.';
}

/// PostgREST >= 12 answers a missing table with PGRST205; older servers pass Postgres' 42P01 through.
bool isLeaveTableMissing(Object e) =>
    e is PostgrestException &&
    (e.code == '42P01' || e.code == 'PGRST205' || (e.message.contains('leave_requests') && (e.message.contains('does not exist') || e.message.contains('schema cache'))));

Future<T> _guard<T>(Future<T> Function() run) async {
  try {
    return await run();
  } catch (e) {
    if (isLeaveTableMissing(e)) throw const LeaveUnavailable();
    rethrow;
  }
}

/// Newest first. RLS scopes the rows: own/child's for students and parents, batch students for tutors, all for admin.
Future<List<LeaveRequest>> fetchLeaveRequests({String? studentId, int limit = 300}) => _guard(() async {
      var q = supabase.from('leave_requests').select('*');
      if (studentId != null) q = q.eq('student_id', studentId);
      final rows = await q.order('created_at', ascending: false).limit(limit);
      return rows.map(LeaveRequest.fromJson).toList();
    });

// ---------------------------------------------------------------- approvals queue (numbers + pages)

/// Tabs of the approvals queue.
const leaveReviewStatuses = ['pending', 'approved', 'rejected'];

/// Requests per status as count-only requests (no rows): the tab badges stay right however many rows are loaded.
Future<Map<String, int>> fetchLeaveCounts() => _guard(() async {
      final counts = await Future.wait([for (final s in leaveReviewStatuses) supabase.from('leave_requests').count(CountOption.exact).eq('status', s)]);
      return {for (var i = 0; i < leaveReviewStatuses.length; i++) leaveReviewStatuses[i]: counts[i]};
    });

/// One page of the queue for [status], ordered by the server: pending = soonest leave first (what needs a
/// decision now), reviewed = latest leave first. `id` breaks ties so offset pages never repeat or skip a row.
/// Names ride along as embeds (one round trip per page).
Future<List<LeaveRequest>> fetchLeavePage(String status, {required int from, required int to}) => _guard(() async {
      Future<List<Map<String, dynamic>>> rows(String cols) =>
          supabase.from('leave_requests').select(cols).eq('status', status).order('start_date', ascending: status == 'pending').order('id', ascending: true).range(from, to);
      try {
        return (await rows('*, student:profiles!student_id(full_name, email), requester:profiles!requested_by(full_name, email)')).map(LeaveRequest.fromJson).toList();
      } on PostgrestException catch (e) {
        if (isLeaveTableMissing(e)) rethrow;
        // Embed refused (relationship not in the schema cache): plain rows + one name lookup for the page.
      }
      final data = await rows('*');
      final people = {for (final r in data) ...[r['student_id'], r['requested_by']]}.whereType<String>().toList();
      final profiles = people.isEmpty ? const <Map<String, dynamic>>[] : await supabase.from('profiles').select('id, full_name, email').inFilter('id', people);
      final byId = {for (final p in profiles) p['id']: p};
      return [for (final r in data) LeaveRequest.fromJson({...r, 'student': byId[r['student_id']], 'requester': byId[r['requested_by']]})];
    });

typedef LeaveHint = ({int marked, int absent});

/// The date window the attendance hint has to read for [pending]: from the earliest first day to the latest
/// last day, never past [todayIso] (nothing is marked in the future). Null when every leave is still ahead.
({String from, String to})? leaveHintWindow(Iterable<LeaveRequest> pending, String todayIso) {
  String? from, to;
  for (final r in pending) {
    if (r.startDate.compareTo(todayIso) > 0) continue;
    if (from == null || r.startDate.compareTo(from) < 0) from = r.startDate;
    if (to == null || r.endDate.compareTo(to) > 0) to = r.endDate;
  }
  if (from == null || to == null) return null;
  return (from: from, to: to.compareTo(todayIso) > 0 ? todayIso : to);
}

/// "Attendance already marked" per pending request id. Three narrow columns, only these students, only the
/// requests' own dates, read in 1000-row pages (PostgREST's cap). A hint only: never throws.
Future<Map<String, LeaveHint>> fetchLeaveHints(List<LeaveRequest> pending, String todayIso) async {
  final window = leaveHintWindow(pending, todayIso);
  if (window == null) return const {};
  final students = {for (final r in pending) if (r.startDate.compareTo(todayIso) <= 0) r.studentId}.toList();
  try {
    const page = 1000;
    final rows = <Map<String, dynamic>>[];
    for (var at = 0;; at += page) {
      final chunk = await supabase.from('attendance').select('student_id, date, status').inFilter('student_id', students).gte('date', window.from).lte('date', window.to).order('id', ascending: true).range(at, at + page - 1);
      rows.addAll(chunk);
      if (chunk.length < page) break;
    }
    return {
      for (final r in pending)
        if (attendanceInRange(r, rows) case final h when h.marked > 0) r.id: h,
    };
  } catch (_) {
    return const {};
  }
}

/// Inserts a pending request (requested_by defaults to the caller) and tells the student's tutors.
Future<LeaveRequest> applyLeave({required String studentId, required String start, required String end, required String reason}) => _guard(() async {
      final row = await supabase.from('leave_requests').insert({'student_id': studentId, 'start_date': start, 'end_date': end, 'reason': reason.trim()}).select().single();
      final created = LeaveRequest.fromJson(row);
      notifyLeave(created.id);
      return created;
    });

/// Requester withdraws a pending request. Throws when it was reviewed in the meantime.
Future<void> cancelLeave(String id) => _guard(() async {
      final rows = await supabase.from('leave_requests').update({'status': 'cancelled'}).eq('id', id).eq('status', 'pending').select('id');
      if (rows.isEmpty) throw Exception('This request was already reviewed. Pull to refresh.');
    });

/// Approves / rejects the still-pending [ids] (the DB trigger stamps reviewer + time). Returns the ids actually
/// changed; the others were reviewed by someone else first.
Future<List<String>> reviewLeaves(List<String> ids, {required bool approve, String? note}) => _guard(() async {
      if (ids.isEmpty) return const <String>[];
      final n = note?.trim();
      final rows = await supabase
          .from('leave_requests')
          .update({'status': approve ? 'approved' : 'rejected', 'review_note': n == null || n.isEmpty ? null : n})
          .inFilter('id', ids)
          .eq('status', 'pending')
          .select('id');
      final done = [for (final r in rows) (r['id'] ?? '').toString()];
      for (final id in done) {
        notifyLeave(id);
      }
      return done;
    });

/// Fire-and-forget push + inbox rows for the other side (tutors/admins after a create, student/parents after
/// a review). A failure never reaches the user: the request itself is already saved.
void notifyLeave(String id) => unawaited(api<Object?>('/api/leave-requests/$id/notify', method: 'POST').then((_) {}, onError: (Object _) {}));
