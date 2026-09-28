// Monthly attendance register: the fold (marks, late minutes, approved leave, totals), its cache round trip,
// the CSV and the PDF.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/components/attendance/register_data.dart';
import 'package:svr_tuition/components/attendance/register_pdf.dart';

const _students = [RegisterStudent(id: 'a', name: 'Arun'), RegisterStudent(id: 'b', name: 'Bala'), RegisterStudent(id: 'c', name: 'Chitra', active: false)];

Map<String, dynamic> _row(String id, String date, String status, {int? late, String? notes}) => {
  'student_id': id,
  'date': date,
  'status': status,
  'late_minutes': late,
  'notes': notes,
};

AttendanceRegister _september() => buildRegister(
  year: 2026,
  month: 9,
  students: _students,
  todayIso: '2026-09-20',
  attendance: [
    _row('a', '2026-09-01', 'present'),
    _row('a', '2026-09-02', 'late', late: 30),
    _row('a', '2026-09-03', 'absent'),
    _row('b', '2026-09-01', 'absent', notes: 'Approved leave'),
    _row('b', '2026-09-02', 'late'),
    _row('b', '2026-09-03', 'absent'),
    _row('c', '2026-09-01', 'present'),
    // Other months, unknown students and malformed rows are ignored.
    _row('a', '2026-08-31', 'absent'),
    _row('zz', '2026-09-01', 'present'),
    _row('a', '2026-09', 'present'),
    _row('a', '2026-09-04', 'holiday'),
  ],
  leaves: [
    // Covers a marked absence (3rd), a past day without a class (4th: stays blank) and days still to come.
    {'student_id': 'b', 'start_date': '2026-09-03', 'end_date': '2026-09-04'},
    {'student_id': 'a', 'start_date': '2026-09-21', 'end_date': '2026-09-22'},
    {'student_id': 'a', 'start_date': '2026-10-01', 'end_date': '2026-10-02'},
  ],
);

void main() {
  test('month helpers', () {
    expect(daysInMonth(2026, 2), 28);
    expect(daysInMonth(2028, 2), 29);
    expect(daysInMonth(2026, 9), 30);
    expect(shiftMonth(2026, 1, -1), (year: 2025, month: 12));
    expect(shiftMonth(2026, 12, 1), (year: 2027, month: 1));
    expect(registerMonthLabel(2026, 9), 'September 2026');
  });

  test('cells: P / A / L with minutes, leave, blank days', () {
    final r = _september();
    expect(r.days, 30);
    expect([for (var d = 1; d <= 4; d++) r.cellLabel(0, d)], ['P', 'L', 'A', '']);
    expect(r.describe(0, 2), 'Late · 30 min');
    expect(r.describe(1, 2), 'Late');
    expect(r.cellLabel(1, 1), 'LV'); // absent with the leave note
    expect(r.cellLabel(1, 3), 'LV'); // absent inside an approved leave
    expect(r.describe(1, 3), 'Absent · approved leave');
    expect(r.cellLabel(1, 4), ''); // leave on a past day without a class: blank
    expect(r.cellLabel(0, 21), 'LV'); // leave still to come
    expect(r.describe(0, 21), 'On approved leave');
    expect(r.describe(0, 10), 'Not marked');
    expect(r.dateOf(7), '2026-09-07');
    expect(r.weekdayLetter(6), 'S'); // 6 Sep 2026 is a Sunday
    expect(r.isSunday(6), isTrue);
  });

  test('totals per student and per day; upcoming leave is not counted', () {
    final r = _september();
    final a = r.studentTotals[0], b = r.studentTotals[1];
    expect((a.present, a.late, a.absent, a.leave, a.lateMinutes, a.percent), (1, 1, 1, 0, 30, 67));
    expect((b.present, b.late, b.absent, b.leave, b.percent), (0, 1, 0, 2, 33));
    expect(r.studentTotals[2].percent, 100);
    final d1 = r.dayTotals[0];
    expect((d1.present, d1.late, d1.absent, d1.leave), (2, 0, 0, 1));
    expect(r.classHeld(3), isTrue);
    expect(r.classHeld(4), isFalse);
    expect(r.classDays, 3);
    expect(r.percent, 57); // 4 attended of 7 marked
  });

  test('empty roster and empty month', () {
    final none = buildRegister(year: 2026, month: 9, students: const [], attendance: const []);
    expect(none.students, isEmpty);
    expect((none.percent, none.classDays), (null, 0));
    final blank = buildRegister(year: 2026, month: 9, students: _students, attendance: const []);
    expect(blank.studentTotals.every((t) => t.percent == null && t.marked == 0), isTrue);
  });

  test('cache JSON round trip keeps cells, minutes and leave; a roster mismatch is rejected', () {
    final r = _september();
    final back = AttendanceRegister.fromJson(Map<String, dynamic>.from(jsonDecode(jsonEncode(r.toJson())) as Map));
    expect(back.marks, r.marks);
    expect(back.lateMinutes, r.lateMinutes);
    expect(back.leave, r.leave);
    expect(back.students.map((s) => (s.id, s.name, s.active)), r.students.map((s) => (s.id, s.name, s.active)));
    expect(back.studentTotals[0].percent, 67);
    final bad = r.toJson()..['marks'] = '0123';
    expect(() => AttendanceRegister.fromJson(bad), throwsFormatException);
  });

  test('CSV: a column per day, totals, per-day rows', () {
    final lines = registerCsv(_september()).split('\n');
    expect(lines, hasLength(1 + 3 + 3));
    final head = lines.first.split(',');
    expect(head.length, 1 + 30 + registerTotalHeaders.length);
    expect(head.sublist(0, 3), ['Student', '1 T', '2 W']);
    expect(lines[1].split(',').sublist(0, 4), ['Arun', 'P', 'L 30', 'A']);
    expect(lines[1].split(',').sublist(31), ['1', '1', '1', '0', '67', '30']);
    expect(lines[2].split(',').sublist(0, 4), ['Bala', 'LV', 'L', 'LV']);
    expect(lines[4].split(',').sublist(0, 5), ['Present (day)', '2', '0', '0', '']);
    expect(lines[6].split(',').sublist(0, 4), ['Absent (day)', '1', '0', '2']);
  });

  test('file name is safe for any batch name', () {
    expect(registerFileName('Maths – Batch A', 2026, 9), 'SVR-attendance-Maths-Batch-A-2026-09');
    expect(registerFileName('கணிதம்', 2026, 12), 'SVR-attendance-batch-2026-12');
  });

  test('PDF: 60 students × 31 days builds, with typographic characters in names', () async {
    final students = [for (var i = 0; i < 60; i++) RegisterStudent(id: 's$i', name: 'Student “$i” – Venkatasubramaniam Krishnamoorthy')];
    final r = buildRegister(
      year: 2026,
      month: 10,
      students: students,
      attendance: [
        for (var d = 1; d <= 31; d++)
          for (var i = 0; i < 60; i++)
            _row('s$i', '2026-10-${d.toString().padLeft(2, '0')}', const ['present', 'absent', 'late'][(i + d) % 3], late: (i + d) % 3 == 2 ? 15 : null),
      ],
    );
    expect(r.classDays, 31);
    final bytes = await registerPdf(r, batchName: 'Maths – Batch A', generatedOn: '28 Sep 2026');
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(10000));
  });
}
