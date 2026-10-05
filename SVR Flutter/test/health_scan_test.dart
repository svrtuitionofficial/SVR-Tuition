import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/error_reporter.dart' show errorFingerprint;
import 'package:svr_tuition/screens/admin/health/health_scan.dart';

void main() {
  final now = DateTime(2026, 10, 5, 12);
  Map<String, dynamic> p(String id, String role, {bool active = true, String name = 'X', String? phone, String? father, String? mother}) =>
      {'id': id, 'role': role, 'is_active': active, 'full_name': name, 'phone': phone, 'father_phone': father, 'mother_phone': mother};

  final snap = HealthSnapshot(
    profiles: [
      p('s1', 'student', name: 'Asha', father: '+91 98765 43210'),
      p('s2', 'student', name: 'Bala'),
      p('s3', 'student', name: 'Chitra', active: false),
      p('s4', 'student', name: '', phone: '12345'),
      p('t1', 'tutor', name: 'Tutor One'),
      p('t2', 'tutor', name: 'Old Tutor', active: false),
      p('par1', 'parent', name: 'Ravi', phone: '9876543210'),
      {'id': 's5', 'role': 'student', 'is_active': true, 'full_name': 'Dev', 'is_suspended': true, 'suspension_ends_at': '2026-09-01T00:00:00Z'},
    ],
    batches: [
      {'id': 'b1', 'name': 'Maths 10', 'is_active': true},
      {'id': 'b2', 'name': 'Old batch', 'is_active': false},
      {'id': 'b3', 'name': 'Science', 'is_active': true},
    ],
    enrollments: [
      {'id': 'e1', 'student_id': 's1', 'batch_id': 'b1', 'is_active': true, 'enrolled_at': '2026-01-01'},
      {'id': 'e2', 'student_id': 's1', 'batch_id': 'b1', 'is_active': true, 'enrolled_at': '2026-02-01'},
      {'id': 'e3', 'student_id': 's2', 'batch_id': 'b2', 'is_active': true, 'enrolled_at': '2026-01-01'},
      {'id': 'e4', 'student_id': 's3', 'batch_id': 'b1', 'is_active': true, 'enrolled_at': '2026-01-01'},
      {'id': 'e5', 'student_id': 's5', 'batch_id': 'b3', 'is_active': true, 'enrolled_at': '2026-01-01'},
    ],
    batchTutors: [
      {'id': 'bt1', 'batch_id': 'b1', 'tutor_id': 't1'},
      {'id': 'bt2', 'batch_id': 'b3', 'tutor_id': 't2'},
    ],
    pendingPayments: [
      {'id': 'pay1', 'student_id': 's1', 'status': 'pending', 'amount': 150000, 'created_at': '2026-09-25T10:00:00Z'},
      {'id': 'pay2', 'student_id': 's2', 'status': 'pending', 'amount': 150000, 'created_at': '2026-10-04T10:00:00Z'},
    ],
    payments: [
      {'id': 'pay3', 'student_id': 's1', 'status': 'paid', 'month': 13, 'year': 2026},
    ],
    reportSends: [
      {'student_id': 's1', 'channel': 'email', 'status': 'failed', 'error': 'SMTP 550'},
      {'student_id': 's2', 'channel': 'email', 'status': 'failed', 'error': 'x'},
      {'student_id': 's2', 'channel': 'email', 'status': 'sent'},
      {'student_id': 's4', 'channel': 'email', 'status': 'skipped'},
    ],
    errors: [
      {'id': 'err1', 'kind': 'crash', 'status': 'open', 'message': 'RangeError', 'occurrences': 3, 'last_seen': '2026-10-05T10:00:00Z'},
    ],
    offlineQueue: 2,
  );

  final issues = scanHealth(snap, now);
  HealthIssue issue(String code) => issues.firstWhere((i) => i.code == code);
  List<String> ids(String code) => issue(code).items.map((i) => i.id).toList();

  test('enrollment problems are found with the right rows and fixes', () {
    expect(ids('enrollment-inactive-batch'), ['e3']);
    expect(ids('enrollment-inactive-student'), ['e4']);
    expect(ids('enrollment-duplicate'), ['e2']); // the newer copy; the original is kept
    expect(issue('enrollment-duplicate').fix!.ids, ['e2']);
    expect(ids('student-no-batch'), containsAll(['s2', 's4']));
  });

  test('tutors, parents and profiles', () {
    expect(ids('tutor-link-inactive'), ['bt2']);
    expect(issue('tutor-link-inactive').fix!.safe, isFalse);
    expect(ids('batch-no-tutor'), ['b3']);
    expect(issue('parent-autolink').fix!.rows, [
      {'parent_id': 'par1', 'student_id': 's1', 'relationship': 'father'},
    ]);
    expect(ids('student-no-parent'), containsAll(['s2', 's4', 's5']));
    expect(issue('phone-format').fix!.rows, [
      {'id': 's1', 'field': 'father_phone', 'value': '9876543210'},
    ]);
    expect(ids('phone-invalid'), ['s4|phone']);
    expect(ids('name-missing'), ['s4']);
    expect(issue('suspension-expired').fix!.ids, ['s5']);
  });

  test('fees, report cards, app errors, device queue and score', () {
    expect(ids('payment-proof-waiting'), ['pay1']); // 10 days old; the 1-day-old one is fine
    expect(issue('payment-proof-waiting').severity, HealthSeverity.critical);
    expect(ids('payment-bad-period'), ['pay3']);
    expect(issue('report-email-failed').fix!.ids, ['s1']); // s2 was sent later
    expect(ids('report-no-email'), ['s4']);
    expect(issue('app-errors').severity, HealthSeverity.critical);
    expect(issue('offline-queue').fix!.code, 'flush-offline');
    expect(issues.first.severity, HealthSeverity.critical);
    expect(healthScore(const []), 100);
    expect(healthScore(issues), lessThan(50));
    expect(healthLabel(95), 'Excellent');
  });

  test('phoneKey10 accepts Indian mobiles in any format only', () {
    expect(phoneKey10('+91 98765-43210'), '9876543210');
    expect(phoneKey10('09876543210'), '9876543210');
    expect(phoneKey10('919876543210'), '9876543210');
    expect(phoneKey10('12345'), isNull);
    expect(phoneKey10('1234567890'), isNull);
    expect(phoneKey10(null), isNull);
  });

  test('error fingerprints are stable across ids and numbers, distinct across sites', () {
    final a = errorFingerprint(StateError('Row 12 of 3fa85f64-5717-4562-b3fc-2c963f66afa6 missing'), StackTrace.fromString('#0 Foo.bar (package:svr_tuition/x.dart:12:7)'));
    final b = errorFingerprint(StateError('Row 99 of 1fa85f64-5717-4562-b3fc-2c963f66afa7 missing'), StackTrace.fromString('#0 Foo.bar (package:svr_tuition/x.dart:12:9)'));
    final c = errorFingerprint(StateError('Row 1 missing'), StackTrace.fromString('#0 Other.baz (package:svr_tuition/y.dart:5:1)'));
    expect(a, b);
    expect(a, isNot(c));
    expect(a.length, 16);
  });
}
