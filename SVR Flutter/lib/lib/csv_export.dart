/// CSV export (port of web src/lib/csv-export.ts). Same queries, columns and
/// filenames; the Blob download is replaced by the native share sheet.
///
/// Rows are fetched 1000 at a time (PostgREST answers at most `max-rows` = 1000 per request, so the old single
/// `.limit(5000)` silently stopped at 1000) with only the columns the CSV prints, and the CSV itself is built
/// off the UI thread for big exports.
library;

import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestTransformBuilder;

import '../core/supabase.dart';
import 'date_utils.dart';
import 'isolates.dart';
import 'share.dart';

enum ExportType { students, tutors, attendance, payments, marks, analytics }

class ExportOptions {
  final String? dateFrom;
  final String? dateTo;
  final String? batchId;
  final String? status;
  final int? month;
  final int? year;
  /// Rows fetched so far (called after every page), for a progress label.
  final void Function(int rows)? onProgress;
  const ExportOptions({this.dateFrom, this.dateTo, this.batchId, this.status, this.month, this.year, this.onProgress});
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

typedef _Rows = List<Map<String, dynamic>>;

const _pageSize = 1000;

/// Every row up to [cap], one PostgREST page at a time. [page] rebuilds the query for each range.
Future<List<Map<String, dynamic>>> fetchAllPages(PostgrestTransformBuilder<List<Map<String, dynamic>>> Function(int from, int to) page, {int cap = 50000, void Function(int rows)? onProgress}) async {
  final out = <Map<String, dynamic>>[];
  while (out.length < cap) {
    final from = out.length;
    final to = (from + _pageSize < cap ? from + _pageSize : cap) - 1;
    final rows = await page(from, to);
    out.addAll(rows);
    onProgress?.call(out.length);
    if (rows.length < to - from + 1) break;
  }
  return out;
}

/// Row → CSV (in an isolate once the export is big). [toRow] must be a top-level function.
Future<String> _csv(List<String> headers, _Rows data, List<Object?> Function(Map<String, dynamic>) toRow) =>
    runHeavy(() => toCsv(headers, data.map(toRow).toList()), size: data.length * 160);

List<Object?> _personRow(Map<String, dynamic> s, String joins) =>
    [s['full_name'], s['email'], s['phone'], s['is_active'] == true ? 'Yes' : 'No', _dateIN(s['created_at']), _batchNames(s[joins])];
List<Object?> _studentRow(Map<String, dynamic> s) => _personRow(s, 'enrollments');
List<Object?> _tutorRow(Map<String, dynamic> t) => _personRow(t, 'batch_tutors');

Future<String> exportStudents([ExportOptions? options]) async {
  final data = await fetchAllPages(
    (from, to) => supabase
        .from('profiles')
        .select('full_name, email, phone, is_active, created_at, enrollments(batch:batches(name))')
        .eq('role', 'student')
        .order('full_name', ascending: true)
        .order('id')
        .range(from, to),
    onProgress: options?.onProgress,
  );
  return _csv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], data, _studentRow);
}

Future<String> exportTutors([ExportOptions? options]) async {
  final data = await fetchAllPages(
    (from, to) => supabase
        .from('profiles')
        .select('full_name, email, phone, is_active, created_at, batch_tutors(batch:batches(name))')
        .eq('role', 'tutor')
        .order('full_name', ascending: true)
        .order('id')
        .range(from, to),
    onProgress: options?.onProgress,
  );
  return _csv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], data, _tutorRow);
}

List<Object?> _attendanceRow(Map<String, dynamic> r) {
  final student = (r['student'] as Map?)?['full_name'] as String?;
  final batch = (r['batch'] as Map?)?['name'] as String?;
  return [_has(student) ? student : 'Unknown', _has(batch) ? batch : 'Unknown', r['date'], _cap(_str(r['status'])), _str(r['notes'])];
}

Future<String> exportAttendance([ExportOptions? options]) async {
  final data = await fetchAllPages((from, to) {
    var query = supabase.from('attendance').select('date, status, notes, student:profiles!attendance_student_id_fkey(full_name), batch:batches(name)');
    if (_has(options?.dateFrom)) query = query.gte('date', options!.dateFrom!);
    if (_has(options?.dateTo)) query = query.lte('date', options!.dateTo!);
    if (_has(options?.batchId)) query = query.eq('batch_id', options!.batchId!);
    return query.order('date', ascending: false).order('id').range(from, to);
  }, cap: 5000, onProgress: options?.onProgress);
  return _csv(['Student', 'Batch', 'Date', 'Status', 'Notes'], data, _attendanceRow);
}

List<Object?> _paymentRow(Map<String, dynamic> p) {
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
}

Future<String> exportPayments([ExportOptions? options]) async {
  final data = await fetchAllPages((from, to) {
    var query = supabase
        .from('payments')
        .select('amount, status, payment_method, transaction_id, month, year, description, due_date, paid_at, proof_url, created_at, student:profiles!payments_student_id_fkey(full_name, email)');
    if (_has(options?.status) && options!.status != 'all') query = query.eq('status', options.status!);
    if (_has(options?.dateFrom)) query = query.gte('created_at', options!.dateFrom!);
    if (_has(options?.dateTo)) query = query.lte('created_at', options!.dateTo!);
    if (options?.month != null && options!.month != 0) query = query.eq('month', options.month!);
    if (options?.year != null && options!.year != 0) query = query.eq('year', options.year!);
    return query.order('created_at', ascending: false).order('id').range(from, to);
  }, cap: 5000, onProgress: options?.onProgress);
  return _csv(
    ['Student', 'Email', 'Amount', 'Status', 'Payment Method', 'Transaction ID / UTR', 'Period', 'Description', 'Due Date', 'Paid Date', 'Proof Attached', 'Created'],
    data,
    _paymentRow,
  );
}

List<Object?> _markRow(Map<String, dynamic> m) {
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
}

Future<String> exportMarks([ExportOptions? options]) async {
  final data = await fetchAllPages((from, to) {
    var query = supabase.from('marks').select('score, remarks, student:profiles!marks_student_id_fkey(full_name), exam:exams(name, total_marks, exam_date, batch:batches(name))');
    if (_has(options?.batchId)) query = query.eq('exam.batch_id', options!.batchId!);
    return query.order('created_at', ascending: false).order('id').range(from, to);
  }, cap: 5000, onProgress: options?.onProgress);
  return _csv(['Student', 'Batch', 'Exam', 'Date', 'Score', 'Total', 'Percentage', 'Remarks'], data, _markRow);
}

List<Object?> _analyticsRow(Map<String, dynamic> r) {
  final rate = r['attendance_rate'] as num?;
  return [
    r['date'], r['active_students'], r['active_tutors'], r['active_batches'], '${rate == null ? 0 : rate.toStringAsFixed(1)}%',
    '₹${(_num(r['payments_collected']) / 100).toStringAsFixed(2)}', '₹${(_num(r['payments_pending']) / 100).toStringAsFixed(2)}',
    r['new_enrollments'], r['homework_submitted'], r['tests_taken'], r['messages_sent'],
  ];
}

Future<String> exportAnalytics([ExportOptions? options]) async {
  var query = supabase
      .from('analytics_daily')
      .select('date, active_students, active_tutors, active_batches, attendance_rate, payments_collected, payments_pending, new_enrollments, homework_submitted, tests_taken, messages_sent');
  if (_has(options?.dateFrom)) query = query.gte('date', options!.dateFrom!);
  if (_has(options?.dateTo)) query = query.lte('date', options!.dateTo!);
  final data = await query.order('date', ascending: false).limit(365);
  options?.onProgress?.call(data.length);
  return _csv(['Date', 'Active Students', 'Active Tutors', 'Active Batches', 'Attendance Rate', 'Collected', 'Pending', 'New Enrollments', 'Homework', 'Tests', 'Messages'], data, _analyticsRow);
}

const _exporters = <ExportType, ({Future<String> Function([ExportOptions? o]) run, String filename})>{
  ExportType.students: (run: exportStudents, filename: 'students_export'),
  ExportType.tutors: (run: exportTutors, filename: 'tutors_export'),
  ExportType.attendance: (run: exportAttendance, filename: 'attendance_export'),
  ExportType.payments: (run: exportPayments, filename: 'payments_export'),
  ExportType.marks: (run: exportMarks, filename: 'marks_export'),
  ExportType.analytics: (run: exportAnalytics, filename: 'analytics_export'),
};

/// Build the CSV and open the native share sheet (replaces downloadCSV).
/// Returns false when the user dismissed the share sheet, so screens stop claiming a successful export.
Future<bool> exportData(ExportType type, [ExportOptions? options]) async {
  final exporter = _exporters[type];
  if (exporter == null) throw Exception('Unknown export type: ${type.name}');
  final csv = await exporter.run(options);
  return shareTextFile(csv, '${exporter.filename}_${getTodayIST()}.csv', 'text/csv');
}
