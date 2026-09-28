/// Bank statement (CSV) → pending UPI fee matcher. The fee account is a personal account, so there is no
/// gateway webhook: the tutor/admin downloads the statement from net banking and this pairs its credits
/// with the payments families submitted. Pure Dart; the sheet runs it through `runHeavy`.
library;

import 'package:csv/csv.dart';

import '../models/payment.dart';
import 'upi_payment.dart' show upiRefCode;

/// One credit line of the statement.
class StatementCredit {
  final DateTime date; // calendar date, UTC midnight
  final String narration;
  final int amountPaise;

  /// 12-digit UPI UTR / IMPS RRN numbers found in the narration or the ref/cheque column.
  final Set<String> refs;
  const StatementCredit({required this.date, required this.narration, required this.amountPaise, required this.refs});
}

class ParsedStatement {
  final List<StatementCredit> credits;
  final String? error;
  const ParsedStatement(this.credits, [this.error]);
}

enum MatchStrength { strong, possible }

class StatementMatch {
  final Payment payment;
  final StatementCredit credit;
  final MatchStrength strength;
  final List<String> reasons;
  const StatementMatch({required this.payment, required this.credit, required this.strength, required this.reasons});
}

class ReconcileResult {
  final List<StatementMatch> strong;
  final List<StatementMatch> possible;
  final List<Payment> unmatched;
  final int creditCount;
  final String? error;
  const ReconcileResult({this.strong = const [], this.possible = const [], this.unmatched = const [], this.creditCount = 0, this.error});
}

const excelNotSupported = 'Excel files cannot be read here. In net banking, download the statement as CSV (or open it in Excel / Sheets and "Save as CSV"), then pick that file.';

/// Real .xls (OLE) / .xlsx (zip) bytes. Some banks' ".xls" is plain tab-separated text, which parses fine.
bool isBinarySpreadsheet(List<int> b) =>
    b.length >= 4 && ((b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04) || (b[0] == 0xD0 && b[1] == 0xCF && b[2] == 0x11 && b[3] == 0xE0));

/// Digits of a UTR as typed ("4123 4567 8901 (Backup UPI)", HDFC's zero-padded "0000412345678901").
/// Null when fewer than 6 digits remain (e.g. the "UPI-PRIMARY" placeholder).
String? normalizeUtr(String? s) {
  var d = (s ?? '').replaceAll(RegExp(r'\D'), '');
  while (d.length > 12 && d.startsWith('0')) {
    d = d.substring(1);
  }
  return d.length >= 6 ? d : null;
}

final _digitRun = RegExp(r'\d+');
final _nonAlnum = RegExp(r'[^A-Z0-9]');
final _nonLetter = RegExp(r'[^A-Z]+');
const _months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};

/// dd/mm/yyyy, dd-mm-yy, dd.mm.yyyy, dd-MMM-yy, "01 Sep 2026", yyyy-mm-dd; trailing time ignored. Indian banks are day-first.
DateTime? parseStatementDate(String raw) {
  final s = raw.trim();
  var m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (m != null) return _ymd(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  m = RegExp(r'^(\d{1,2})[/\-. ](\d{1,2})[/\-. ](\d{2,4})\b').firstMatch(s);
  if (m != null) return _ymd(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
  m = RegExp(r'^(\d{1,2})[/\-. ]+([A-Za-z]{3,9})[/\-., ]+(\d{2,4})\b').firstMatch(s);
  if (m != null) {
    final mon = _months[m[2]!.substring(0, 3).toLowerCase()];
    if (mon != null) return _ymd(int.parse(m[3]!), mon, int.parse(m[1]!));
  }
  return null;
}

DateTime? _ymd(int y, int m, int d) {
  if (y < 100) y += 2000;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final dt = DateTime.utc(y, m, d);
  return dt.month == m ? dt : null;
}

/// "1,50,000.00", "₹ 1,500.00 Cr", "Rs.500", "-250.00" → signed paise. Null for blank / non-numeric cells.
int? _paise(String s) {
  final m = RegExp(r'(-?)\s*(\d[\d,]*(?:\.\d+)?)').firstMatch(s);
  if (m == null) return null;
  final v = double.tryParse(m[2]!.replaceAll(',', ''));
  if (v == null) return null;
  return (v * 100).round() * (m[1] == '-' ? -1 : 1);
}

typedef _Cols = ({int date, int narr, int credit, int amount, int type, int ref, int score});

/// Recognise a header row by its column names (SBI, HDFC, ICICI, Axis, Kotak, Canara, Indian Bank, KVB,
/// IOB, Federal all use some mix of these). Null unless date + narration + a credit/amount column exist.
_Cols? _columns(List<dynamic> row) {
  var date = -1, valueDate = -1, narr = -1, credit = -1, amount = -1, type = -1, ref = -1;
  for (var i = 0; i < row.length; i++) {
    final h = '${row[i]}'.toLowerCase().replaceAll(RegExp(r'[^a-z/]'), '');
    if (h.isEmpty) continue;
    if (h.contains('date') || h.endsWith('dt')) {
      if (h.contains('value')) {
        if (valueDate < 0) valueDate = i;
      } else if (date < 0) {
        date = i;
      }
    } else if (const {'dr/cr', 'cr/dr', 'drcr', 'crdr', 'type', 'debit/credit', 'credit/debit'}.contains(h)) {
      if (type < 0) type = i;
    } else if (!h.contains('debit') && (h == 'cr' || h.startsWith('credit') || h.contains('deposit'))) {
      if (credit < 0) credit = i;
    } else if (h.startsWith('amount') || const {'amt', 'txnamount', 'tranamount', 'transactionamount'}.contains(h)) {
      if (amount < 0) amount = i;
    } else if (RegExp(r'ref|chq|cheque|utr').hasMatch(h)) {
      if (ref < 0) ref = i;
    } else if (RegExp(r'narr?ation|description|particular|remark|detail').hasMatch(h)) {
      if (narr < 0) narr = i;
    }
  }
  if (date < 0) date = valueDate;
  if (date < 0 || narr < 0 || (credit < 0 && amount < 0)) return null;
  final score = [date, narr, credit, amount, type, ref].where((i) => i >= 0).length;
  return (date: date, narr: narr, credit: credit, amount: amount, type: type, ref: ref, score: score);
}

/// Parse a bank statement export. Tolerates preamble rows (account details), quoted fields, footers and
/// comma / tab / semicolon / pipe separators; keeps credit rows only.
ParsedStatement parseBankStatement(String text) {
  final src = text.replaceFirst('﻿', '');
  if (src.trim().isEmpty) return const ParsedStatement([], 'The file is empty.');
  if (src.trimLeft().startsWith('<')) return const ParsedStatement([], excelNotSupported);
  List<List<dynamic>>? rows;
  _Cols? cols;
  var headerAt = -1;
  for (final d in const [',', '\t', ';', '|']) {
    if (!src.contains(d)) continue;
    final parsed = Csv(fieldDelimiter: d, autoDetect: false).decode(src);
    for (var i = 0; i < parsed.length && i < 80; i++) {
      final c = _columns(parsed[i]);
      if (c == null) continue;
      if (cols == null || c.score > cols.score) {
        rows = parsed;
        cols = c;
        headerAt = i;
      }
      break;
    }
  }
  if (rows == null || cols == null) {
    return const ParsedStatement([], 'Could not find the transaction table (Date / Narration / Credit columns). Export the statement as CSV from net banking and try again.');
  }
  String cell(List<dynamic> r, int i) => i >= 0 && i < r.length ? '${r[i]}'.trim() : '';
  final credits = <StatementCredit>[];
  for (final r in rows.skip(headerAt + 1)) {
    final date = parseStatementDate(cell(r, cols.date));
    if (date == null) continue; // opening balance, totals, "*** end of statement ***"
    int? amount;
    if (cols.credit >= 0) {
      amount = _paise(cell(r, cols.credit));
    } else {
      final raw = cell(r, cols.amount);
      final v = _paise(raw);
      final t = cell(r, cols.type).toLowerCase();
      final lower = raw.toLowerCase();
      final isCredit = t.isNotEmpty ? t.startsWith('c') : lower.contains('cr') || (!lower.contains('dr') && (v ?? 0) > 0);
      amount = isCredit ? v?.abs() : null;
    }
    if (amount == null || amount <= 0) continue;
    final narration = cell(r, cols.narr);
    final refs = <String>{
      for (final m in _digitRun.allMatches('$narration ${cell(r, cols.ref)}'))
        if (normalizeUtr(m[0]) case final u? when u.length == 12) u,
    };
    credits.add(StatementCredit(date: date, narration: narration, amountPaise: amount, refs: refs));
  }
  return ParsedStatement(credits);
}

/// Calendar date (IST) the family says they paid, else when the row was created.
DateTime? _paymentDay(Payment p) {
  final s = (p.paidAt?.isNotEmpty == true ? p.paidAt : p.createdAt) ?? '';
  final d = DateTime.tryParse(s);
  if (d == null) return null;
  if (s.length <= 10) return DateTime.utc(d.year, d.month, d.day);
  final ist = d.toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime.utc(ist.year, ist.month, ist.day);
}

Set<String> _nameTokens(Iterable<String> names) => {
      for (final n in names)
        for (final w in n.toUpperCase().split(_nonLetter))
          if (w.length >= 3) w,
    };

bool _nameHit(Set<String> tokens, String narration) {
  final words = narration.toUpperCase().split(_nonLetter).where((w) => w.length >= 3);
  // Banks truncate ("RAVI KUMA") or glue ("RAVIKUMAR@okaxis") payer names.
  return words.any((w) => tokens.any((t) => w == t || (w.length >= 4 && t.startsWith(w)) || (t.length >= 4 && w.startsWith(t))));
}

String _rupees(int paise) => '₹${paise % 100 == 0 ? paise ~/ 100 : (paise / 100).toStringAsFixed(2)}';

/// Pair statement credits with pending payments.
/// STRONG: the UTR the family typed is in the credit line and the amount is equal (a multi-month submission
/// shares one UTR across rows, so their sum must equal the credit). POSSIBLE: same amount, within ±3 days,
/// and a partial UTR, the "SVR <code>" note or a payer-name word in the narration. Each credit is used once.
/// [names]: student id → names the payer may show up as (student, father, mother).
ReconcileResult matchStatement(List<StatementCredit> credits, List<Payment> pending, Map<String, List<String>> names) {
  final used = <int>{};
  final strong = <StatementMatch>[];
  final groups = <String, List<Payment>>{};
  final rest = <Payment>[];
  for (final p in pending) {
    final u = normalizeUtr(p.transactionId);
    if (u != null && u.length == 12) {
      (groups[u] ??= []).add(p);
    } else {
      rest.add(p);
    }
  }
  for (final MapEntry(key: utr, value: ps) in groups.entries) {
    final total = ps.fold<int>(0, (s, p) => s + p.amount);
    var hit = -1;
    for (var i = 0; i < credits.length && hit < 0; i++) {
      if (!used.contains(i) && credits[i].amountPaise == total && credits[i].refs.contains(utr)) hit = i;
    }
    if (hit < 0) {
      rest.addAll(ps);
      continue;
    }
    used.add(hit);
    for (final p in ps) {
      strong.add(StatementMatch(payment: p, credit: credits[hit], strength: MatchStrength.strong, reasons: ['UTR $utr', ps.length > 1 ? '${ps.length} months = ${_rupees(total)}' : 'Amount ${_rupees(total)}']));
    }
  }

  // ponytail: O(pending × credits) scan + greedy best-score pick; fine for a month's statement.
  final cands = <({Payment p, int i, int score, List<String> why})>[];
  for (final p in rest) {
    final day = _paymentDay(p);
    if (day == null) continue;
    final utr = normalizeUtr(p.transactionId);
    final code = 'SVR${upiRefCode(p.studentId)}';
    final tokens = _nameTokens(names[p.studentId] ?? const []);
    for (var i = 0; i < credits.length; i++) {
      final c = credits[i];
      if (used.contains(i) || c.amountPaise != p.amount) continue;
      final gap = c.date.difference(day).inDays;
      if (gap.abs() > 3) continue;
      final why = <String>[];
      var score = 3 - gap.abs();
      if (utr != null && c.refs.any((r) => r.contains(utr) || utr.contains(r) || r.substring(6) == utr.substring(utr.length - 6))) {
        why.add('UTR ends ${utr.substring(utr.length - 4)}');
        score += 6;
      }
      if (c.narration.toUpperCase().replaceAll(_nonAlnum, '').contains(code)) {
        why.add('Note has SVR ${upiRefCode(p.studentId)}');
        score += 6;
      }
      if (tokens.isNotEmpty && _nameHit(tokens, c.narration)) {
        why.add('Name in narration');
        score += 4;
      }
      if (why.isEmpty) continue;
      why.add(gap == 0 ? 'Same day' : '${gap.abs()} day${gap.abs() == 1 ? '' : 's'} apart');
      cands.add((p: p, i: i, score: score, why: why));
    }
  }
  cands.sort((a, b) => b.score.compareTo(a.score));
  final possible = <StatementMatch>[];
  final taken = <String>{};
  for (final c in cands) {
    if (used.contains(c.i) || taken.contains(c.p.id)) continue;
    used.add(c.i);
    taken.add(c.p.id);
    possible.add(StatementMatch(payment: c.p, credit: credits[c.i], strength: MatchStrength.possible, reasons: c.why));
  }
  return ReconcileResult(
    strong: strong,
    possible: possible,
    unmatched: [for (final p in rest) if (!taken.contains(p.id)) p],
    creditCount: credits.length,
  );
}

/// Parse + match in one call (what the sheet sends to a background isolate).
ReconcileResult reconcileStatement(String text, List<Payment> pending, Map<String, List<String>> names) {
  final parsed = parseBankStatement(text);
  if (parsed.error != null) return ReconcileResult(unmatched: pending, error: parsed.error);
  if (parsed.credits.isEmpty) return ReconcileResult(unmatched: pending, error: 'No credit entries found in this statement.');
  return matchStatement(parsed.credits, pending, names);
}
