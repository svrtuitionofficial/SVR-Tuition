/// Bank statement import + reconciliation, pure logic (no Flutter / Supabase): parse an Indian bank's CSV / TSV /
/// HTML-"xls" export into credit lines, pull the UPI UTR and our fee reference out of each narration, and match the
/// credits to families' pending UPI submissions. Unit-tested in test/bank_statement_test.dart.
library;

import 'dart:math' as math;

import 'package:csv/csv.dart';

import 'fee_engine.dart';

// --------------------------------------------------------------------------------------- reading the file

/// Rows of a statement file. Handles CSV / TSV / semicolon exports and the HTML tables many banks save as ".xls".
/// Throws [FormatException] for a real (binary) Excel file.
List<List<String>> statementRows(String text) {
  var t = text.startsWith('﻿') ? text.substring(1) : text;
  if (t.startsWith('ÐÏ\u0011à') || t.startsWith('PK\u0003\u0004')) {
    throw const FormatException('This is an Excel workbook. Open it and use File → Save as → CSV, then import the CSV.');
  }
  final head = t.trimLeft();
  if (head.startsWith('<') && RegExp(r'<t[dh][\s>]', caseSensitive: false).hasMatch(t)) return _htmlRows(t);
  t = t.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final rows = const CsvDecoder(skipEmptyLines: true).convert(t);
  return [
    for (final r in rows)
      if (r.any((c) => '$c'.trim().isNotEmpty)) [for (final c in r) '$c'.trim()],
  ];
}

final _wsRe = RegExp(r'\s+');
final _commaRe = RegExp(r',');
final _isoDateRe = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})');
final _numDateRe = RegExp(r'^(\d{1,2})[-/. ](\d{1,2})[-/. ](\d{2,4})(?!\d)');
final _dmyNamedDateRe = RegExp(r'^(\d{1,2})[-/. ]?([a-z]{3,4})[a-z]*[-/. ]?(\d{2,4})(?!\d)');
final _mdyNamedDateRe = RegExp(r'^([a-z]{3,4})[a-z]* (\d{1,2}) (\d{4})');
final _amtStripRe = RegExp(r'(inr|rs\.?|₹|cr\.?$|dr\.?$|[,()\s])');
final _failedStatusRe = RegExp(r'^(fail|failed|failure|declined|rejected|reversed|refunded|pending|cancel)', caseSensitive: false);
final _upiUtrRe = RegExp(r'UPI[\s/:\-]*(?:CR|IN|DR|P2P|P2M)?[\s/:\-]*(\d{12})(?!\d)');
final _nonDigitsRe = RegExp(r'\D');
final _leadZeros12Re = RegExp(r'^0+(?=\d{12}$)');
final _zerosOnlyRe = RegExp(r'^0+$');
final _nonAlnumRe = RegExp(r'[^a-z0-9]+');
final _brRe = RegExp(r'<br\s*/?>', caseSensitive: false);
final _tagRe = RegExp(r'<[^>]+>');
final _trRe = RegExp(r'<tr[^>]*>(.*?)</tr>', caseSensitive: false, dotAll: true);
final _tdRe = RegExp(r'<t[dh][^>]*>(.*?)</t[dh]>', caseSensitive: false, dotAll: true);

List<List<String>> _htmlRows(String html) {
  String clean(String cell) => cell
      .replaceAll(_brRe, ' ')
      .replaceAll(_tagRe, '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(_wsRe, ' ')
      .trim();
  final out = <List<String>>[];
  for (final tr in _trRe.allMatches(html)) {
    final cells = [for (final td in _tdRe.allMatches(tr[1]!)) clean(td[1]!)];
    if (cells.any((c) => c.isNotEmpty)) out.add(cells);
  }
  return out;
}

// --------------------------------------------------------------------------------------- columns

/// Which column holds what. [credit] for split Debit / Credit layouts; [amount] (+ optional [drCr]) for one signed /
/// flagged amount column (Kotak, Canara, PhonePe / GPay business exports).
class ColumnMap {
  final int date;
  final int? narration;
  final int? ref;
  final int? credit;
  final int? debit;
  final int? amount;
  final int? drCr;
  final int? status;
  const ColumnMap({required this.date, this.narration, this.ref, this.credit, this.debit, this.amount, this.drCr, this.status});

  bool get valid => credit != null || amount != null;

  ColumnMap copyWith({int? date, int? narration, int? ref, int? credit, int? amount, int? drCr, bool clearRef = false, bool clearCredit = false, bool clearAmount = false, bool clearDrCr = false}) => ColumnMap(
        date: date ?? this.date,
        narration: narration ?? this.narration,
        ref: clearRef ? null : (ref ?? this.ref),
        credit: clearCredit ? null : (credit ?? this.credit),
        debit: debit,
        amount: clearAmount ? null : (amount ?? this.amount),
        drCr: clearDrCr ? null : (drCr ?? this.drCr),
        status: status,
      );
}

String _norm(String h) => h.toLowerCase().replaceAll(_nonAlnumRe, ' ').trim();

bool _has(String h, List<String> words) => words.any((w) => RegExp('(^| )$w').hasMatch(h));

bool _isDrCr(String h) => h == 'type' || h == 'dr cr' || h == 'cr dr' || h == 'debit credit' || h == 'credit debit' || _has(h, ['transaction type', 'txn type', 'dr cr', 'cr dr', 'cr dr indicator']);
bool _isBalance(String h) => _has(h, ['balance', 'bal']);
bool _isNarration(String h) => _has(h, ['narration', 'description', 'particulars', 'remark', 'details', 'transaction remarks']);
bool _isCredit(String h) => h == 'cr' || (!_isDrCr(h) && !_isBalance(h) && _has(h, ['deposit', 'credit', 'cr amount', 'received', 'amount credited']));
bool _isDebit(String h) => h == 'dr' || (!_isDrCr(h) && !_isBalance(h) && _has(h, ['withdrawal', 'withdrawl', 'debit', 'dr amount', 'amount debited']));
bool _isAmount(String h) => !_isBalance(h) && _has(h, ['amount', 'amt', 'txn amount']) && !_isCredit(h) && !_isDebit(h);
bool _isRef(String h) => !_isNarration(h) && _has(h, ['ref', 'chq', 'cheque', 'utr', 'rrn', 'transaction id', 'txn id', 'upi transaction id', 'upi ref']);
bool _isStatus(String h) => h == 'status' || _has(h, ['transaction status', 'payment status']);
int _dateRank(String h) => !h.contains('date') && h != 'dt' && !h.endsWith(' dt')
    ? 0
    : h.contains('value')
        ? 1
        : 2;

/// Column roles guessed from a header row; null when no date or amount column is recognisable.
ColumnMap? detectColumns(List<String> header) {
  final h = header.map(_norm).toList();
  int? first(bool Function(String) f) {
    for (var i = 0; i < h.length; i++) {
      if (f(h[i])) return i;
    }
    return null;
  }

  int? date;
  var best = 0;
  for (var i = 0; i < h.length; i++) {
    final r = _dateRank(h[i]);
    if (r > best) {
      best = r;
      date = i;
    }
  }
  if (date == null) return null;
  final credit = first(_isCredit);
  final amount = credit == null ? first(_isAmount) : null;
  final map = ColumnMap(
    date: date,
    narration: first(_isNarration),
    // A UTR / RRN column beats a generic "Transaction ID" (PhonePe / GPay business exports have both).
    ref: first((x) => _isRef(x) && _has(x, ['utr', 'rrn'])) ?? first(_isRef),
    credit: credit,
    debit: first(_isDebit),
    amount: amount,
    drCr: first(_isDrCr),
    status: first(_isStatus),
  );
  return map.valid ? map : null;
}

/// Index of the header row (banks put account details above it) and its detected columns.
({int index, ColumnMap map})? findHeader(List<List<String>> rows) {
  for (var i = 0; i < math.min(rows.length, 40); i++) {
    final m = detectColumns(rows[i]);
    if (m != null) return (index: i, map: m);
  }
  return null;
}

/// Bank / app name from the file's first lines, for the import history ("HDFC Bank").
String? guessBank(List<List<String>> rows, [String fileName = '']) {
  final text = '${rows.take(15).map((r) => r.join(' ')).join(' ')} $fileName'.toLowerCase();
  const names = {
    'state bank of india': 'SBI',
    'sbi': 'SBI',
    'hdfc': 'HDFC Bank',
    'icici': 'ICICI Bank',
    'axis': 'Axis Bank',
    'kotak': 'Kotak Mahindra Bank',
    'canara': 'Canara Bank',
    'indian overseas': 'Indian Overseas Bank',
    'iob': 'Indian Overseas Bank',
    'indian bank': 'Indian Bank',
    'phonepe': 'PhonePe Business',
    'google pay': 'Google Pay Business',
    'gpay': 'Google Pay Business',
    'paytm': 'Paytm Business',
  };
  for (final e in names.entries) {
    if (RegExp('(^|[^a-z])${e.key}([^a-z]|\$)').hasMatch(text)) return e.value;
  }
  return null;
}

// --------------------------------------------------------------------------------------- cells

const _mon = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'sept': 9, 'oct': 10, 'nov': 11, 'dec': 12};

String _iso(int y, int m, int d) => '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';

/// Statement date → `yyyy-MM-dd`. Indian banks write day first (dd/MM/yyyy, dd-MMM-yy, "06 Oct 2026"); ISO and
/// "Oct 06, 2026" are accepted too. A trailing time is ignored.
String? parseStatementDate(String raw) {
  final s = raw.trim().toLowerCase().replaceAll(_commaRe, ' ').replaceAll(_wsRe, ' ');
  if (s.isEmpty) return null;
  int fullYear(int y) => y < 100 ? 2000 + y : y;
  bool ok(int y, int m, int d) => y >= 2000 && y <= 2100 && m >= 1 && m <= 12 && d >= 1 && d <= DateTime.utc(y, m + 1, 0).day;

  var m = _isoDateRe.firstMatch(s);
  if (m != null) {
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    return ok(y, mo, d) ? _iso(y, mo, d) : null;
  }
  m = _numDateRe.firstMatch(s);
  if (m != null) {
    var d = int.parse(m[1]!), mo = int.parse(m[2]!);
    final y = fullYear(int.parse(m[3]!));
    if (mo > 12 && d <= 12) (d, mo) = (mo, d);
    return ok(y, mo, d) ? _iso(y, mo, d) : null;
  }
  m = _dmyNamedDateRe.firstMatch(s);
  if (m != null && _mon.containsKey(m[2])) {
    final d = int.parse(m[1]!), mo = _mon[m[2]]!, y = fullYear(int.parse(m[3]!));
    return ok(y, mo, d) ? _iso(y, mo, d) : null;
  }
  m = _mdyNamedDateRe.firstMatch(s);
  if (m != null && _mon.containsKey(m[1])) {
    final d = int.parse(m[2]!), mo = _mon[m[1]]!, y = int.parse(m[3]!);
    return ok(y, mo, d) ? _iso(y, mo, d) : null;
  }
  return null;
}

/// Statement amount → signed paise. "1,500.00", "₹ 1,500", "1500.00 Cr", "(200.00)", "-200", "INR 1,500.50".
/// A "Dr" suffix or brackets make it negative. Null for blanks / "-".
int? parseStatementAmount(String raw) {
  var s = raw.trim().toLowerCase();
  if (s.isEmpty || s == '-' || s == '--') return null;
  var sign = 1;
  if (s.endsWith('dr') || s.endsWith('dr.')) sign = -1;
  if (s.startsWith('(') && s.endsWith(')')) sign = -1;
  s = s.replaceAll(_amtStripRe, '');
  if (s.startsWith('-')) {
    sign = -sign;
    s = s.substring(1);
  } else if (s.startsWith('+')) {
    s = s.substring(1);
  }
  final v = double.tryParse(s);
  if (v == null) return null;
  return sign * (v * 100).round();
}

bool _isCreditFlag(String v) {
  final s = v.trim().toLowerCase();
  return s == 'cr' || s == 'c' || s == 'credit' || s == 'cr.' || s.startsWith('credit') || s == 'deposit' || s == 'received';
}

bool _isFailedStatus(String v) => _failedStatusRe.hasMatch(v.trim());

// --------------------------------------------------------------------------------------- lines

/// One credit of the statement, ready to store in `statement_lines`.
class StatementLine {
  final String date; // yyyy-MM-dd
  final String narration;
  final String? ref;
  final int amountPaise;
  final String? utr;
  final String? feeRef;
  final String hash;
  const StatementLine({required this.date, required this.narration, this.ref, required this.amountPaise, this.utr, this.feeRef, required this.hash});

  Map<String, dynamic> toRow(String? importId) => {
        'import_id': importId,
        'line_hash': hash,
        'txn_date': date,
        'narration': narration.length > 500 ? narration.substring(0, 500) : narration,
        'bank_ref': ref == null ? null : (ref!.length > 80 ? ref!.substring(0, 80) : ref),
        'amount': amountPaise,
        'utr': utr,
        'fee_ref': feeRef,
      };
}

/// UTR of a statement line: a 12-digit run right after "UPI", else a labelled one, else the reference column, else
/// any lone 12-digit number.
String? lineUtr(String narration, String? ref) {
  final t = narration.toUpperCase();
  final upi = _upiUtrRe.firstMatch(t);
  if (upi != null) return upi[1];
  // HDFC pads the reference with zeros to 16 digits.
  final r = (ref ?? '').replaceAll(_nonDigitsRe, '').replaceFirst(_leadZeros12Re, '');
  if (r.length == 12) return r;
  return extractUtr(narration) ?? extractUtr(ref);
}

/// FNV-1a 32 → 8 hex chars (two seeds give a 16-char line hash; plenty for dedupe within one centre's statements).
String _fnv(String s, int seed) {
  var h = seed;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

String lineHash(String key) => '${_fnv(key, 0x811c9dc5)}${_fnv(key, 0x050c5d1f)}';

/// Result of reading a statement: the credit lines plus what was skipped and why.
class ParsedStatement {
  final List<List<String>> rows;
  final int headerIndex;
  final ColumnMap map;
  final List<StatementLine> credits;
  final int debits;
  final int unreadable;
  final String? bank;
  const ParsedStatement({required this.rows, required this.headerIndex, required this.map, required this.credits, required this.debits, required this.unreadable, this.bank});

  List<String> get headers => rows[headerIndex];
}

/// Credit lines of [rows] under [headerIndex] using [map]. Debits, failed rows and unreadable rows are counted, not
/// returned. Identical lines in one file get an occurrence number so both are kept (and stay deduped on re-import).
ParsedStatement extractCredits(List<List<String>> rows, int headerIndex, ColumnMap map, {String fileName = ''}) {
  String cell(List<String> r, int? i) => i == null || i >= r.length ? '' : r[i];
  final credits = <StatementLine>[];
  final seen = <String, int>{};
  var debits = 0, unreadable = 0;
  final textCols = {
    for (var i = 0; i < rows[headerIndex].length; i++)
      if (i != map.date && i != map.credit && i != map.debit && i != map.amount && i != map.drCr && i != map.status && !_isBalance(_norm(rows[headerIndex][i]))) i,
  };
  for (var i = headerIndex + 1; i < rows.length; i++) {
    final r = rows[i];
    final date = parseStatementDate(cell(r, map.date));
    if (date == null) {
      // Footers ("Opening balance", totals, "** end of statement **") have no date: skip silently.
      if (r.where((c) => c.isNotEmpty).length > 2 && (parseStatementAmount(cell(r, map.credit ?? map.amount)) ?? 0) != 0) unreadable++;
      continue;
    }
    if (map.status != null && _isFailedStatus(cell(r, map.status))) continue;
    int? amount;
    if (map.credit != null) {
      amount = parseStatementAmount(cell(r, map.credit));
      if (amount == null || amount == 0) {
        debits++;
        continue;
      }
      amount = amount.abs();
    } else {
      final raw = cell(r, map.amount);
      amount = parseStatementAmount(raw);
      if (amount == null || amount == 0) {
        unreadable++;
        continue;
      }
      final isCredit = map.drCr != null ? _isCreditFlag(cell(r, map.drCr)) : amount > 0;
      if (!isCredit) {
        debits++;
        continue;
      }
      amount = amount.abs();
    }
    final narration = map.narration != null
        ? cell(r, map.narration)
        : [for (final c in textCols) cell(r, c)].where((s) => s.isNotEmpty).join(' / ');
    final refRaw = cell(r, map.ref);
    final ref = refRaw.isEmpty || _zerosOnlyRe.hasMatch(refRaw) ? null : refRaw;
    final key = '$date|$amount|${narration.toUpperCase().replaceAll(_wsRe, ' ')}|${ref ?? ''}';
    final n = seen[key] = (seen[key] ?? 0) + 1;
    final utr = lineUtr(narration, ref);
    credits.add(StatementLine(
      date: date,
      narration: narration.isEmpty ? '(no description)' : narration,
      ref: ref,
      amountPaise: amount,
      utr: utr,
      feeRef: parseFeeReference('$narration $refRaw')?.normalized,
      hash: lineHash('$key#$n'),
    ));
  }
  return ParsedStatement(rows: rows, headerIndex: headerIndex, map: map, credits: credits, debits: debits, unreadable: unreadable, bank: guessBank(rows, fileName));
}

/// Reads a whole statement with auto-detected columns; null when no header row was recognised (→ manual mapping).
ParsedStatement? parseStatement(String text, {String fileName = ''}) {
  final rows = statementRows(text);
  final h = findHeader(rows);
  if (h == null) return null;
  return extractCredits(rows, h.index, h.map, fileName: fileName);
}

// --------------------------------------------------------------------------------------- matching

/// An open statement credit (from `statement_lines`), with what is still unallocated.
class BankCredit {
  final String id;
  final String date;
  final int amountPaise;
  final int allocatedPaise;
  final String narration;
  final String? utr;
  final String? feeRef;
  const BankCredit({required this.id, required this.date, required this.amountPaise, this.allocatedPaise = 0, required this.narration, this.utr, this.feeRef});

  int get remainingPaise => math.max(0, amountPaise - allocatedPaise);

  factory BankCredit.fromRow(Map<String, dynamic> r) => BankCredit(
        id: '${r['id']}',
        date: '${r['txn_date']}'.substring(0, math.min(10, '${r['txn_date']}'.length)),
        amountPaise: (r['amount'] as num?)?.toInt() ?? 0,
        allocatedPaise: (r['allocated'] as num?)?.toInt() ?? 0,
        narration: '${r['narration'] ?? ''}',
        utr: r['utr'] as String?,
        feeRef: r['fee_ref'] as String?,
      );
}

/// A family's pending UPI submission row.
class PendingFee {
  final String id;
  final String studentId;
  final String studentName;
  final int month;
  final int year;
  final int amountPaise;
  final String? utr;
  final String? referenceId;
  final String? bundleRef;
  final String date; // yyyy-MM-dd the family says they paid (else when submitted)
  const PendingFee({
    required this.id,
    required this.studentId,
    required this.studentName,
    required this.month,
    required this.year,
    required this.amountPaise,
    this.utr,
    this.referenceId,
    this.bundleRef,
    required this.date,
  });

  factory PendingFee.fromRow(Map<String, dynamic> r, String studentName) {
    final at = '${r['paid_at'] ?? r['created_at'] ?? ''}';
    final local = DateTime.tryParse(at)?.toLocal();
    return PendingFee(
      id: '${r['id']}',
      studentId: '${r['student_id']}',
      studentName: studentName,
      month: (r['month'] as num?)?.toInt() ?? 0,
      year: (r['year'] as num?)?.toInt() ?? 0,
      amountPaise: (r['amount'] as num?)?.toInt() ?? 0,
      utr: extractUtr(r['transaction_id'] as String?),
      referenceId: r['reference_id'] as String?,
      bundleRef: r['bundle_ref'] as String?,
      date: local == null ? '' : _iso(local.year, local.month, local.day),
    );
  }
}

/// Pending rows that belong to one UPI transfer (same UTR, or same multi-month reference). Siblings paid in one
/// transfer share a UTR, so a claim can span students.
class Claim {
  final String key;
  final List<PendingFee> payments;
  const Claim(this.key, this.payments);

  int get amountPaise => payments.fold(0, (s, p) => s + p.amountPaise);
  String? get utr => payments.map((p) => p.utr).whereType<String>().firstOrNull;
  String get date => payments.map((p) => p.date).where((d) => d.isNotEmpty).fold('', (a, b) => a.compareTo(b) > 0 ? a : b);
  String get names => {for (final p in payments) p.studentName}.join(', ');
  String get periods => [for (final p in payments) if (p.month >= 1 && p.month <= 12) '${_shortMonth[p.month - 1]} ${p.year}'].join(', ');
}

const _shortMonth = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Groups pending rows into claims: by UTR, else by multi-month reference, else one row each.
List<Claim> buildClaims(List<PendingFee> pending) {
  final groups = <String, List<PendingFee>>{};
  for (final p in pending) {
    final key = p.utr != null ? 'utr:${p.utr}' : (p.bundleRef != null && p.bundleRef!.isNotEmpty ? 'ref:${normalizeRef(p.bundleRef)}:${p.studentId}' : 'id:${p.id}');
    (groups[key] ??= []).add(p);
  }
  return [for (final e in groups.entries) Claim(e.key, e.value)];
}

enum MatchKind { exact, suggested, unmatched }

/// What to do with one credit. For [MatchKind.suggested] without a [claim], [studentId] + [months] name the student our
/// reference points to: the family paid but never submitted the UTR in the app.
class CreditMatch {
  final BankCredit credit;
  final MatchKind kind;
  final Claim? claim;
  final String reason;
  final String? studentId;
  final List<({int month, int year})> months;
  const CreditMatch(this.credit, this.kind, {this.claim, required this.reason, this.studentId, this.months = const []});

  /// Bank amount differs from what the family submitted (+ = paid more).
  int get differencePaise => claim == null ? 0 : credit.remainingPaise - claim!.amountPaise;
}

class ReconcileResult {
  final List<CreditMatch> exact;
  final List<CreditMatch> suggested;
  final List<CreditMatch> unmatched;

  /// Families' submissions with no credit in the imported statements yet.
  final List<Claim> unclaimed;
  const ReconcileResult({required this.exact, required this.suggested, required this.unmatched, required this.unclaimed});

  static const empty = ReconcileResult(exact: [], suggested: [], unmatched: [], unclaimed: []);
}

int _dayDiff(String a, String b) {
  final x = DateTime.tryParse(a), y = DateTime.tryParse(b);
  if (x == null || y == null) return 1 << 20;
  return x.difference(y).inDays.abs();
}

/// How many of the student's name parts (3+ letters) appear in the narration.
int nameScore(String narration, String names) {
  final n = narration.toUpperCase();
  return {for (final t in names.toUpperCase().split(RegExp(r'[^A-Z]+'))) if (t.length >= 3) t}.where(n.contains).length;
}

/// Matches open [credits] to [pending] submissions:
///  1. same UTR → exact when the amounts agree, else suggested (amount differs);
///  2. our reference code (SVR-XXXX-MMYY) → exact when the amounts agree; a reference with no submission suggests
///     its student ([studentsByCode] maps code → student ids; a shared code is ambiguous and left unmatched);
///  3. same amount within ±2 days → suggested, best name match first.
/// Each claim is used at most once.
ReconcileResult reconcile(List<BankCredit> credits, List<PendingFee> pending, {Map<String, List<String>> studentsByCode = const {}}) {
  final claims = buildClaims(pending);
  final byUtr = <String, Claim>{};
  final byRef = <String, Claim>{};
  for (final c in claims) {
    if (c.utr != null) byUtr[c.utr!] = c;
    for (final p in c.payments) {
      for (final r in [p.referenceId, p.bundleRef]) {
        final n = normalizeRef(r);
        // Only our own format: old random references ("SVR3F2A…") must not parse as a code + month.
        if (n.isNotEmpty && normalizeRef(parseFeeReference(n)?.normalized) == n) byRef.putIfAbsent(n, () => c);
      }
    }
  }
  final used = <String>{};
  final exact = <CreditMatch>[], suggested = <CreditMatch>[], unmatched = <CreditMatch>[];
  final open = credits.where((c) => c.remainingPaise > 0).toList()..sort((a, b) => a.date.compareTo(b.date));

  for (final cr in open) {
    // 1. UTR
    final u = cr.utr == null ? null : byUtr[cr.utr];
    if (u != null && !used.contains(u.key)) {
      used.add(u.key);
      if (u.amountPaise == cr.remainingPaise) {
        exact.add(CreditMatch(cr, MatchKind.exact, claim: u, reason: 'UTR ${cr.utr} and amount match'));
      } else {
        suggested.add(CreditMatch(cr, MatchKind.suggested, claim: u, reason: 'UTR matches, amount differs'));
      }
      continue;
    }
    // 2. Our reference
    final ref = parseFeeReference(cr.feeRef ?? cr.narration);
    if (ref != null) {
      final r = byRef[normalizeRef(ref.normalized)] ?? byRef[normalizeRef('SVR-${ref.code}-${ref.month.toString().padLeft(2, '0')}${(ref.year % 100).toString().padLeft(2, '0')}')];
      if (r != null && !used.contains(r.key)) {
        used.add(r.key);
        // Two students can share a 4-char code: never auto-verify on the reference alone then.
        final shared = (studentsByCode[ref.code]?.length ?? 1) > 1;
        if (r.amountPaise == cr.remainingPaise && !shared) {
          exact.add(CreditMatch(cr, MatchKind.exact, claim: r, reason: 'Reference ${ref.normalized} and amount match'));
        } else {
          suggested.add(CreditMatch(cr, MatchKind.suggested, claim: r, reason: 'Reference ${ref.normalized} matches, amount differs'));
        }
        continue;
      }
      final ids = studentsByCode[ref.code] ?? const [];
      if (ids.length == 1 && r == null) {
        final start = ymOf(ref.year, ref.month);
        suggested.add(CreditMatch(
          cr,
          MatchKind.suggested,
          reason: 'Reference ${ref.normalized}: paid by UPI but never submitted in the app',
          studentId: ids.single,
          months: [for (var i = 0; i < ref.count; i++) (month: ymMonth(start + i), year: ymYear(start + i))],
        ));
        continue;
      }
    }
    // 3. Same amount, close date, best name match
    final candidates = claims.where((c) => !used.contains(c.key) && c.amountPaise == cr.remainingPaise && _dayDiff(c.date, cr.date) <= 2).toList()
      ..sort((a, b) {
        final s = nameScore(cr.narration, b.names) - nameScore(cr.narration, a.names);
        return s != 0 ? s : _dayDiff(a.date, cr.date) - _dayDiff(b.date, cr.date);
      });
    if (candidates.isNotEmpty && (candidates.length == 1 || nameScore(cr.narration, candidates.first.names) > 0)) {
      final c = candidates.first;
      used.add(c.key);
      final named = nameScore(cr.narration, c.names) > 0;
      suggested.add(CreditMatch(cr, MatchKind.suggested, claim: c, reason: named ? 'Same amount, date and name' : 'Same amount within 2 days'));
      continue;
    }
    unmatched.add(CreditMatch(cr, MatchKind.unmatched, reason: candidates.length > 1 ? '${candidates.length} families paid this amount around this date' : 'No matching submission'));
  }
  return ReconcileResult(exact: exact, suggested: suggested, unmatched: unmatched, unclaimed: [for (final c in claims) if (!used.contains(c.key)) c]);
}

/// Splits [totalPaise] over [n] months (remainder on the last), for a credit that pays several months at once.
List<int> splitEvenly(int totalPaise, int n) {
  if (n <= 0) return const [];
  final each = totalPaise ~/ n;
  return [for (var i = 0; i < n; i++) i == n - 1 ? totalPaise - each * (n - 1) : each];
}
