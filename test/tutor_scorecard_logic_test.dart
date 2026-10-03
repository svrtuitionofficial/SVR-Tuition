import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/admin/activity_screen.dart';
import 'package:svr_tuition/screens/admin/tutor_activity_screen.dart';

void main() {
  group('scoreTutor', () {
    test('perfect tutor scores 100, nothing scores null', () {
      expect(scoreTutor(compliance: 1, gradingHours: 10, responseHours: 1, marksPct: 100).score, 100);
      expect(scoreTutor().score, isNull);
    });

    test('missing parts are re-weighted, not counted as zero', () {
      // Registers only: 50% compliance = 50.
      expect(scoreTutor(compliance: 0.5).score, 50);
      // Registers 100% (40) + marks 50% (15) → (40 + 7.5) / 55.
      expect(scoreTutor(compliance: 1, marksPct: 50).score, (47.5 / 55 * 100).round());
    });

    test('grading blends turnaround and backlog', () {
      // 7 days median → speed 0; 20 waiting → backlog 0.
      expect(scoreTutor(gradingHours: 168, toGrade: 20).grading, 0);
      // No grading done but 10 waiting: backlog-only 0.5.
      expect(scoreTutor(toGrade: 10).grading, 0.5);
      expect(scoreTutor(gradingHours: 24).grading, 1);
    });

    test('bands', () {
      expect(scoreBand(80), ScoreBand.good);
      expect(scoreBand(79), ScoreBand.fair);
      expect(scoreBand(59), ScoreBand.low);
      expect(scoreBand(null), ScoreBand.none);
    });
  });

  group('class days', () {
    test('schedule weekdays parse long and short names', () {
      expect(scheduleWeekdays({'days': ['monday', 'Wed', 'x']}), {1, 3});
      expect(scheduleWeekdays(null), isEmpty);
    });

    test('scheduled days before today, today only once marked', () {
      // 2026-09-28 is a Monday; period Mon..Sun 2026-10-04.
      final period = periodDates('2026-10-04', 7);
      expect(period.first, '2026-09-28');
      final due = dueDays(weekdays: {1, 3, 7}, marked: {}, centreDays: {}, period: period, today: '2026-10-04');
      expect(due, {'2026-09-28', '2026-09-30'});
      expect(dueDays(weekdays: {7}, marked: {'2026-10-04'}, centreDays: {}, period: period, today: '2026-10-04'), {'2026-10-04'});
    });

    test('no schedule: centre days on weekdays the batch met', () {
      final due = dueDays(weekdays: {}, marked: {'2026-09-28'}, centreDays: {'2026-09-28', '2026-09-29', '2026-10-05'}, period: const [], today: '2026-10-06');
      expect(due, {'2026-09-28', '2026-10-05'});
    });
  });

  test('aggregate ranks by score, inactive last; medians from timestamps', () {
    final out = aggregateScorecard(ScorecardInput(
      today: '2026-10-04',
      days: 7,
      tutors: [
        {'id': 't1', 'full_name': 'Asha', 'email': 'a@x', 'is_active': true},
        {'id': 't2', 'full_name': 'Bala', 'email': 'b@x', 'is_active': true},
        {'id': 't3', 'full_name': 'Chitra', 'email': 'c@x', 'is_active': false},
      ],
      batchTutors: [
        {'batch_id': 'b1', 'tutor_id': 't1'},
        {'batch_id': 'b2', 'tutor_id': 't2'},
      ],
      batches: [
        {'id': 'b1', 'name': 'Maths', 'schedule': {'days': ['monday', 'wednesday']}},
        {'id': 'b2', 'name': 'Science', 'schedule': {'days': ['monday', 'wednesday']}},
      ],
      enrollments: [
        {'batch_id': 'b1', 'student_id': 's1'},
        {'batch_id': 'b2', 'student_id': 's2'},
      ],
      attendance: [
        {'batch_id': 'b1', 'date': '2026-09-28', 'marked_by': 't1', 'created_at': '2026-09-28T10:00:00Z'},
        {'batch_id': 'b1', 'date': '2026-09-30', 'marked_by': 't1', 'created_at': '2026-09-30T10:00:00Z'},
        {'batch_id': 'b2', 'date': '2026-09-28', 'marked_by': 't2', 'created_at': '2026-09-28T10:00:00Z'},
      ],
      graded: [
        {'by': 't1', 'submitted_at': '2026-09-28T00:00:00Z', 'at': '2026-09-28T10:00:00Z'},
        {'by': 't1', 'submitted_at': '2026-09-28T00:00:00Z', 'at': '2026-09-28T20:00:00Z'},
      ],
      doubts: [
        {'batch_id': 'b2', 'status': 'open', 'created_at': '2026-09-29T00:00:00Z', 'first_response_at': null},
      ],
      exams: [
        {'batch_id': 'b1', 'total_marks': 50, 'marks': [{'score': 40}, {'score': 30}]},
      ],
    ));
    expect(out.map((t) => t.id), ['t1', 't2', 't3']);
    final asha = out.first;
    expect(asha.compliance, 1);
    expect(asha.gradingHours, 15);
    expect(asha.marksPct, 70);
    expect(out[1].compliance, 0.5);
    expect(out[1].openDoubts, 1);
    // JSON round trip (disk cache).
    expect(TutorScore.fromJson(asha.toJson()).parts.score, asha.parts.score);
  });

  group('activity log', () {
    final people = <String, ({String name, String? role})>{
      'a': (name: 'Admin One', role: 'admin'),
      's': (name: 'Student', role: 'student'),
    };
    final row = {
      'id': 'p1',
      'student_id': 's',
      'amount': 150000,
      'status': 'paid',
      'payment_method': 'cash',
      'month': 9,
      'year': 2026,
      'paid_by': 'a',
      'verified_by': 'a',
      'created_at': '2026-09-01T10:00:00Z',
      'verified_at': '2026-09-01T10:00:30Z',
    };

    test('legacy: recorder verifying in the same breath shows once', () {
      final items = legacyEntries([row], null, people);
      expect(items.map((e) => e.action), [AuditAction.recorded]);
      expect(items.single.actorRole, 'admin');
      expect(items.single.studentName, 'Student');
    });

    test('legacy: later approval shows as its own entry; filters narrow', () {
      final later = {...row, 'verified_at': '2026-09-02T10:00:00Z'};
      expect(legacyEntries([later], null, people).map((e) => e.action), [AuditAction.approved, AuditAction.recorded]);
      expect(legacyEntries([later], AuditAction.approved, people).map((e) => e.id), ['v-p1']);
      expect(legacyEntries([later], AuditAction.rejected, people), isEmpty);
    });

    test('audit rows: unknown action → edited, null actor → System, diff detection', () {
      final e = auditEntry({'id': 'x', 'action': 'weird', 'actor_id': null, 'amount': 100, 'old_amount': 50, 'created_at': '2026-09-01T00:00:00Z'}, people);
      expect(e.action, AuditAction.edited);
      expect(e.actorName, 'System');
      expect(e.hasDiff, isTrue);
      expect(parseAuditAction('status_changed'), AuditAction.statusChanged);
      expect(auditKeyset('T', 'i'), 'created_at.lt."T",and(created_at.eq."T",id.lt.i)');
      expect(ActivityFeed.fromJson(ActivityFeed(items: [e], legacy: false, more: true, rows: 1).toJson()).items.single.oldAmount, 50);
    });
  });
}
