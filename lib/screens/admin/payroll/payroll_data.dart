/// Payroll reads / writes (Supabase). The math lives in payroll_engine.dart; the rules that keep money safe
/// (frozen approved runs, net = base + adjustments, paying books the salary expense) live in the database
/// (20261006_admin_control.sql).
library;

import '../../../core/supabase.dart';
import '../components/paged_select.dart' show idChunks, selectAll;
import 'payroll_engine.dart';

const payrollMigration = '20261006_admin_control.sql';

const paymentMethods = {'cash': 'Cash', 'upi': 'UPI', 'bank': 'Bank transfer', 'card': 'Card', 'other': 'Other'};

class PayrollRun {
  final String id;
  final int month, year;
  final String status; // draft | approved | paid
  final String? notes;
  final String? approvedAt;
  const PayrollRun({required this.id, required this.month, required this.year, required this.status, this.notes, this.approvedAt});

  factory PayrollRun.fromJson(Map<String, dynamic> j) => PayrollRun(
        id: '${j['id']}',
        month: (j['month'] as num).toInt(),
        year: (j['year'] as num).toInt(),
        status: '${j['status']}',
        notes: j['notes'] as String?,
        approvedAt: j['approved_at'] as String?,
      );

  bool get isDraft => status == 'draft';
  List<String> get warnings => (notes ?? '').split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
}

class PayrollLineRow {
  final String id, runId, tutorId, tutorName;
  final int classes, minutes, students, base, adjustmentsTotal, net;
  final List<PayAdjustment> adjustments;
  final List<PayItem> items;
  final String status; // pending | paid
  final String? paidOn, method, reference;
  const PayrollLineRow({
    required this.id,
    required this.runId,
    required this.tutorId,
    required this.tutorName,
    this.classes = 0,
    this.minutes = 0,
    this.students = 0,
    this.base = 0,
    this.adjustmentsTotal = 0,
    this.net = 0,
    this.adjustments = const [],
    this.items = const [],
    this.status = 'pending',
    this.paidOn,
    this.method,
    this.reference,
  });

  bool get paid => status == 'paid';

  factory PayrollLineRow.fromJson(Map<String, dynamic> j, String tutorName) => PayrollLineRow(
        id: '${j['id']}',
        runId: '${j['run_id']}',
        tutorId: '${j['tutor_id']}',
        tutorName: tutorName,
        classes: (j['classes'] as num?)?.toInt() ?? 0,
        minutes: (j['minutes'] as num?)?.toInt() ?? 0,
        students: (j['students'] as num?)?.toInt() ?? 0,
        base: (j['base_amount'] as num?)?.toInt() ?? 0,
        adjustmentsTotal: (j['adjustments_total'] as num?)?.toInt() ?? 0,
        net: (j['net_amount'] as num?)?.toInt() ?? 0,
        adjustments: [for (final a in (j['adjustments'] as List?) ?? const []) ?PayAdjustment.fromJson(a)],
        items: [for (final i in (j['breakdown'] as List?) ?? const []) ?PayItem.fromJson(i)],
        status: '${j['status'] ?? 'pending'}',
        paidOn: j['paid_on'] as String?,
        method: j['payment_method'] as String?,
        reference: j['reference_no'] as String?,
      );
}

class PayrollMonth {
  final PayrollRun? run;
  final List<PayrollLineRow> lines;
  const PayrollMonth(this.run, this.lines);

  int get totalNet => lines.fold(0, (s, l) => s + l.net);
  int get paidNet => lines.where((l) => l.paid).fold(0, (s, l) => s + l.net);
  int get paidCount => lines.where((l) => l.paid).length;
}

String _nameOf(Map<String, dynamic> p) {
  final n = '${p['full_name'] ?? ''}'.trim();
  return n.isNotEmpty ? n : '${p['email'] ?? 'Tutor'}';
}

Future<Map<String, String>> tutorNames(Iterable<String> ids) async {
  final list = ids.toSet().toList();
  final names = <String, String>{};
  for (final chunk in idChunks(list)) {
    final rows = await supabase.from('profiles').select('id, full_name, email').inFilter('id', chunk);
    for (final p in rows) {
      names['${p['id']}'] = _nameOf(p);
    }
  }
  return names;
}

const _lineCols =
    'id, run_id, tutor_id, classes, minutes, students, base_amount, adjustments, adjustments_total, net_amount, breakdown, status, paid_on, payment_method, reference_no';

Future<PayrollMonth> loadPayrollMonth(int year, int month) async {
  final run = await supabase.from('payroll_runs').select('id, month, year, status, notes, approved_at').eq('year', year).eq('month', month).maybeSingle();
  if (run == null) return const PayrollMonth(null, []);
  final rows = await supabase.from('payroll_lines').select(_lineCols).eq('run_id', '${run['id']}').limit(1000);
  final names = await tutorNames(rows.map((r) => '${r['tutor_id']}'));
  final lines = [for (final r in rows) PayrollLineRow.fromJson(r, names['${r['tutor_id']}'] ?? 'Tutor')]
    ..sort((a, b) => a.tutorName.toLowerCase().compareTo(b.tutorName.toLowerCase()));
  return PayrollMonth(PayrollRun.fromJson(run), lines);
}

/// Every (tutor, batch, date) register of the period; the RPC result is capped at 1000 rows per response, so page.
Future<List<Object?>> _classDays(String from, String to) async {
  final out = <Object?>[];
  for (var start = 0; start < 50000; start += 1000) {
    final page = await supabase
        .rpc('payroll_class_days', params: {'p_from': from, 'p_to': to})
        .order('tutor_id')
        .order('batch_id')
        .order('date')
        .range(start, start + 999);
    final rows = page is List ? page : const [];
    out.addAll(rows);
    if (rows.length < 1000) break;
  }
  return out;
}

/// (Re)calculates a draft run from attendance, timings, rules and enrollments. Keeps each tutor's adjustments.
/// Returns the warnings (unpaid classes, estimated hours).
Future<List<String>> calculatePayroll(int year, int month) async {
  final from = '$year-${month.toString().padLeft(2, '0')}-01';
  final to = monthEndIso(year, month);
  final res = await Future.wait<Object?>([
    selectAll((f, t) => supabase.from('tutor_pay_rules').select('id, tutor_id, type, rate, batch_id, effective_from, notes').lte('effective_from', to).order('id').range(f, t)),
    _classDays(from, to),
    selectAll((f, t) => supabase.from('batches').select('id, name, schedule').order('id').range(f, t)),
    selectAll((f, t) => supabase.from('batch_tutors').select('batch_id, tutor_id').order('id').range(f, t)),
    selectAll((f, t) => supabase.from('profiles').select('id').eq('role', 'tutor').eq('is_active', true).order('id').range(f, t)),
    selectAll((f, t) => supabase.from('enrollments').select('batch_id').eq('is_active', true).order('id').range(f, t)),
    selectAll((f, t) => supabase
        .from('tuition_timings')
        .select('batch_id, date, morning_start_time, morning_end_time, morning_active, evening_start_time, evening_end_time, evening_active, is_holiday')
        .gte('date', from)
        .lte('date', to)
        .not('batch_id', 'is', null)
        .order('id')
        .range(f, t)),
  ]);
  final rules = [for (final r in res[0] as List<Map<String, dynamic>>) ?PayRule.fromJson(r)];
  final classDays = [
    for (final r in (res[1] as List? ?? const []))
      if (r is Map) ClassDay('${r['tutor_id']}', '${r['batch_id']}', '${r['date']}', (r['present'] as num?)?.toInt() ?? 0),
  ];
  final batches = {
    for (final b in res[2] as List<Map<String, dynamic>>) '${b['id']}': PayBatch('${b['id']}', '${b['name'] ?? 'Batch'}', scheduleMinutesOf(b['schedule'])),
  };
  final tutorBatches = <String, List<String>>{};
  for (final r in res[3] as List<Map<String, dynamic>>) {
    (tutorBatches['${r['tutor_id']}'] ??= []).add('${r['batch_id']}');
  }
  final activeTutors = {for (final r in res[4] as List<Map<String, dynamic>>) '${r['id']}'};
  final students = <String, int>{};
  for (final r in res[5] as List<Map<String, dynamic>>) {
    students['${r['batch_id']}'] = (students['${r['batch_id']}'] ?? 0) + 1;
  }
  final timings = {for (final t in res[6] as List<Map<String, dynamic>>) '${t['batch_id']}|${t['date']}': t};

  final computed = computePayroll(
    year: year,
    month: month,
    rules: rules,
    classDays: classDays,
    batches: batches,
    tutorBatches: tutorBatches,
    activeStudents: students,
    timings: timings,
    tutorIds: activeTutors,
  );

  // Run (draft) + lines. The database rejects any change once the run is approved.
  var run = await supabase.from('payroll_runs').select('id, status').eq('year', year).eq('month', month).maybeSingle();
  run ??= await supabase.from('payroll_runs').insert({'year': year, 'month': month}).select('id, status').single();
  if (run['status'] != 'draft') throw StateError('This payroll is already approved. Reopen it to recalculate.');
  final runId = '${run['id']}';
  final existing = await supabase.from('payroll_lines').select('id, tutor_id, adjustments').eq('run_id', runId).limit(1000);
  final adjByTutor = {for (final e in existing) '${e['tutor_id']}': e['adjustments'] ?? const []};

  final names = await tutorNames(computed.map((l) => l.tutorId));
  final warnings = <String>[
    for (final l in computed)
      for (final w in l.warnings) '${names[l.tutorId] ?? 'Tutor'}: $w',
  ];
  final upserts = [
    for (final l in computed)
      {
        'run_id': runId,
        'tutor_id': l.tutorId,
        'classes': l.classes,
        'minutes': l.minutes,
        'students': l.students,
        'base_amount': l.base,
        'breakdown': [for (final i in l.items) i.toJson()],
        'batch_share': l.batchShare,
        'adjustments': adjByTutor[l.tutorId] ?? const [],
      },
  ];
  // A tutor who dropped out of the month keeps a ₹0 line only when it carries adjustments; otherwise it goes.
  final computedIds = {for (final l in computed) l.tutorId};
  final stale = [for (final e in existing) if (!computedIds.contains('${e['tutor_id']}')) e];
  for (final e in stale) {
    final adj = e['adjustments'];
    if (adj is List && adj.isNotEmpty) {
      upserts.add({'run_id': runId, 'tutor_id': '${e['tutor_id']}', 'classes': 0, 'minutes': 0, 'students': 0, 'base_amount': 0, 'breakdown': const [], 'batch_share': const {}, 'adjustments': adj});
    } else {
      await supabase.from('payroll_lines').delete().eq('id', '${e['id']}');
    }
  }
  if (upserts.isNotEmpty) await supabase.from('payroll_lines').upsert(upserts, onConflict: 'run_id,tutor_id');
  final notes = warnings.join('\n');
  await supabase.from('payroll_runs').update({'notes': notes.length > 1000 ? '${notes.substring(0, 997)}...' : notes}).eq('id', runId);
  return warnings;
}

Future<void> saveAdjustments(String lineId, List<PayAdjustment> list) =>
    supabase.from('payroll_lines').update({'adjustments': [for (final a in list) a.toJson()]}).eq('id', lineId);

Future<void> setRunStatus(String runId, String status) => supabase.from('payroll_runs').update({'status': status}).eq('id', runId);

Future<void> deleteRun(String runId) => supabase.from('payroll_runs').delete().eq('id', runId);

/// Pays one tutor and books the 'salary' expense (database function). Returns the expense id (null for ₹0).
Future<String?> markLinePaid(String lineId, {required String paidOn, required String method, String? reference}) async {
  final r = await supabase.rpc('payroll_mark_paid', params: {'p_line_id': lineId, 'p_paid_on': paidOn, 'p_method': method, 'p_reference': reference});
  return r is Map ? r['expense_id'] as String? : null;
}

/// The signed-in tutor's payslips (approved / paid runs only, enforced by RLS), newest first.
Future<List<({PayrollRun run, PayrollLineRow line})>> loadMyPayslips(String tutorId, String tutorName) async {
  final lines = await supabase.from('payroll_lines').select(_lineCols).eq('tutor_id', tutorId).order('created_at', ascending: false).limit(36);
  if (lines.isEmpty) return const [];
  final runs = await supabase.from('payroll_runs').select('id, month, year, status, notes, approved_at').inFilter('id', [for (final l in lines) '${l['run_id']}']);
  final byId = {for (final r in runs) '${r['id']}': PayrollRun.fromJson(r)};
  final out = [
    for (final l in lines)
      if (byId['${l['run_id']}'] != null) (run: byId['${l['run_id']}']!, line: PayrollLineRow.fromJson(l, tutorName)),
  ]..sort((a, b) => (b.run.year * 12 + b.run.month).compareTo(a.run.year * 12 + a.run.month));
  return out;
}
