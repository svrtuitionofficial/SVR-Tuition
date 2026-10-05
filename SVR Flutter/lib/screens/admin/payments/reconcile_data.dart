/// Data + actions of the Bank Reconciliation screen. Matching itself is pure (lib/lib/bank_statement.dart); this file
/// loads open statement credits and families' pending submissions, imports a statement (hash-deduped lines), and
/// verifies through PATCH /api/payments/record so the student and parents get the "approved" notification.
library;

import 'dart:convert';
import 'dart:io';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../lib/bank_statement.dart';
import '../../../lib/fee_engine.dart';
import '../../../lib/isolates.dart' show runHeavy;
import '../components/paged_select.dart' show idChunks, selectAll;

class StatementImport {
  final String fileName;
  final String? bank;
  final int credits;
  final int fresh;
  final int duplicates;
  final String createdAt;
  const StatementImport({required this.fileName, this.bank, required this.credits, required this.fresh, required this.duplicates, required this.createdAt});

  factory StatementImport.fromRow(Map<String, dynamic> r) => StatementImport(
        fileName: '${r['file_name'] ?? ''}',
        bank: r['bank'] as String?,
        credits: (r['credit_count'] as num?)?.toInt() ?? 0,
        fresh: (r['new_count'] as num?)?.toInt() ?? 0,
        duplicates: (r['duplicate_count'] as num?)?.toInt() ?? 0,
        createdAt: '${r['created_at'] ?? ''}',
      );
}

class ReconcileStudent {
  final String id;
  final String name;
  const ReconcileStudent(this.id, this.name);
}

class ReconcileData {
  final List<BankCredit> credits;
  final List<PendingFee> pending;
  final List<ReconcileStudent> students;
  final List<StatementImport> imports;

  /// Lines closed on load because their UTR was already verified by hand.
  final int autoClosed;
  const ReconcileData({required this.credits, required this.pending, required this.students, required this.imports, this.autoClosed = 0});

  Map<String, List<String>> get studentsByCode {
    final m = <String, List<String>>{};
    for (final s in students) {
      (m[studentFeeCode(s.id)] ??= []).add(s.id);
    }
    return m;
  }

  String nameOf(String id) => students.where((s) => s.id == id).firstOrNull?.name ?? 'Student';
}

const _pendingCols = 'id, student_id, amount, month, year, transaction_id, proof_url, reference_id, bundle_ref, paid_at, created_at';

Future<ReconcileData> loadReconcile() async {
  final res = await Future.wait<Object?>([
    supabase.from('statement_lines').select().eq('status', 'open').order('txn_date', ascending: false).limit(500),
    supabase.from('payments').select(_pendingCols).eq('status', 'pending').or('transaction_id.not.is.null,proof_url.not.is.null,bundle_ref.not.is.null').order('created_at', ascending: false).limit(1000),
    selectAll((from, to) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').order('full_name').order('id').range(from, to)),
    supabase.from('bank_statement_imports').select().order('created_at', ascending: false).limit(10),
  ]);
  var lines = (res[0] as List).map((r) => BankCredit.fromRow((r as Map).cast<String, dynamic>())).toList();
  final students = [for (final s in res[2] as List) ReconcileStudent('${s['id']}', '${s['full_name'] ?? s['email'] ?? 'Student'}')];
  final names = {for (final s in students) s.id: s.name};

  // A credit whose UTR already sits on a verified payment (admin verified it by hand) needs no work: close it.
  var autoClosed = 0;
  final utrs = {for (final l in lines) ?l.utr}.toList();
  if (utrs.isNotEmpty) {
    final done = <String>{};
    for (final chunk in idChunks(utrs)) {
      final rows = await supabase.from('payments').select('transaction_id').eq('status', 'paid').inFilter('transaction_id', chunk);
      for (final r in rows) {
        done.add('${r['transaction_id']}');
      }
    }
    final closeIds = [for (final l in lines) if (l.utr != null && done.contains(l.utr)) l.id];
    if (closeIds.isNotEmpty) {
      await supabase.from('statement_lines').update({'status': 'matched', 'note': 'Already verified', 'resolved_at': DateTime.now().toUtc().toIso8601String()}).inFilter('id', closeIds);
      autoClosed = closeIds.length;
      lines = [for (final l in lines) if (!closeIds.contains(l.id)) l];
    }
  }

  return ReconcileData(
    credits: lines,
    pending: [for (final r in res[1] as List) PendingFee.fromRow((r as Map).cast<String, dynamic>(), names['${r['student_id']}'] ?? 'Student')],
    students: students,
    imports: [for (final r in res[3] as List) StatementImport.fromRow((r as Map).cast<String, dynamic>())],
    autoClosed: autoClosed,
  );
}

// --------------------------------------------------------------------------------------- import

/// Reads a picked statement file: UTF-8, else Latin-1 (Excel CSVs saved in a Windows code page).
Future<String> readStatementFile(String path) async {
  final bytes = await File(path.startsWith('file:') ? Uri.parse(path).toFilePath() : path).readAsBytes();
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// Auto-detected parse off the UI isolate (statements can be thousands of rows). Null = header not recognised.
Future<ParsedStatement?> parseStatementOffThread(String text, String fileName) => runHeavy(() => parseStatement(text, fileName: fileName), size: text.length);

/// Stores [credits] under a new import row. Lines seen in an earlier import (same hash) are skipped by the unique
/// index. Returns (new, duplicates).
Future<({int fresh, int duplicates})> saveImport({required String fileName, String? bank, required List<StatementLine> credits}) async {
  final imp = await supabase
      .from('bank_statement_imports')
      .insert({'file_name': fileName.length > 200 ? fileName.substring(0, 200) : fileName, 'bank': bank, 'credit_count': credits.length})
      .select('id')
      .single();
  final importId = '${imp['id']}';
  var fresh = 0;
  for (var i = 0; i < credits.length; i += 500) {
    final part = credits.sublist(i, i + 500 > credits.length ? credits.length : i + 500);
    final inserted = await supabase.from('statement_lines').upsert([for (final c in part) c.toRow(importId)], onConflict: 'line_hash', ignoreDuplicates: true).select('id');
    fresh += inserted.length;
  }
  final duplicates = credits.length - fresh;
  await supabase.from('bank_statement_imports').update({'new_count': fresh, 'duplicate_count': duplicates}).eq('id', importId);
  return (fresh: fresh, duplicates: duplicates);
}

// --------------------------------------------------------------------------------------- verify

Future<void> _allocate(BankCredit line, List<String> paymentIds, int paise, {String? note}) async {
  final row = await supabase.from('statement_lines').select('allocated, amount, payment_ids').eq('id', line.id).single();
  final allocated = ((row['allocated'] as num?)?.toInt() ?? 0) + paise;
  final amount = (row['amount'] as num?)?.toInt() ?? line.amountPaise;
  await supabase.from('statement_lines').update({
    'allocated': allocated,
    'payment_ids': [...((row['payment_ids'] as List?) ?? const []).map((e) => '$e'), ...paymentIds],
    'status': allocated >= amount ? 'matched' : 'open',
    'note': ?note,
    'resolved_by': supabase.auth.currentUser?.id,
    'resolved_at': DateTime.now().toUtc().toIso8601String(),
  }).eq('id', line.id);
}

/// Approves every pending row of [claim] against bank [line] (PATCH → status paid + family notification), then
/// records the allocation on the line. [bankAmountPaise] rewrites a single row's amount to what actually arrived.
Future<void> verifyClaim(Claim claim, BankCredit line, {int? bankAmountPaise}) async {
  final ids = <String>[];
  var total = 0;
  for (final p in claim.payments) {
    final amount = bankAmountPaise != null && claim.payments.length == 1 ? bankAmountPaise : p.amountPaise;
    await api<Object?>('/api/payments/record', method: 'PATCH', timeout: const Duration(seconds: 75), body: {
      'paymentId': p.id,
      'status': 'paid',
      if (amount != p.amountPaise) 'amount': amount,
      if (line.utr != null && p.utr != line.utr) 'transactionId': line.utr,
      'paidAt': line.date,
    });
    ids.add(p.id);
    total += amount;
  }
  await _allocate(line, ids, total > line.remainingPaise ? line.remainingPaise : total);
}

/// A credit that no submission claims: record it for [studentId]/[month]/[year] and approve it (create pending, then
/// PATCH to paid, so the family gets the same notification as any verified payment). The month's fee reference is the
/// idempotency key: a retry, or a family submission already filed under that reference, is reused instead of
/// duplicated. Returns the amount allocated from the credit.
Future<int> createAndVerify(BankCredit line, {required String studentId, required int month, required int year, required int amountPaise}) async {
  final ref = feeReference(studentId, month, year);
  Future<Map?> post(String key) async => (await api<Map<String, dynamic>?>('/api/payments/record', method: 'POST', timeout: const Duration(seconds: 75), body: {
        'clientRequestId': key,
        'studentId': studentId,
        'amount': amountPaise,
        'month': month,
        'year': year,
        'status': 'pending',
        'paymentMethod': 'upi',
        if (line.utr != null) 'transactionId': line.utr,
        'description': 'Fee payment for ${ymLabel(ymOf(year, month))} (bank statement ${line.date})',
      }))?['payment'] as Map?;
  var payment = await post(ref);
  // That month's reference is already settled (part payment, second instalment): file this credit separately.
  if (payment?['status'] == 'paid') payment = await post('$ref-${line.id.replaceAll('-', '').substring(0, 8)}');
  final id = payment?['id'];
  if (id == null) throw Exception('The server did not return the payment');
  if (payment?['status'] != 'paid') {
    await api<Object?>('/api/payments/record', method: 'PATCH', timeout: const Duration(seconds: 75), body: {
      'paymentId': id,
      'status': 'paid',
      'paidAt': line.date,
      if (line.utr != null) 'transactionId': line.utr,
    });
  }
  final got = (payment?['amount'] as num?)?.toInt() ?? amountPaise;
  final used = got > line.remainingPaise ? line.remainingPaise : got;
  await _allocate(line, ['$id'], used);
  return used;
}

/// Not a fee (rent refund, own transfer...): hide the credit from reconciliation.
Future<void> ignoreLine(BankCredit line, String note) => supabase.from('statement_lines').update({
      'status': 'ignored',
      'note': note,
      'resolved_by': supabase.auth.currentUser?.id,
      'resolved_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', line.id);

/// Rejects a submission whose money never arrived (PATCH → failed; the family is told and can pay again).
Future<void> rejectClaim(Claim claim, String reason) async {
  for (final p in claim.payments) {
    await api<Object?>('/api/payments/record', method: 'PATCH', timeout: const Duration(seconds: 75), body: {'paymentId': p.id, 'status': 'failed', 'reason': reason});
  }
}
