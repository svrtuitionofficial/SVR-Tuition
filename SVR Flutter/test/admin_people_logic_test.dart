// Pure logic behind the admin people / batches / exams / import / link-audit fixes.
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/models/batch.dart';
import 'package:svr_tuition/models/batch_tutor.dart';
import 'package:svr_tuition/models/enrollment.dart';
import 'package:svr_tuition/models/parent_student.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/screens/admin/batches_screen.dart';
import 'package:svr_tuition/screens/admin/components/user_manager.dart';
import 'package:svr_tuition/screens/admin/exams_screen.dart';
import 'package:svr_tuition/screens/admin/import_screen.dart';
import 'package:svr_tuition/screens/admin/linking_screen.dart';
import 'package:svr_tuition/screens/admin/people/student_profile_screen.dart';

Profile _p(String id, {String role = 'student', bool active = true, String? createdAt}) =>
    Profile.fromJson({'id': id, 'email': '$id@example.com', 'full_name': 'User $id', 'role': role, 'is_active': active, 'created_at': createdAt ?? '2024-01-05T00:00:00Z'});

Batch _b(String id, {bool active = true}) => Batch.fromJson({'id': id, 'name': 'Batch $id', 'subject': 'Maths', 'is_active': active});

void main() {
  group('import', () {
    test('decodeHtmlEntities handles the escapes the server stored', () {
      expect(decodeHtmlEntities('Maths &amp; Science'), 'Maths & Science');
      expect(decodeHtmlEntities('Class 8 &#x2F; A'), 'Class 8 / A');
      expect(decodeHtmlEntities('Rahul&#x27;s &quot;A&quot; &lt;1&gt; &#39;x&#39;'), 'Rahul\'s "A" <1> \'x\'');
      expect(decodeHtmlEntities('no entities here'), 'no entities here');
      expect(decodeHtmlEntities('&unknown; stays'), '&unknown; stays');
    });

    test('importBatchKey matches an escaped DB name to the plain CSV spelling', () {
      expect(importBatchKey('Maths &amp;  Science '), importBatchKey('maths & science'));
      final rows = validateImport(
        const [ImportRecord(2, {'full_name': 'A', 'email': 'a@x.com', 'password': 'secret1', 'batch': 'Class 8 / A'})],
        batchesByName: {importBatchKey('Class 8 &#x2F; A'): const ImportBatch(id: 'b1', name: 'Class 8 / A')},
        existingEmails: const {},
        defaultPassword: '',
        today: '2026-10-05',
      );
      expect(rows.single.errors, isEmpty);
      expect(rows.single.batch?.id, 'b1');
    });

    test('login list has only created accounts, with the password they got', () {
      final rows = validateImport(
        const [
          ImportRecord(2, {'full_name': 'A', 'email': 'a@x.com', 'password': 'own-pass'}),
          ImportRecord(3, {'full_name': 'B', 'email': 'b@x.com'}),
          ImportRecord(4, {'full_name': 'C', 'email': 'c@x.com'}),
        ],
        batchesByName: const {},
        existingEmails: const {},
        defaultPassword: 'welcome1',
        today: '2026-10-05',
      );
      final csv = importLoginListCsv(rows, const {2: ImportResult(ImportOutcome.created), 3: ImportResult(ImportOutcome.enrolFailed, 'x'), 4: ImportResult(ImportOutcome.failed, 'y')}, 'welcome1');
      expect(csv.split('\n'), ['Name,Email,Temporary Password', 'A,a@x.com,own-pass', 'B,b@x.com,welcome1']);
    });
  });

  group('exams', () {
    test('upcoming ascending first, then past newest first', () {
      final dates = ['2026-09-01', '2026-10-20', '2026-10-05', '2026-08-15', '2026-10-06', '2026-10-05'];
      expect(orderExamDates(dates, '2026-10-05', ExamWhen.all), ['2026-10-05', '2026-10-06', '2026-10-20', '2026-09-01', '2026-08-15']);
      expect(orderExamDates(dates, '2026-10-05', ExamWhen.upcoming), ['2026-10-05', '2026-10-06', '2026-10-20']);
      expect(orderExamDates(dates, '2026-10-05', ExamWhen.past), ['2026-09-01', '2026-08-15']);
    });

    test('form validation: end after start, marks > 0', () {
      Map<String, String> v({String start = '09:00', String end = '12:00', String marks = '100'}) =>
          validateExamForm(name: 'Unit test', batchId: 'b1', date: '2026-10-10', start: start, end: end, totalMarks: marks);
      expect(v(), isEmpty);
      expect(v(end: '09:00').keys, ['end']);
      expect(v(end: '08:30').keys, ['end']);
      expect(v(marks: '0').keys, ['marks']);
      expect(v(marks: 'abc').keys, ['marks']);
      expect(examHhmm('09:30:00'), '09:30');
      expect(examHhmm(null), '');
    });
  });

  group('batch schedule', () {
    test('round-trips the {days, time} JSON the calendars read', () {
      final s = parseBatchSchedule({'days': ['Wed', 'monday', 'fri', 'xx'], 'time': '4:30-17:45'});
      expect(s.days, {'monday', 'wednesday', 'friday'});
      expect((s.start, s.end), ('04:30', '17:45'));
      expect(buildBatchSchedule(s.days, s.start, s.end), {
        'days': ['monday', 'wednesday', 'friday'],
        'time': '04:30-17:45',
      });
      expect(buildBatchSchedule(const {}, '', ''), {'days': <String>[], 'time': ''});
      expect(scheduleLabel({'days': ['saturday', 'sunday'], 'time': '10:00-11:30'}), 'Sat, Sun · 10:00-11:30');
      expect(scheduleLabel(null), '');
    });
  });

  group('link audit', () {
    test('flags missing / deactivated references, tutorless and multi-primary active batches', () {
      final students = {for (final s in [_p('s1'), _p('s2', active: false)]) s.id: s};
      final tutors = {for (final t in [_p('t1', role: 'tutor'), _p('t2', role: 'tutor'), _p('t3', role: 'tutor', active: false)]) t.id: t};
      final parents = {'p1': _p('p1', role: 'parent')};
      final batches = {for (final b in [_b('b1'), _b('b2'), _b('b3', active: false), _b('b4')]) b.id: b};
      final a = auditLinks(
        students: students,
        tutors: tutors,
        parents: parents,
        batches: batches,
        enrollments: [
          Enrollment.fromJson({'id': 'e1', 'student_id': 's1', 'batch_id': 'b1'}), // fine
          Enrollment.fromJson({'id': 'e2', 'student_id': 's2', 'batch_id': 'b1'}), // student deactivated
          Enrollment.fromJson({'id': 'e3', 'student_id': 'gone', 'batch_id': 'b1'}), // student missing
          Enrollment.fromJson({'id': 'e4', 'student_id': 's1', 'batch_id': 'b3'}), // batch deactivated
        ],
        batchTutors: [
          BatchTutor.fromJson({'id': 'l1', 'batch_id': 'b1', 'tutor_id': 't1', 'is_primary': true}),
          BatchTutor.fromJson({'id': 'l2', 'batch_id': 'b1', 'tutor_id': 't2', 'is_primary': true}),
          BatchTutor.fromJson({'id': 'l3', 'batch_id': 'b2', 'tutor_id': 't3'}), // deactivated tutor
          BatchTutor.fromJson({'id': 'l4', 'batch_id': 'b3', 'tutor_id': 't1'}), // inactive batch: kept
        ],
        parentLinks: [
          ParentStudent.fromJson({'id': 'ps1', 'parent_id': 'p1', 'student_id': 's2'}), // deactivated student: fine
          ParentStudent.fromJson({'id': 'ps2', 'parent_id': 'gone', 'student_id': 's1'}),
        ],
      );
      expect(a.enrollments.map((i) => i.row.id), ['e2', 'e3', 'e4']);
      expect(a.tutorLinks.map((i) => i.row.id), ['l3']);
      expect(a.parentLinks.map((i) => i.row.id), ['ps2']);
      expect(a.batchesWithoutTutors.map((b) => b.id), ['b2', 'b4']);
      expect(a.multiPrimary.single.batch.id, 'b1');
      expect(a.total, 3 + 1 + 1 + 2 + 1);
    });
  });

  group('people list', () {
    test('applyRowPatches swaps edited rows in place and drops deleted ones', () {
      final rows = [_p('a'), _p('b'), _p('c')];
      expect(identical(applyRowPatches(rows, const {}, const {}), rows), isTrue);
      final edited = patchedProfile(rows[1], {'id': 'b', 'full_name': 'Renamed', 'phone': '9876543210'});
      expect((edited.id, edited.fullName, edited.phone, edited.email), ('b', 'Renamed', '9876543210', 'b@example.com'));
      final out = applyRowPatches(rows, {'b': edited}, {'c'});
      expect(out.map((p) => p.fullName), ['User a', 'Renamed']);
    });

    test('studentsWithDues keeps only students who owe this year', () {
      final year = DateTime.now().year;
      final owes = _p('owes', createdAt: '$year-01-02T00:00:00Z');
      final paid = _p('paid', createdAt: '$year-01-02T00:00:00Z');
      final payments = [
        for (var m = 12; m >= 1; m--) {'student_id': 'paid', 'amount': 100000, 'status': 'paid', 'month': m, 'year': year, 'created_at': '$year-01-02T00:00:00Z'},
      ];
      expect(studentsWithDues([owes, paid], payments, year).map((s) => s.id), ['owes']);
    });
  });

  group('student profile', () {
    test('attendance summary counts late as attended and lists absences newest first', () {
      final s = summarizeAttendance([
        {'date': '2026-10-01', 'status': 'present'},
        {'date': '2026-10-02', 'status': 'absent'},
        {'date': '2026-10-03', 'status': 'late'},
        {'date': '2026-10-04', 'status': 'absent'},
      ]);
      expect((s.total, s.present, s.late, s.absent, s.percent), (4, 1, 1, 2, 50));
      expect(s.absentDates, ['2026-10-04', '2026-10-02']);
      expect(summarizeAttendance(const []).percent, 0);
      expect(scorePercent(45, 50), 90);
      expect(scorePercent(10, 0), isNull);
    });
  });
}
