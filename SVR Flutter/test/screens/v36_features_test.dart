// v3.6 admin + tutor features: global search, tutor activity, fee defaulters, family alerts, My Students and the
// tutor Today board. Pure logic first, then layout at the sizes that break real phones (any RenderFlex overflow
// fails). Harness as in class_qr_layout_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/announcements.dart' show announceMessageMax, announceTargetsMax, announceTitleMax, validateAnnouncement;
import 'package:svr_tuition/lib/tuition_dues.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/screens/admin/components/admin_data.dart';
import 'package:svr_tuition/screens/admin/components/family_notify.dart';
import 'package:svr_tuition/screens/admin/payments/defaulters_view.dart';
import 'package:svr_tuition/screens/admin/payments/payments_common.dart';
import 'package:svr_tuition/screens/admin/search_screen.dart';
import 'package:svr_tuition/screens/admin/tutor_activity_screen.dart';
import 'package:svr_tuition/screens/tutor/components/today_board.dart';
import 'package:svr_tuition/screens/tutor/students_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];
const _long = 'Venkatasubramaniam Krishnamoorthy Iyengar';
const _email = 'venkatasubramaniam.krishnamoorthy@example.com';
const _longBatch = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))),
      ),
    ),
  );
  await tester.pump();
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build());
    });
  }
}

Future<void> _loadRoboto() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
  final dir = Directory('$flutterRoot/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

Profile _profile(String id, String name, {String? fatherPhone}) => Profile.fromJson({
  'id': id,
  'email': '$id@example.com',
  'full_name': name,
  'role': 'student',
  'is_active': true,
  'father_phone': fatherPhone,
  'created_at': '2025-01-05T00:00:00Z',
});

MonthDueState _month(int m, int y) => MonthDueState(
  month: m,
  year: y,
  monthName: const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][m - 1],
  shortMonthName: 'M$m',
  status: MonthStatus.values.first,
  amountPaise: 100000,
  paymentRecord: null,
  canPay: true,
  label: '',
);

StudentDuesItem _owes(String id, String name, List<MonthDueState> unpaid, {int? total, String? phone = '9876543210'}) => StudentDuesItem(
  student: _profile(id, name, fatherPhone: phone),
  payments: const [],
  dues: StudentDuesSummary(
    months: unpaid,
    monthlyFeePaise: 100000,
    totalPaidPaise: 0,
    thisYearPaidPaise: 0,
    previousDuesPaise: 0,
    currentMonthDuePaise: unpaid.isEmpty ? 0 : 100000,
    totalDuePaise: total ?? unpaid.length * 100000,
    oldestUnpaidMonth: unpaid.firstOrNull,
    currentMonthState: null,
    nextMonthState: null,
    unpaidMonths: unpaid,
    advanceMonths: const [],
    availableYears: const [2026],
  ),
);

TutorActivity _tutor({bool busy = true}) => TutorActivity(
  id: 't1',
  name: _long,
  email: _email,
  phone: '+91 98765 43210',
  active: true,
  batches: [
    TutorBatchActivity(id: 'b1', name: _longBatch, students: 64, sheets: busy ? 18 : 0, missedDays: busy ? 3 : 0, toGrade: busy ? 27 : 0, openDoubts: busy ? 6 : 0),
    const TutorBatchActivity(id: 'b2', name: 'Maths A', students: 12, sheets: 9, missedDays: 0, toGrade: 0, openDoubts: 0),
  ],
  students: 76,
  sheets: busy ? 27 : 9,
  qrSaves: busy ? 20 : null,
  manualSaves: busy ? 7 : null,
  homework: 14,
  tests: 3,
  doubtsAnswered: busy ? 11 : null,
  lastActive: busy ? '2026-09-27T12:30:00Z' : null,
);

void main() {
  setUpAll(_loadRoboto);

  group('admin search', () {
    test('recent searches: newest first, no duplicates in any case, capped, short terms ignored', () {
      expect(pushRecent(const ['arun', 'Maths'], ' ARUN '), ['ARUN', 'Maths']);
      expect(pushRecent(const ['a', 'b'], 'x'), ['a', 'b']);
      expect(pushRecent([for (var i = 0; i < 12; i++) 'term $i'], 'new one').length, 8);
      expect(pushRecent(const [], 'x' * 60).single.length, 40);
    });

    test('a student found through a parent shows that parent', () {
      const row = {'full_name': 'Arun K', 'email': 'arun@example.com', 'phone': '9000000001', 'father_name': 'Kumar', 'father_phone': '9876543210'};
      expect(studentSubtitle(row, 'arun'), 'arun@example.com · 9000000001');
      expect(studentSubtitle(row, '98765'), 'Father · Kumar · 9876543210');
      expect(studentSubtitle(const {'full_name': 'No Contact'}, 'no'), '');
    });

    test('groups: capped with "see all", empty groups dropped, batches titled by name', () {
      final students = [for (var i = 0; i < searchGroupLimit + 1; i++) {'id': 's$i', 'full_name': 'Student $i', 'email': 's$i@example.com'}];
      final groups = buildSearchGroups(term: 'stu', students: students, batches: const [{'id': 'b1', 'name': 'Maths A', 'subject': 'Class 10', 'is_active': false}]);
      expect(groups.map((g) => g.kind), [SearchKind.students, SearchKind.batches]);
      expect(groups.first.hits.length, searchGroupLimit);
      expect(groups.first.hasMore, isTrue);
      expect(groups.first.hits.first.listQuery, 's0@example.com');
      expect(groups.last.hits.single.title, 'Maths A');
      expect(groups.last.hits.single.active, isFalse);
      expect(groups.last.hasMore, isFalse);
    });

    test('payment totals tolerate numerics sent as strings and junk rows', () {
      final totals = parsePaymentTotals([
        {'status': 'pending', 'count': 3, 'amount': '450000'},
        {'status': 'paid', 'count': '12', 'amount': 1800000.0},
        'junk',
        {'count': 1},
      ]);
      expect(totals['pending'], (count: 3, amount: 450000));
      expect(totals['paid'], (count: 12, amount: 1800000));
      expect(totals.length, 2);
      expect(parsePaymentTotals(null), isEmpty);
    });
  });

  group('tutor activity', () {
    List<TutorActivity> fold({List<Map<String, dynamic>>? checkins, List<Map<String, dynamic>>? replies, List<String>? doubts}) => aggregateTutorActivity(
      tutors: const [
        {'id': 't1', 'full_name': 'Asha', 'email': 'asha@example.com', 'is_active': true},
        {'id': 't2', 'full_name': '', 'email': 'ravi@example.com', 'is_active': true},
        {'id': 't3', 'full_name': 'Zed', 'email': 'zed@example.com', 'is_active': false},
      ],
      batchTutors: const [
        {'tutor_id': 't1', 'batch_id': 'b1'},
        {'tutor_id': 't2', 'batch_id': 'b2'},
        {'tutor_id': 't2', 'batch_id': 'gone'},
      ],
      batches: const [
        {'id': 'b1', 'name': 'Maths A'},
        {'id': 'b2', 'name': 'Physics B'},
      ],
      enrollments: const [
        {'batch_id': 'b1', 'student_id': 's1'},
        {'batch_id': 'b1', 'student_id': 's2'},
        {'batch_id': 'b2', 'student_id': 's2'},
      ],
      // b1 met on Mon 7 and Mon 14 Sep; the centre also took attendance on Mon 21 (b2), so b1 missed that Monday.
      attendance: const [
        {'batch_id': 'b1', 'date': '2026-09-07', 'marked_by': 't1', 'created_at': '2026-09-07T12:00:00Z'},
        {'batch_id': 'b1', 'date': '2026-09-07', 'marked_by': 't1', 'created_at': '2026-09-07T12:00:01Z'},
        {'batch_id': 'b1', 'date': '2026-09-14', 'marked_by': 't1', 'created_at': '2026-09-14T12:00:00Z'},
        {'batch_id': 'b2', 'date': '2026-09-21', 'marked_by': 't2', 'created_at': '2026-09-21T12:00:00Z'},
        {'batch_id': 'b2', 'date': '2026-12-31', 'marked_by': 't2', 'created_at': '2026-12-31T12:00:00Z'},
      ],
      checkins: checkins,
      created: const [
        {'kind': 'homework', 'by': 't1'},
        {'kind': 'homework', 'by': 't1'},
        {'kind': 'test', 'by': 't2'},
      ],
      pendingBatchIds: const ['b1', 'b1', 'b2'],
      graded: const [
        {'by': 't1', 'at': '2026-09-20T09:00:00Z'},
      ],
      replies: replies,
      openDoubtBatchIds: doubts,
      today: '2026-09-28',
    );

    test('counts registers once per batch and day, infers missed class days, ignores future rows', () {
      final all = fold(checkins: const [], replies: const [], doubts: const []);
      final asha = all.firstWhere((t) => t.id == 't1');
      expect(asha.sheets, 2);
      expect(asha.students, 2);
      expect(asha.batches.single.sheets, 2);
      expect(asha.batches.single.missedDays, 1);
      expect(asha.toGrade, 2);
      expect(asha.homework, 2);
      expect(asha.lastActive, '2026-09-20T09:00:00Z');
      final ravi = all.firstWhere((t) => t.id == 't2');
      expect(ravi.name, 'ravi@example.com', reason: 'falls back to the email when no name is set');
      expect(ravi.batches.map((b) => b.id), ['b2'], reason: 'a link to a batch that is gone is dropped');
      expect(ravi.sheets, 1, reason: 'the December row is after today');
      expect(ravi.tests, 1);
    });

    test('who needs a look comes first, deactivated tutors last', () {
      expect(fold(checkins: const [], replies: const [], doubts: const []).map((t) => t.id), ['t1', 't2', 't3']);
    });

    test('sources that are not available read as unknown, not zero', () {
      final t = fold().first;
      expect(t.qrSaves, isNull);
      expect(t.manualSaves, isNull);
      expect(t.doubtsAnswered, isNull);
      final known = fold(
        checkins: const [
          {'source': 'save', 'tutor_id': 't1'},
          {'source': 'manual', 'tutor_id': 't1'},
          {'source': 'manual', 'tutor_id': 't1'},
          {'source': 'scan', 'tutor_id': 't1'},
        ],
        replies: const [
          {'sender_id': 't1', 'doubt_id': 'd1'},
          {'sender_id': 't1', 'doubt_id': 'd1'},
          {'sender_id': 't1', 'doubt_id': 'd2'},
        ],
        doubts: const ['b1'],
      ).firstWhere((t) => t.id == 't1');
      expect((known.qrSaves, known.manualSaves, known.doubtsAnswered, known.openDoubts), (1, 2, 2, 1));
    });

    test('round-trips through the cache; six months back across a year end', () {
      final back = TutorActivity.fromJson(_tutor().toJson());
      expect((back.name, back.batches.length, back.missedDays, back.qrSaves, back.lastActive), (_long, 2, 3, 20, '2026-09-27T12:30:00Z'));
      final months = recentActivityMonths();
      expect(months.length, 6);
      for (var i = 1; i < months.length; i++) {
        final a = months[i - 1], b = months[i];
        expect(a.month == 1 ? (b.month, b.year) : (b.month, b.year), a.month == 1 ? (12, a.year - 1) : (a.month - 1, a.year));
      }
    });
  });

  group('fee defaulters and family alerts', () {
    test('longest overdue first, then the larger amount; paid-up students left out', () {
      final list = feeDefaulters([
        _owes('a', 'One month', [_month(9, 2026)]),
        _owes('b', 'Paid', const [], total: 0),
        _owes('c', 'Three months', [_month(7, 2026), _month(8, 2026), _month(9, 2026)]),
        _owes('d', 'One month, more', [_month(9, 2026)], total: 250000),
      ]);
      expect(list.map((i) => i.student.id), ['c', 'd', 'a']);
      expect(feeDefaulters(list, minMonths: 2).map((i) => i.student.id), ['c']);
    });

    test('unpaid months: the year once when shared', () {
      expect(unpaidMonthsLabel(_owes('a', 'A', [_month(8, 2026), _month(9, 2026)]).dues), 'Aug, Sep 2026');
      expect(unpaidMonthsLabel(_owes('a', 'A', [_month(12, 2025), _month(1, 2026)]).dues), 'Dec 2025, Jan 2026');
      expect(unpaidMonthsLabel(_owes('a', 'A', const [], total: 0).dues), '');
    });

    test('one family target per student, de-duplicated and capped', () {
      expect(familyRecipients(const ['a', 'b', 'a', '']), ['family:a', 'family:b']);
      expect(familyRecipients([for (var i = 0; i < announceTargetsMax + 50; i++) 's$i']).length, announceTargetsMax);
      expect(familiesLabel(1, name: ' Arun '), "Arun's family");
      expect(familiesLabel(1), '1 family');
      expect(familiesLabel(4, name: 'Arun'), '4 families');
    });

    test('every prefilled alert can be sent as it is', () {
      final alerts = [
        lowAttendanceAlert(name: _long, month: 'September 2026', percent: 62, attended: 13, total: 21),
        lowAttendanceAlert(month: 'September 2026', threshold: 75),
        lateArrivalAlert(name: _long, month: 'September 2026', times: 5),
        lateArrivalAlert(month: 'September 2026'),
        feesDueAlert(name: _long, months: 'Jun, Jul, Aug, Sep 2026', total: '₹8,000'),
        feesDueAlert(),
      ];
      for (final a in alerts) {
        expect(a.title.length, lessThanOrEqualTo(announceTitleMax));
        expect(a.message.length, lessThanOrEqualTo(announceMessageMax));
        expect(validateAnnouncement(title: a.title, message: a.message, recipients: const ['family:x']), isNull, reason: a.title);
        expect(a.link, startsWith('/parent/'));
      }
      expect(alerts[1].message, contains('your ward'));
      expect(alerts[0].message, contains('62% (13 of 21 classes)'));
    });
  });

  group('my students', () {
    final roster = foldTutorStudents(
      profiles: const [
        {'id': 's1', 'full_name': 'Meena', 'email': 'meena@example.com', 'phone': '+91 90000 00001', 'mother_phone': '98765 43210'},
        {'id': 's2', 'full_name': ' ', 'email': 'arun@example.com', 'father_phone': '9111111111'},
        {'id': 's3', 'full_name': 'Bala', 'email': 'bala@example.com'},
      ],
      enrollments: const [
        {'student_id': 's1', 'batch_id': 'b1'},
        {'student_id': 's1', 'batch_id': 'b2'},
        {'student_id': 's1', 'batch_id': 'b1'},
        {'student_id': 's2', 'batch_id': 'b2'},
        {'student_id': 's3', 'batch_id': 'b1'},
      ],
      attendance: const [
        {'student_id': 's1', 'status': 'present'},
        {'student_id': 's1', 'status': 'late'},
        {'student_id': 's1', 'status': 'absent'},
        {'student_id': 's1', 'status': 'absent'},
        {'student_id': 's2', 'status': 'present'},
      ],
      payments: const [
        {'student_id': 's1', 'status': 'pending', 'transaction_id': 'UTR123'},
        {'student_id': 's2', 'status': 'paid'},
        {'student_id': 's2', 'status': 'pending', 'proof_url': 'x'},
      ],
    );

    test('joins batches, this month attendance and fee state, sorted by name', () {
      expect(roster.map((s) => s.displayName), ['arun@example.com', 'Bala', 'Meena']);
      final meena = roster.last;
      expect(meena.batchIds, ['b1', 'b2']);
      expect((meena.marked, meena.attended, meena.percent), (4, 2, 50));
      expect(meena.fee, FeeState.awaiting);
      expect(meena.familyPhone, '98765 43210');
      expect(roster.first.fee, FeeState.paid, reason: 'a paid row wins over a later pending one');
      expect(roster[1].fee, FeeState.due);
      expect(roster[1].percent, isNull, reason: 'no class marked yet');
    });

    test('an unreadable source leaves the figure unknown', () {
      final bare = foldTutorStudents(profiles: const [{'id': 's1', 'full_name': 'Meena', 'email': 'm@example.com'}], enrollments: const []);
      expect((bare.single.marked, bare.single.fee), (null, null));
    });

    test('search by name, email or phone digits; batch and flag filters', () {
      List<String> ids(List<TutorStudent> l) => [for (final s in l) s.id];
      expect(ids(filterTutorStudents(roster, query: 'MEE')), ['s1']);
      expect(ids(filterTutorStudents(roster, query: '98765 43210')), ['s1']);
      expect(ids(filterTutorStudents(roster, query: '91')), isEmpty, reason: 'two digits are too few to match numbers');
      expect(ids(filterTutorStudents(roster, batchId: 'b2')), ['s2', 's1']);
      expect(ids(filterTutorStudents(roster, filter: StudentFilter.feeDue)), ['s3']);
      expect(ids(filterTutorStudents(roster, filter: StudentFilter.lowAttendance)), ['s1']);
      expect(TutorStudentsData.fromJson(TutorStudentsData(batches: const {'b1': 'Maths A'}, students: roster).toJson()).students.last.fee, FeeState.awaiting);
    });
  });

  group('tutor today board', () {
    test('weekday and schedule', () {
      expect(weekdayNameOf('2026-09-28'), 'monday');
      expect(weekdayNameOf('2026-09-27'), 'sunday');
      expect(isScheduledOn(const {'days': ['Monday', 'thursday'], 'time': '5:00 PM'}, 'monday'), isTrue);
      expect(isScheduledOn(const {'days': ['tuesday']}, 'monday'), isFalse);
      expect(isScheduledOn(null, 'monday'), isFalse);
      expect(scheduleTimeOf(const {'time': '5:00 PM'}), '5:00 PM');
      expect(scheduleTimeOf(const {}), 'Time TBD');
    });

    test('classes still to mark; cache round trip keeps unknown counts unknown', () {
      const snap = TodaySnapshot(
        date: '2026-09-28',
        classes: [
          TodayClass(batchId: 'b1', name: 'Maths A', time: '5:00 PM', state: RegisterState.notMarked),
          TodayClass(batchId: 'b2', name: 'Physics B', time: '6:30 PM', state: RegisterState.saved),
          TodayClass(batchId: 'b3', name: 'Chem C', time: '7:30 PM', state: RegisterState.queued),
        ],
        absent: 4,
        feeApprovals: 2,
      );
      expect(snap.toMark.map((c) => c.batchId), ['b1', 'b3']);
      final back = TodaySnapshot.fromJson(snap.toJson());
      expect(back.classes.map((c) => c.state), [RegisterState.notMarked, RegisterState.saved, RegisterState.queued]);
      expect((back.absent, back.late, back.leaveRequests, back.feeApprovals), (4, null, null, 2));
    });
  });

  group('layout', () {
    final groups = buildSearchGroups(
      term: 'venkat',
      students: [for (var i = 0; i < 9; i++) {'id': 's$i', 'full_name': '$_long $i', 'email': _email, 'phone': '+91 98765 43210', 'is_active': i.isEven}],
      parents: const [{'id': 'p1', 'full_name': _long, 'email': _email, 'phone': '+91 98765 43210'}],
      batches: const [{'id': 'b1', 'name': _longBatch, 'subject': 'Class 12 CBSE'}],
    );
    _forEachSize('search results', () => SearchResultsView(groups: groups, onOpen: (_) {}, onSeeAll: (_) {}));
    _forEachSize('recent searches', () => RecentSearches(recents: const ['arun', _long, '98765 43210', _longBatch], onPick: (_) {}, onClear: () {}));

    _forEachSize('tutor activity card', () => TutorActivityCard(tutor: _tutor(), monthLabel: 'September 2026', onOpen: () {}, onCall: () {}, onWhatsApp: () {}));
    _forEachSize('tutor activity card, sources missing', () => TutorActivityCard(tutor: _tutor(busy: false), monthLabel: 'September 2026', onOpen: () {}, onCall: () {}, onWhatsApp: () {}));
    _forEachSize('tutor activity summary', () => TutorActivitySummary(tutors: [_tutor(), _tutor(busy: false)]));
    _forEachSize('tutor activity detail', () => TutorActivityDetail(tutor: _tutor(), monthLabel: 'September 2026', onCall: () {}, onWhatsApp: () {}, onOpenBatch: (_) {}));

    final owing = [
      _owes('a', _long, [_month(6, 2026), _month(7, 2026), _month(8, 2026), _month(9, 2026)], total: 12345600),
      _owes('b', 'Bala', [_month(9, 2026)], phone: null),
    ];
    _forEachSize(
      'fee defaulters',
      () => FeeDefaultersView(
        items: owing,
        searchField: const SizedBox(height: 48),
        emailing: false,
        onEmailAll: () {},
        onNotifyAll: (_) {},
        onOpen: (_) {},
        onRecord: (_) {},
        onRemind: (_) {},
        onNotify: (_) {},
        onCall: (_) {},
      ),
    );
    _forEachSize(
      'fee defaulters, none',
      () => FeeDefaultersView(items: const [], searchField: const SizedBox(height: 48), emailing: true, onEmailAll: () {}, onNotifyAll: (_) {}, onOpen: (_) {}, onRecord: (_) {}, onRemind: (_) {}, onNotify: (_) {}, onCall: (_) {}),
    );
    _forEachSize(
      'family alert picker',
      () => FamilyAlertPicker(
        options: [
          FamilyAlertOption(label: 'Low attendance', detail: 'September 2026 is 62% (13 of 21 classes)', icon: Icons.event_busy, alert: lowAttendanceAlert(month: 'September 2026')),
          const FamilyAlertOption(label: 'Something else', detail: 'Write your own message', icon: Icons.edit),
        ],
        onPick: (_) {},
      ),
    );

    const student = TutorStudent(id: 's1', fullName: _long, email: _email, phone: '+91 90000 00001', parentPhone: '+91 98765 43210', batchIds: ['b1', 'b2'], marked: 21, attended: 13, fee: FeeState.awaiting);
    _forEachSize('my students row', () => TutorStudentRow(student: student, batches: '$_longBatch, Maths A', month: 'September', onTap: () {}, onMore: () {}));
    _forEachSize('my students row, figures unknown', () => TutorStudentRow(student: const TutorStudent(id: 's2', email: _email), batches: '', month: 'September', onTap: () {}, onMore: () {}));

    const snap = TodaySnapshot(
      date: '2026-09-28',
      classes: [
        TodayClass(batchId: 'b1', name: _longBatch, time: '5:00 PM – 6:30 PM', state: RegisterState.notMarked),
        TodayClass(batchId: 'b2', name: 'Maths A', time: 'Time TBD', state: RegisterState.queued),
        TodayClass(batchId: 'b3', name: 'Chem C', time: '7:30 PM', state: RegisterState.saved),
      ],
      absent: 12,
      late: 3,
      leaveRequests: 4,
      feeApprovals: 108,
      testsToGrade: 27,
    );
    _forEachSize('tutor today board', () => TodayBoardView(data: snap, openDoubts: 6, homeworkToGrade: 140, onMark: (_) {}, onOpenClass: (_) {}, onOpen: (_) {}));
    _forEachSize('tutor today board, offline and bare', () => TodayBoardView(data: const TodaySnapshot(date: '2026-09-28'), offline: true, onMark: (_) {}, onOpenClass: (_) {}, onOpen: (_) {}));
    _forEachSize('tutor today board skeleton', () => const TodayBoardSkeleton());
  });
}
