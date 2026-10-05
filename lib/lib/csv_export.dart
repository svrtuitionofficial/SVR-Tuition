/// CSV export (port of web src/lib/csv-export.ts). Same queries, columns and
/// filenames; the Blob download is replaced by the native share sheet.
///
/// Every export pages through PostgREST's 1000-row response cap ([selectAll]), so a large centre's
/// attendance or payments are complete, not silently cut at the first 1000 rows. Dates are IST calendar
/// dates (YYYY-MM-DD, sorts and parses in Excel in any locale); amounts are plain rupee numbers.
library;

import '../core/supabase.dart';
import '../screens/admin/components/paged_select.dart';
import 'date_utils.dart';
import 'isolates.dart';
import 'share.dart';

enum ExportType { students, tutors, attendance, payments, marks, analytics }

class ExportOptions {
  /// YYYY-MM-DD, inclusive (IST calendar dates).
  final String? dateFrom;
  final String? dateTo;
  final String? batchId;
  final String? status;
  final int? month;
  final int? year;
  const ExportOptions({this.dateFrom, this.dateTo, this.batchId, this.status, this.month, this.year});
}

// ponytail: one export holds at most this many rows in memory; past it the file is cut (a server-side
// export job is the upgrade if a centre ever gets there).
const exportRowCap = 100000;

/// IST calendar date of a timestamp / date column, '' when empty or unparseable.
String exportDate(Object? v) => v is String && v.trim().isNotEmpty && DateTime.tryParse(v.trim()) != null ? formatDateIST(v) : '';

/// Paise → rupees as a plain number (Excel sums it; no '₹' text).
num exportRupees(Object? paise) {
  final r = (paise is num ? paise : 0) / 100;
  return r == r.truncate() ? r.toInt() : r;
}

/// A date-only bound on a timestamp column: the whole IST day is included.
String _dayStart(String d) => d.length == 10 ? '${d}T00:00:00+05:30' : d;
String _dayEnd(String d) => d.length == 10 ? '${d}T23:59:59.999+05:30' : d;

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
String _str(Object? v) => v is String ? v : '';
bool _has(String? s) => s != null && s.isNotEmpty;
num _num(Object? v) => v is num ? v : 0;
num _round1(num v) => num.parse(v.toStringAsFixed(1));

String? _joinedBatchName(Object? e) {
  if (e is! Map) return null;
  final batch = e['batch'];
  return batch is Map ? batch['name'] as String? : null;
}

String _batchNames(Object? joins) {
  final names = (joins is List ? joins : const []).map(_joinedBatchName).whereType<String>().where((n) => n.isNotEmpty).join('; ');
  return names.isEmpty ? 'None' : names;
}

/// CSV text off the UI isolate once the export is large.
Future<String> _csv(List<String> headers, List<List<Object?>> rows) => runHeavy(() => toCsv(headers, rows), size: rows.length * 120);

Future<String> exportStudents() async {
  final data = await selectAll(
    (f, t) => supabase.from('profiles').select('id, full_name, email, phone, is_active, created_at, enrollments(batch:batches(name))').eq('role', 'student').order('full_name', ascending: true).order('id').range(f, t),
    cap: exportRowCap,
  );
  final rows = data.map<List<Object?>>((s) => [s['full_name'], s['email'], s['phone'], s['is_active'] == true ? 'Yes' : 'No', exportDate(s['created_at']), _batchNames(s['enrollments'])]).toList();
  return _csv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], rows);
}

Future<String> exportTutors() async {
  final data = await selectAll(
    (f, t) => supabase.from('profiles').select('id, full_name, email, phone, is_active, created_at, batch_tutors(batch:batches(name))').eq('role', 'tutor').order('full_name', ascending: true).order('id').range(f, t),
    cap: exportRowCap,
  );
  final rows = data.map<List<Object?>>((t) => [t['full_name'], t['email'], t['phone'], t['is_active'] == true ? 'Yes' : 'No', exportDate(t['created_at']), _batchNames(t['batch_tutors'])]).toList();
  return _csv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], rows);
}

Future<String> exportAttendance([ExportOptions? options]) async {
  final data = await selectAll((f, t) {
    var query = supabase.from('attendance').select('date, status, notes, student:profiles!attendance_student_id_fkey(full_name), batch:batches(name)');
    if (_has(options?.dateFrom)) query = query.gte('date', options!.dateFrom!);
    if (_has(options?.dateTo)) query = query.lte('date', options!.dateTo!);
    if (_has(options?.batchId)) query = query.eq('batch_id', options!.batchId!);
    return query.order('date', ascending: false).order('id').range(f, t);
  }, cap: exportRowCap);
  final rows = data.map<List<Object?>>((r) {
    final student = (r['student'] as Map?)?['full_name'] as String?;
    final batch = (r['batch'] as Map?)?['name'] as String?;
    return [_has(student) ? student : 'Unknown', _has(batch) ? batch : 'Unknown', r['date'], _cap(_str(r['status'])), _str(r['notes'])];
  }).toList();
  return _csv(['Student', 'Batch', 'Date', 'Status', 'Notes'], rows);
}

Future<String> exportPayments([ExportOptions? options]) async {
  final data = await selectAll((f, t) {
    var query = supabase.from('payments').select('*, student:profiles!payments_student_id_fkey(full_name, email)');
    if (_has(options?.status) && options!.status != 'all') query = query.eq('status', options.status!);
    if (_has(options?.dateFrom)) query = query.gte('created_at', _dayStart(options!.dateFrom!));
    if (_has(options?.dateTo)) query = query.lte('created_at', _dayEnd(options!.dateTo!));
    if (options?.month != null && options!.month != 0) query = query.eq('month', options.month!);
    if (options?.year != null && options!.year != 0) query = query.eq('year', options.year!);
    return query.order('created_at', ascending: false).order('id').range(f, t);
  }, cap: exportRowCap);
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
      exportRupees(p['amount']),
      _cap(_str(p['status'])),
      _has(method) ? _cap(method!) : 'Cash',
      _has(txn) ? txn : 'N/A',
      hasPeriod ? '${month.toInt()}/${year.toInt()}' : (year != null && year != 0 ? '${year.toInt()}' : 'N/A'),
      _has(desc) ? desc : (hasPeriod ? 'Fee for ${month.toInt()}/${year.toInt()}' : 'Tuition Fee'),
      exportDate(p['due_date']),
      exportDate(p['paid_at']),
      _has(p['proof_url'] as String?) ? 'Yes' : 'No',
      exportDate(p['created_at']),
    ];
  }).toList();
  return _csv(
    ['Student', 'Email', 'Amount (₹)', 'Status', 'Payment Method', 'Transaction ID / UTR', 'Period', 'Description', 'Due Date', 'Paid Date', 'Proof Attached', 'Created'],
    rows,
  );
}

Future<String> exportMarks([ExportOptions? options]) async {
  final byBatch = _has(options?.batchId);
  final data = await selectAll((f, t) {
    // A filter on an embedded table only blanks the embed unless the join is !inner: without it every
    // batch's marks were exported with an empty exam.
    var query = supabase.from('marks').select('id, score, remarks, created_at, student:profiles!marks_student_id_fkey(full_name), exam:exams${byBatch ? '!inner' : ''}(name, total_marks, exam_date, batch:batches(name))');
    if (byBatch) query = query.eq('exam.batch_id', options!.batchId!);
    return query.order('created_at', ascending: false).order('id').range(f, t);
  }, cap: exportRowCap);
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
      exportDate(exam?['exam_date']),
      m['score'],
      total,
      _round1(_num(m['score']) / total * 100),
      _str(m['remarks']),
    ];
  }).toList();
  return _csv(['Student', 'Batch', 'Exam', 'Date', 'Score', 'Total', 'Percentage (%)', 'Remarks'], rows);
}

Future<String> exportAnalytics([ExportOptions? options]) async {
  final data = await selectAll((f, t) {
    var query = supabase.from('analytics_daily').select('*');
    if (_has(options?.dateFrom)) query = query.gte('date', options!.dateFrom!);
    if (_has(options?.dateTo)) query = query.lte('date', options!.dateTo!);
    return query.order('date', ascending: false).range(f, t);
  }, cap: exportRowCap);
  final rows = data.map<List<Object?>>((r) {
    final rate = r['attendance_rate'] as num?;
    return [
      r['date'], r['active_students'], r['active_tutors'], r['active_batches'], _round1(rate ?? 0),
      exportRupees(r['payments_collected']), exportRupees(r['payments_pending']),
      r['new_enrollments'], r['homework_submitted'], r['tests_taken'], r['messages_sent'],
    ];
  }).toList();
  return _csv(['Date', 'Active Students', 'Active Tutors', 'Active Batches', 'Attendance Rate (%)', 'Collected (₹)', 'Pending (₹)', 'New Enrollments', 'Homework', 'Tests', 'Messages'], rows);
}

/// Which [ExportOptions] fields an export honours (the Export Data screen only offers those).
const exportSupportsDates = {ExportType.attendance, ExportType.payments, ExportType.analytics};
const exportSupportsBatch = {ExportType.attendance, ExportType.marks};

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

/// The CSV text and file name of one export (no share sheet).
Future<CsvFile> buildExport(ExportType type, [ExportOptions? options]) async {
  final exporter = _exporters[type];
  if (exporter == null) throw Exception('Unknown export type: ${type.name}');
  return (content: await exporter.run(options), name: '${exporter.filename}_${getTodayIST()}.csv');
}

/// Build the CSV and open the native share sheet (replaces downloadCSV).
/// Returns false when the user dismissed the share sheet, so screens stop claiming a successful export.
Future<bool> exportData(ExportType type, [ExportOptions? options]) async {
  final file = await buildExport(type, options);
  return shareTextFile(file.content, file.name, 'text/csv');
}
