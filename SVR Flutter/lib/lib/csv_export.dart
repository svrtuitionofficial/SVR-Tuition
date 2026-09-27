/// CSV export (port of web src/lib/csv-export.ts). Same queries, columns and
/// filenames; the Blob download is replaced by the native share sheet.
library;

import 'package:intl/intl.dart';

import '../core/supabase.dart';
import 'date_utils.dart';
import 'share.dart';

enum ExportType { students, tutors, attendance, payments, marks, analytics }

class ExportOptions {
  final String? dateFrom;
  final String? dateTo;
  final String? batchId;
  final String? status;
  final int? month;
  final int? year;
  const ExportOptions({this.dateFrom, this.dateTo, this.batchId, this.status, this.month, this.year});
}

/// `new Date(v).toLocaleDateString('en-IN')` → "5/1/2024" (device-local).
String _dateIN(Object? v) {
  if (v is! String || v.isEmpty) return '';
  final d = DateTime.tryParse(v)?.toLocal();
  return d == null ? 'Invalid Date' : DateFormat('d/M/y').format(d);
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
String _str(Object? v) => v is String ? v : '';
bool _has(String? s) => s != null && s.isNotEmpty;
num _num(Object? v) => v is num ? v : 0;

String? _joinedBatchName(Object? e) {
  if (e is! Map) return null;
  final batch = e['batch'];
  return batch is Map ? batch['name'] as String? : null;
}

String _batchNames(Object? joins) {
  final names = (joins is List ? joins : const []).map(_joinedBatchName).whereType<String>().where((n) => n.isNotEmpty).join('; ');
  return names.isEmpty ? 'None' : names;
}

Future<String> exportStudents() async {
  final data = await supabase.from('profiles').select('*, enrollments(batch:batches(name))').eq('role', 'student').order('full_name', ascending: true);
  final rows = data.map<List<Object?>>((s) => [s['full_name'], s['email'], s['phone'], s['is_active'] == true ? 'Yes' : 'No', _dateIN(s['created_at']), _batchNames(s['enrollments'])]).toList();
  return toCsv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], rows);
}

Future<String> exportTutors() async {
  final data = await supabase.from('profiles').select('*, batch_tutors(batch:batches(name))').eq('role', 'tutor').order('full_name', ascending: true);
  final rows = data.map<List<Object?>>((t) => [t['full_name'], t['email'], t['phone'], t['is_active'] == true ? 'Yes' : 'No', _dateIN(t['created_at']), _batchNames(t['batch_tutors'])]).toList();
  return toCsv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], rows);
}

Future<String> exportAttendance([ExportOptions? options]) async {
  var query = supabase.from('attendance').select('*, student:profiles!attendance_student_id_fkey(full_name), batch:batches(name)');
  if (_has(options?.dateFrom)) query = query.gte('date', options!.dateFrom!);
  if (_has(options?.dateTo)) query = query.lte('date', options!.dateTo!);
  if (_has(options?.batchId)) query = query.eq('batch_id', options!.batchId!);
  final data = await query.order('date', ascending: false).limit(5000);
  final rows = data.map<List<Object?>>((r) {
    final student = (r['student'] as Map?)?['full_name'] as String?;
    final batch = (r['batch'] as Map?)?['name'] as String?;
    return [_has(student) ? student : 'Unknown', _has(batch) ? batch : 'Unknown', r['date'], _cap(_str(r['status'])), _str(r['notes'])];
  }).toList();
  return toCsv(['Student', 'Batch', 'Date', 'Status', 'Notes'], rows);
}

Future<String> exportPayments([ExportOptions? options]) async {
  var query = supabase.from('payments').select('*, student:profiles!payments_student_id_fkey(full_name, email)');
  if (_has(options?.status) && options!.status != 'all') query = query.eq('status', options.status!);
  if (_has(options?.dateFrom)) query = query.gte('created_at', options!.dateFrom!);
  if (_has(options?.dateTo)) query = query.lte('created_at', options!.dateTo!);
  if (options?.month != null && options!.month != 0) query = query.eq('month', options.month!);
  if (options?.year != null && options!.year != 0) query = query.eq('year', options.year!);
  final data = await query.order('created_at', ascending: false).limit(5000);
  final rows = data.map<List<Object?>>((p) {
    final student = p['student'] as Map?;
    final name = student?['full_name'] as String?;
    final month = p['month'] as num?, year = p['year'] as num?;
    final hasPeriod = month != null && month != 0 && year != null && year != 0;
    final method = p['payment_method'] as String?;
    final txn = p['transaction_id'] as String?;
    final desc = p['description'] as String?;
    return [
      _has(name) ? name : 'Unknown',
      _str(student?['email']),
      '₹${(_num(p['amount']) / 100).toStringAsFixed(2)}',
      _cap(_str(p['status'])),
      _has(method) ? _cap(method!) : 'Cash',
      _has(txn) ? txn : 'N/A',
      hasPeriod ? '${month.toInt()}/${year.toInt()}' : (year != null && year != 0 ? '${year.toInt()}' : 'N/A'),
      _has(desc) ? desc : (hasPeriod ? 'Fee for ${month.toInt()}/${year.toInt()}' : 'Tuition Fee'),
      _dateIN(p['due_date']),
      _dateIN(p['paid_at']),
      _has(p['proof_url'] as String?) ? 'Yes' : 'No',
      _dateIN(p['created_at']),
    ];
  }).toList();
  return toCsv(
    ['Student', 'Email', 'Amount', 'Status', 'Payment Method', 'Transaction ID / UTR', 'Period', 'Description', 'Due Date', 'Paid Date', 'Proof Attached', 'Created'],
    rows,
  );
}

Future<String> exportMarks([ExportOptions? options]) async {
  var query = supabase.from('marks').select('*, student:profiles!marks_student_id_fkey(full_name), exam:exams(name, total_marks, exam_date, batch:batches(name))');
  if (_has(options?.batchId)) query = query.eq('exam.batch_id', options!.batchId!);
  final data = await query.order('created_at', ascending: false).limit(5000);
  final rows = data.map<List<Object?>>((m) {
    final exam = m['exam'] as Map?;
    final student = (m['student'] as Map?)?['full_name'] as String?;
    final batch = (exam?['batch'] as Map?)?['name'] as String?;
    final examName = exam?['name'] as String?;
    final totalRaw = exam?['total_marks'] as num?;
    final total = totalRaw != null && totalRaw != 0 ? totalRaw : 100;
    return [
      _has(student) ? student : 'Unknown',
      _has(batch) ? batch : 'Unknown',
      _has(examName) ? examName : 'Unknown',
      _dateIN(exam?['exam_date']),
      m['score'],
      total,
      '${((_num(m['score']) / total) * 100).toStringAsFixed(1)}%',
      _str(m['remarks']),
    ];
  }).toList();
  return toCsv(['Student', 'Batch', 'Exam', 'Date', 'Score', 'Total', 'Percentage', 'Remarks'], rows);
}

Future<String> exportAnalytics([ExportOptions? options]) async {
  var query = supabase.from('analytics_daily').select('*');
  if (_has(options?.dateFrom)) query = query.gte('date', options!.dateFrom!);
  if (_has(options?.dateTo)) query = query.lte('date', options!.dateTo!);
  final data = await query.order('date', ascending: false).limit(365);
  final rows = data.map<List<Object?>>((r) {
    final rate = r['attendance_rate'] as num?;
    return [
      r['date'], r['active_students'], r['active_tutors'], r['active_batches'], '${rate == null ? 0 : rate.toStringAsFixed(1)}%',
      '₹${(_num(r['payments_collected']) / 100).toStringAsFixed(2)}', '₹${(_num(r['payments_pending']) / 100).toStringAsFixed(2)}',
      r['new_enrollments'], r['homework_submitted'], r['tests_taken'], r['messages_sent'],
    ];
  }).toList();
  return toCsv(['Date', 'Active Students', 'Active Tutors', 'Active Batches', 'Attendance Rate', 'Collected', 'Pending', 'New Enrollments', 'Homework', 'Tests', 'Messages'], rows);
}

const _exporters = <ExportType, ({Future<String> Function([ExportOptions? o]) run, String filename})>{
  ExportType.students: (run: _students, filename: 'students_export'),
  ExportType.tutors: (run: _tutors, filename: 'tutors_export'),
  ExportType.attendance: (run: exportAttendance, filename: 'attendance_export'),
  ExportType.payments: (run: exportPayments, filename: 'payments_export'),
  ExportType.marks: (run: exportMarks, filename: 'marks_export'),
  ExportType.analytics: (run: exportAnalytics, filename: 'analytics_export'),
};
Future<String> _students([ExportOptions? _]) => exportStudents();
Future<String> _tutors([ExportOptions? _]) => exportTutors();

/// Build the CSV and open the native share sheet (replaces downloadCSV).
/// Returns false when the user dismissed the share sheet, so screens stop claiming a successful export.
Future<bool> exportData(ExportType type, [ExportOptions? options]) async {
  final exporter = _exporters[type];
  if (exporter == null) throw Exception('Unknown export type: ${type.name}');
  final csv = await exporter.run(options);
  return shareTextFile(csv, '${exporter.filename}_${getTodayIST()}.csv', 'text/csv');
}
