/// Monthly attendance register: model, fold and CSV. Plain Dart only (no widgets, no clients), so the register
/// crosses an isolate boundary for the PDF and the fold itself can run off the UI thread.
library;

import 'dart:typed_data';

import '../../lib/share.dart' show toCsv;

/// Cell codes in [AttendanceRegister.marks].
const markNone = 0, markPresent = 1, markAbsent = 2, markLate = 3;

/// `attendance.notes` written for an absentee on approved leave.
const registerLeaveNote = 'Approved leave';

const _weekdayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
const _monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

String _pad2(int n) => n.toString().padLeft(2, '0');

int daysInMonth(int year, int month) => DateTime.utc(year, month + 1, 0).day;

/// "September 2026"
String registerMonthLabel(int year, int month) => '${_monthNames[month - 1]} $year';

/// The month before / after ([delta] = -1 / +1), rolling over the year.
({int year, int month}) shiftMonth(int year, int month, int delta) {
  final d = DateTime.utc(year, month + delta, 1);
  return (year: d.year, month: d.month);
}

class RegisterStudent {
  final String id;
  final String name;

  /// false when the student is only here through past marks (no longer actively enrolled in the batch).
  final bool active;
  const RegisterStudent({required this.id, required this.name, this.active = true});
}

class RegisterTotals {
  final int present, late, absent, leave, lateMinutes;
  const RegisterTotals({this.present = 0, this.late = 0, this.absent = 0, this.leave = 0, this.lateMinutes = 0});

  /// Classes with a mark (leave days are marked absences).
  int get marked => present + late + absent + leave;
  int get attended => present + late;

  /// Same rate as everywhere else in the app: attended / marked. Null before the first mark.
  int? get percent => marked == 0 ? null : (attended / marked * 100).round();
}

class AttendanceRegister {
  final int year;
  final int month;
  final int days;
  final List<RegisterStudent> students;

  /// `students.length * days` cell codes, one row per student.
  final Uint8List marks;

  /// Cell index → minutes late (only for [markLate] cells with a recorded time).
  final Map<int, int> lateMinutes;

  /// Cell indexes covered by an approved leave.
  final Set<int> leave;
  final List<RegisterTotals> studentTotals;
  final List<RegisterTotals> dayTotals;

  AttendanceRegister._(this.year, this.month, this.days, this.students, this.marks, this.lateMinutes, this.leave, this.studentTotals, this.dayTotals);

  /// Totals are derived here, so a register read back from the cache always agrees with its cells.
  factory AttendanceRegister({
    required int year,
    required int month,
    required List<RegisterStudent> students,
    required Uint8List marks,
    Map<int, int> lateMinutes = const {},
    Set<int> leave = const {},
  }) {
    final days = daysInMonth(year, month);
    assert(marks.length == students.length * days);
    final perStudent = <RegisterTotals>[];
    final day = List.generate(days, (_) => [0, 0, 0, 0]); // present, late, absent, leave
    for (var r = 0; r < students.length; r++) {
      var p = 0, l = 0, a = 0, lv = 0, mins = 0;
      for (var d = 0; d < days; d++) {
        final i = r * days + d;
        switch (marks[i]) {
          case markPresent:
            p++;
            day[d][0]++;
          case markLate:
            l++;
            mins += lateMinutes[i] ?? 0;
            day[d][1]++;
          case markAbsent:
            if (leave.contains(i)) {
              lv++;
              day[d][3]++;
            } else {
              a++;
              day[d][2]++;
            }
        }
      }
      perStudent.add(RegisterTotals(present: p, late: l, absent: a, leave: lv, lateMinutes: mins));
    }
    return AttendanceRegister._(year, month, days, students, marks, lateMinutes, leave, perStudent, [
      for (final d in day) RegisterTotals(present: d[0], late: d[1], absent: d[2], leave: d[3]),
    ]);
  }

  int indexOf(int row, int day) => row * days + day - 1;
  int mark(int row, int day) => marks[indexOf(row, day)];
  bool onLeave(int row, int day) => leave.contains(indexOf(row, day));
  bool classHeld(int day) => dayTotals[day - 1].marked > 0;
  int get classDays => dayTotals.where((d) => d.marked > 0).length;

  /// `yyyy-MM-dd` of [day] (1-based).
  String dateOf(int day) => '$year-${_pad2(month)}-${_pad2(day)}';
  String weekdayLetter(int day) => _weekdayLetters[DateTime.utc(year, month, day).weekday - 1];
  bool isSunday(int day) => DateTime.utc(year, month, day).weekday == DateTime.sunday;
  String get monthLabel => registerMonthLabel(year, month);

  /// Whole-batch rate for the month; null when nothing is marked.
  int? get percent {
    var marked = 0, attended = 0;
    for (final t in studentTotals) {
      marked += t.marked;
      attended += t.attended;
    }
    return marked == 0 ? null : (attended / marked * 100).round();
  }

  /// "P", "A", "L", "LV" or "" — what the grid, the CSV and the PDF print in a cell.
  String cellLabel(int row, int day) {
    final i = indexOf(row, day);
    if (leave.contains(i)) return 'LV';
    return const ['', 'P', 'A', 'L'][marks[i]];
  }

  /// "Late · 30 min", "Absent · approved leave", "On approved leave", "Not marked".
  String describe(int row, int day) {
    final i = indexOf(row, day);
    final lv = leave.contains(i);
    switch (marks[i]) {
      case markPresent:
        return 'Present';
      case markLate:
        final m = lateMinutes[i];
        return m == null ? 'Late' : 'Late · $m min';
      case markAbsent:
        return lv ? 'Absent · approved leave' : 'Absent';
    }
    return lv ? 'On approved leave' : 'Not marked';
  }

  Map<String, dynamic> toJson() => {
    'y': year,
    'm': month,
    'students': [
      for (final s in students) [s.id, s.name, s.active],
    ],
    'marks': String.fromCharCodes([for (final m in marks) 48 + m]),
    'late': {for (final e in lateMinutes.entries) '${e.key}': e.value},
    'leave': leave.toList(),
  };

  factory AttendanceRegister.fromJson(Map<String, dynamic> j) {
    final students = [
      for (final s in (j['students'] as List? ?? const []).whereType<List>())
        RegisterStudent(id: '${s[0]}', name: '${s[1]}', active: s.length < 3 || s[2] != false),
    ];
    final year = (j['y'] as num).toInt(), month = (j['m'] as num).toInt();
    final raw = (j['marks'] ?? '').toString();
    final marks = Uint8List(students.length * daysInMonth(year, month));
    if (raw.length != marks.length) throw const FormatException('register cache does not match its roster');
    for (var i = 0; i < marks.length; i++) {
      marks[i] = (raw.codeUnitAt(i) - 48).clamp(markNone, markLate);
    }
    return AttendanceRegister(
      year: year,
      month: month,
      students: students,
      marks: marks,
      lateMinutes: {for (final e in ((j['late'] as Map?) ?? const {}).entries) int.parse('${e.key}'): (e.value as num).toInt()},
      leave: {for (final v in (j['leave'] as List? ?? const [])) (v as num).toInt()},
    );
  }
}

/// Folds one batch's month into the register.
///
/// [students]: the roster in display order. [attendance]: `student_id, date, status, notes, late_minutes?` rows of
/// the month. [leaves]: approved `student_id, start_date, end_date` ranges. [todayIso] (`yyyy-MM-dd`) lets an
/// approved leave still to come show on its days; a past day without a class stays blank.
AttendanceRegister buildRegister({
  required int year,
  required int month,
  required List<RegisterStudent> students,
  required List<Map<String, dynamic>> attendance,
  List<Map<String, dynamic>> leaves = const [],
  String? todayIso,
}) {
  final days = daysInMonth(year, month);
  final prefix = '$year-${_pad2(month)}-';
  final rowOf = {for (var i = 0; i < students.length; i++) students[i].id: i};
  final marks = Uint8List(students.length * days);
  final late = <int, int>{};
  final leave = <int>{};
  final held = List.filled(days, false);
  for (final a in attendance) {
    final row = rowOf[a['student_id']];
    final date = (a['date'] ?? '').toString();
    if (row == null || date.length < 10 || !date.startsWith(prefix)) continue;
    final day = int.tryParse(date.substring(8, 10));
    if (day == null || day < 1 || day > days) continue;
    final i = row * days + day - 1;
    final code = switch (a['status']) {
      'present' => markPresent,
      'late' => markLate,
      'absent' => markAbsent,
      _ => markNone,
    };
    if (code == markNone) continue;
    marks[i] = code;
    held[day - 1] = true;
    final mins = (a['late_minutes'] as num?)?.toInt();
    if (code == markLate && mins != null && mins > 0) late[i] = mins;
    if (code == markAbsent && a['notes'] == registerLeaveNote) leave.add(i);
  }
  for (final l in leaves) {
    final row = rowOf[l['student_id']];
    final start = (l['start_date'] ?? '').toString(), end = (l['end_date'] ?? '').toString();
    if (row == null || start.length < 10 || end.length < 10) continue;
    final from = start.substring(0, 10), to = end.substring(0, 10);
    for (var d = 1; d <= days; d++) {
      final date = '$prefix${_pad2(d)}';
      if (date.compareTo(from) < 0 || date.compareTo(to) > 0) continue;
      final i = row * days + d - 1;
      final upcoming = todayIso != null && date.compareTo(todayIso) >= 0;
      if (marks[i] == markAbsent || (marks[i] == markNone && (held[d - 1] || upcoming))) leave.add(i);
    }
  }
  return AttendanceRegister(year: year, month: month, students: students, marks: marks, lateMinutes: late, leave: leave);
}

const registerTotalHeaders = ['Present', 'Late', 'Absent', 'Leave', 'Attendance %', 'Late minutes'];

/// Register as CSV: one row per student, one column per day ("P", "A", "L 30", "LV"), then the totals; the last
/// three rows are the per-day counts.
String registerCsv(AttendanceRegister r) {
  String cell(int row, int day) {
    final label = r.cellLabel(row, day);
    final mins = r.lateMinutes[r.indexOf(row, day)];
    return label == 'L' && mins != null ? 'L $mins' : label;
  }

  List<Object?> dayRow(String label, int Function(RegisterTotals t) pick) => [
    label,
    for (var d = 1; d <= r.days; d++) r.classHeld(d) ? pick(r.dayTotals[d - 1]) : '',
    for (final _ in registerTotalHeaders) '',
  ];

  return toCsv(
    ['Student', for (var d = 1; d <= r.days; d++) '$d ${r.weekdayLetter(d)}', ...registerTotalHeaders],
    [
      for (var i = 0; i < r.students.length; i++)
        [
          r.students[i].name,
          for (var d = 1; d <= r.days; d++) cell(i, d),
          r.studentTotals[i].present,
          r.studentTotals[i].late,
          r.studentTotals[i].absent,
          r.studentTotals[i].leave,
          r.studentTotals[i].percent ?? '',
          r.studentTotals[i].lateMinutes,
        ],
      dayRow('Present (day)', (t) => t.present),
      dayRow('Late (day)', (t) => t.late),
      dayRow('Absent (day)', (t) => t.absent + t.leave),
    ],
  );
}

/// `SVR-attendance-Maths-Batch-A-2026-09`
String registerFileName(String batchName, int year, int month) {
  final slug = batchName.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  return 'SVR-attendance-${slug.isEmpty ? 'batch' : slug}-$year-${_pad2(month)}';
}
