import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:svr_tuition/lib/leave_requests.dart';
import 'package:svr_tuition/screens/shared/leave_approvals_screen.dart';

LeaveRequest _req(String id, String start, String end, {String status = 'pending', String student = 's1'}) => LeaveRequest(
      id: id,
      studentId: student,
      requestedBy: student,
      startDate: start,
      endDate: end,
      reason: 'Sick',
      status: status,
      createdAt: '2026-09-20T10:00:00Z',
    );

void main() {
  test('leaveDays is inclusive and crosses months', () {
    expect(leaveDays('2026-10-14', '2026-10-14'), 1);
    expect(leaveDays('2026-10-30', '2026-11-02'), 4);
    expect(leaveDays('2026-01-01', '2026-03-01'), 60);
  });

  test('leaveOverlaps shares at least one day', () {
    final r = _req('a', '2026-10-10', '2026-10-12');
    expect(leaveOverlaps(r, '2026-10-12', '2026-10-15'), isTrue);
    expect(leaveOverlaps(r, '2026-10-01', '2026-10-10'), isTrue);
    expect(leaveOverlaps(r, '2026-10-13', '2026-10-15'), isFalse);
  });

  group('validateLeave', () {
    const today = '2026-09-27';
    String? v(String? s, String? e, [String reason = 'Fever', List<LeaveRequest> existing = const []]) =>
        validateLeave(start: s, end: e, reason: reason, todayIso: today, existing: existing);

    test('accepts a normal request', () => expect(v('2026-09-28', '2026-09-29'), isNull));
    test('needs both dates in order', () {
      expect(v(null, '2026-09-29'), isNotNull);
      expect(v('2026-09-29', '2026-09-28'), contains('on or after'));
    });
    test('caps at 60 inclusive days', () {
      expect(v('2026-10-01', '2026-11-29'), isNull); // 60 days
      expect(v('2026-10-01', '2026-11-30'), contains('at most 60'));
    });
    test('allows 7 days back, not 8', () {
      expect(v('2026-09-20', '2026-09-20'), isNull);
      expect(v('2026-09-19', '2026-09-20'), contains('7 days ago'));
    });
    test('reason length 3..500 after trimming', () {
      expect(v('2026-09-28', '2026-09-28', '  ab  '), contains('reason'));
      expect(v('2026-09-28', '2026-09-28', 'x' * 501), contains('500'));
      expect(v('2026-09-28', '2026-09-28', 'x' * 500), isNull);
    });
    test('blocks overlap with pending/approved, ignores cancelled/rejected', () {
      expect(v('2026-09-28', '2026-09-30', 'Fever', [_req('a', '2026-09-30', '2026-10-02')]), contains('already covers'));
      expect(v('2026-09-28', '2026-09-30', 'Fever', [_req('a', '2026-09-30', '2026-10-02', status: 'approved')]), isNotNull);
      expect(
        v('2026-09-28', '2026-09-30', 'Fever', [_req('a', '2026-09-30', '2026-10-02', status: 'cancelled'), _req('b', '2026-09-28', '2026-09-28', status: 'rejected')]),
        isNull,
      );
    });
  });

  test('leaveRangeLabel collapses shared month/year', () {
    expect(leaveRangeLabel('2026-10-14', '2026-10-14'), '14 Oct 2026');
    expect(leaveRangeLabel('2026-10-14', '2026-10-16'), '14 – 16 Oct 2026');
    expect(leaveRangeLabel('2026-10-30', '2026-11-02'), '30 Oct – 2 Nov 2026');
    expect(leaveRangeLabel('2026-12-30', '2027-01-02'), '30 Dec 2026 – 2 Jan 2027');
  });

  test('attendanceInRange counts distinct days for that student only', () {
    final r = _req('a', '2026-09-20', '2026-09-22');
    final rows = [
      {'student_id': 's1', 'date': '2026-09-20', 'status': 'absent'},
      {'student_id': 's1', 'date': '2026-09-20', 'status': 'absent'}, // second batch, same day
      {'student_id': 's1', 'date': '2026-09-21', 'status': 'present'},
      {'student_id': 's1', 'date': '2026-09-23', 'status': 'absent'}, // outside the range
      {'student_id': 's2', 'date': '2026-09-21', 'status': 'absent'}, // another student
    ];
    final h = attendanceInRange(r, rows);
    expect(h.marked, 2);
    expect(h.absent, 1);
  });

  test('isLeaveTableMissing recognises PostgREST and Postgres codes only', () {
    expect(isLeaveTableMissing(const PostgrestException(message: 'x', code: 'PGRST205')), isTrue);
    expect(isLeaveTableMissing(const PostgrestException(message: 'relation "public.leave_requests" does not exist', code: '42P01')), isTrue);
    expect(isLeaveTableMissing(const PostgrestException(message: 'permission denied', code: '42501')), isFalse);
    expect(isLeaveTableMissing(Exception('offline')), isFalse);
  });

  test('approvals row: embedded names and the hint survive the cache round trip', () {
    final row = LeaveRequest.fromJson({
      'id': 'a',
      'student_id': 's1',
      'requested_by': 'p1',
      'start_date': '2026-09-28',
      'end_date': '2026-09-29',
      'reason': 'Sick',
      'status': 'pending',
      'created_at': '2026-09-20T10:00:00Z',
      'student': {'full_name': ' Ravi ', 'email': 'ravi@example.com'},
      'requester': {'full_name': '', 'email': 'mum@example.com'},
    });
    expect(row.studentName, 'Ravi');
    expect(row.requesterName, 'mum@example.com'); // no name on file: the email, as the old lookup did

    final back = LeaveApprovalItem.fromJson(LeaveApprovalItem(row, (marked: 2, absent: 1)).toJson());
    expect(back.id, 'a');
    expect(back.request.startDate, '2026-09-28');
    expect(back.studentName, 'Ravi');
    expect(back.requesterName, 'mum@example.com');
    expect(back.hint, (marked: 2, absent: 1));

    // The student applied themselves: no "Applied by <parent>"; names RLS hid fall back to labels.
    final own = LeaveApprovalItem.fromJson(LeaveApprovalItem(_req('b', '2026-10-01', '2026-10-01')).toJson());
    expect(own.requesterName, isNull);
    expect(own.studentName, 'Student');
    expect(own.hint, isNull);
    final hidden = LeaveApprovalItem(LeaveRequest.fromJson({'id': 'c', 'student_id': 's1', 'requested_by': 'p1', 'start_date': '2026-10-01', 'end_date': '2026-10-01'}));
    expect(hidden.requesterName, 'Parent');
  });

  test('leaveHintWindow spans only the requests that have started, never past today', () {
    const today = '2026-09-27';
    expect(leaveHintWindow([_req('a', '2026-09-28', '2026-09-30')], today), isNull); // all ahead: nothing can be marked yet
    expect(leaveHintWindow(const [], today), isNull);
    expect(
      leaveHintWindow([_req('a', '2026-09-20', '2026-09-22'), _req('b', '2026-09-25', '2026-10-05'), _req('c', '2026-11-01', '2026-11-02')], today),
      (from: '2026-09-20', to: today),
    );
    expect(leaveHintWindow([_req('a', '2026-09-20', '2026-09-22')], today), (from: '2026-09-20', to: '2026-09-22'));
  });

  test('leaveCountsAfterReview moves the reviewed requests between the tab badges', () {
    const counts = {'pending': 5, 'approved': 2, 'rejected': 1};
    expect(leaveCountsAfterReview(counts, 3, 'approved'), {'pending': 2, 'approved': 5, 'rejected': 1});
    expect(leaveCountsAfterReview(counts, 1, 'rejected'), {'pending': 4, 'approved': 2, 'rejected': 2});
    expect(leaveCountsAfterReview(const {'pending': 1}, 2, 'approved'), {'pending': 0, 'approved': 2}); // stale badge: never negative
    expect(identical(leaveCountsAfterReview(counts, 0, 'approved'), counts), isTrue);
  });
}
