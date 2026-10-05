/// Tuition finance maths (port of web `components/admin/finance/finance.ts`) plus the cockpit extras the web page
/// does not have yet: expected fees per fee month, overdue ageing and the reminder schedule. Pure Dart, no widgets,
/// so every function can run inside `runHeavy`. Amounts are PAISE ints; dates are IST `YYYY-MM-DD` strings.
library;

import 'package:intl/intl.dart';

import '../../../lib/date_utils.dart' show formatDateIST, formatRupees, getISTDateParts;
import '../../../lib/payment_status.dart';

typedef JsonRow = Map<String, dynamic>;

const expenseCategories = [
  'salary',
  'rent',
  'electricity',
  'internet',
  'stationery',
  'printing',
  'marketing',
  'maintenance',
  'software',
  'travel',
  'refreshments',
  'equipment',
  'tax',
  'misc',
];

const _categoryLabels = {
  'salary': 'Tutor salary',
  'rent': 'Rent',
  'electricity': 'Electricity',
  'internet': 'Internet & phone',
  'stationery': 'Stationery',
  'printing': 'Printing & xerox',
  'marketing': 'Marketing',
  'maintenance': 'Maintenance',
  'software': 'Software',
  'travel': 'Travel',
  'refreshments': 'Refreshments',
  'equipment': 'Equipment',
  'tax': 'Tax & fees',
  'misc': 'Miscellaneous',
  'admission_fee': 'Admission fee',
  'material_sale': 'Material sale',
  'exam_fee': 'Exam fee',
  'donation': 'Donation',
  'other': 'Other',
  'fee': 'Tuition fee',
};

String categoryLabel(String c) => _categoryLabels[c] ?? c;

String methodLabel(String? m) => switch (m) {
  'bank' => 'Bank transfer',
  'card' => 'Card',
  'other' => 'Other',
  _ => paymentMethodLabel(m),
};

/// Cash (and the legacy "offline" fee method) is cash in hand; everything else moved through a bank.
bool isCashMethod(String? m) => m == 'cash' || m == 'offline';

/// ₹1,250 / ₹1,250.50
String rupees(int paise) => formatRupees(paise, decimals: paise % 100 != 0);

// ---------------------------------------------------------------- dates & periods

class DateRange {
  final String start, end;
  const DateRange(this.start, this.end);
  @override
  bool operator ==(Object other) => other is DateRange && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
}

String _p2(int n) => n.toString().padLeft(2, '0');
String _ymd(DateTime d) => '${d.year}-${_p2(d.month)}-${_p2(d.day)}';
DateTime _day(String s) => DateTime.utc(int.parse(s.substring(0, 4)), int.parse(s.substring(5, 7)), int.parse(s.substring(8, 10)));
DateTime _utc(int y, int m, int d) => DateTime.utc(y, m, d); // m 1-based; overflow rolls over like JS Date.UTC

bool inRange(DateRange r, String d) => d.compareTo(r.start) >= 0 && d.compareTo(r.end) <= 0;
int rangeDays(DateRange r) => _day(r.end).difference(_day(r.start)).inDays + 1;
int dayDiff(String from, String to) => _day(to).difference(_day(from)).inDays;

/// Whole calendar months the range covers, or null for a partial range.
int? wholeMonths(DateRange r) {
  final s = _day(r.start), e = _day(r.end);
  if (s.day != 1 || e.add(const Duration(days: 1)).day != 1) return null;
  return e.year * 12 + e.month - (s.year * 12 + s.month) + 1;
}

DateRange monthRange(int y, int m) => DateRange(_ymd(_utc(y, m, 1)), _ymd(_utc(y, m + 1, 0)));

enum PeriodKind { thisMonth, lastMonth, thisQuarter, thisFy, custom }

const periodLabels = {
  PeriodKind.thisMonth: 'This month',
  PeriodKind.lastMonth: 'Last month',
  PeriodKind.thisQuarter: 'This quarter',
  PeriodKind.thisFy: 'This FY',
  PeriodKind.custom: 'Custom',
};

/// The range a period stands for on [today]. Indian financial year: 1 April – 31 March.
DateRange resolvePeriod(PeriodKind kind, String today, [DateRange? custom]) {
  final y = int.parse(today.substring(0, 4)), m = int.parse(today.substring(5, 7));
  switch (kind) {
    case PeriodKind.lastMonth:
      return monthRange(y, m - 1);
    case PeriodKind.thisQuarter:
      final qs = ((m - 1) ~/ 3) * 3 + 1;
      return DateRange(_ymd(_utc(y, qs, 1)), _ymd(_utc(y, qs + 3, 0)));
    case PeriodKind.thisFy:
      final fy = m >= 4 ? y : y - 1;
      return DateRange('$fy-04-01', '${fy + 1}-03-31');
    case PeriodKind.custom:
      if (custom != null && custom.start.isNotEmpty && custom.end.isNotEmpty) {
        return custom.start.compareTo(custom.end) <= 0 ? custom : DateRange(custom.end, custom.start);
      }
      return monthRange(y, m);
    case PeriodKind.thisMonth:
      return monthRange(y, m);
  }
}

/// "September 2026" / "Apr 2026 – Mar 2027" / "3 Sep 2026 – 18 Sep 2026".
String rangeLabel(DateRange r) {
  final n = wholeMonths(r);
  String f(String d, String p) => DateFormat(p).format(_day(d));
  if (n == 1) return f(r.start, 'MMMM y');
  if (n != null) return '${f(r.start, 'MMM y')} – ${f(r.end, 'MMM y')}';
  return '${f(r.start, 'd MMM y')} – ${f(r.end, 'd MMM y')}';
}

/// [start, end) UTC ISO timestamps covering every IST day of r, for timestamptz filters.
(String, String) istUtcBounds(DateRange r) {
  String at(DateTime d) => d.subtract(const Duration(minutes: 330)).toIso8601String();
  return (at(_day(r.start)), at(_day(r.end).add(const Duration(days: 1))));
}

/// Fee months (year, month) the range touches, oldest first.
List<(int, int)> monthsTouching(DateRange r) {
  final s = _day(r.start), e = _day(r.end);
  return [for (var i = s.year * 12 + s.month - 1; i <= e.year * 12 + e.month - 1; i++) (i ~/ 12, i % 12 + 1)];
}

/// The 6 fee months ending with [today]'s month, oldest first.
List<(int, int)> lastSixMonths(String today) {
  final i = int.parse(today.substring(0, 4)) * 12 + int.parse(today.substring(5, 7)) - 1;
  return [for (var k = i - 5; k <= i; k++) (k ~/ 12, k % 12 + 1)];
}

// ---------------------------------------------------------------- rows

String? _s(Object? v) => v is String && v.isNotEmpty ? v : null;
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

class FinanceEntry {
  final String kind; // 'expense' | 'income'
  final String id, category, title, date, method;
  final int amount;
  final String? paidTo, referenceNo, notes, createdAt;
  const FinanceEntry({
    required this.kind,
    required this.id,
    required this.category,
    required this.title,
    required this.amount,
    required this.date,
    required this.method,
    this.paidTo,
    this.referenceNo,
    this.notes,
    this.createdAt,
  });

  factory FinanceEntry.fromRow(String kind, JsonRow r) => FinanceEntry(
    kind: kind,
    id: '${r['id'] ?? ''}',
    category: _s(r['category']) ?? (kind == 'expense' ? 'misc' : 'other'),
    title: _s(r['title']) ?? '',
    amount: _int(r['amount']),
    date: formatDateIST(_s(r[kind == 'expense' ? 'expense_date' : 'income_date']) ?? _s(r['created_at'])),
    method: _s(r['payment_method']) ?? 'cash',
    paidTo: _s(r['paid_to']),
    referenceNo: _s(r['reference_no']),
    notes: _s(r['notes']),
    createdAt: _s(r['created_at']),
  );
}

const expenseColumns = 'id, category, title, amount, expense_date, payment_method, paid_to, reference_no, notes, created_at';
const incomeColumns = 'id, category, title, amount, income_date, payment_method, notes, created_at';

/// A paid tuition fee dated the IST day the money came in (paid_at, else created_at).
class FeeIncome {
  final String id, studentId, method, date, at;
  final int amount;
  const FeeIncome({required this.id, required this.studentId, required this.amount, required this.method, required this.date, required this.at});
}

/// Null for anything that is not money received (pending / failed / refunded, or a ₹0 waiver).
FeeIncome? feeFromPayment(JsonRow p) {
  if (!isPaidLikePaymentStatus(p['status'])) return null;
  final amount = _int(p['amount']);
  final at = _s(p['paid_at']) ?? _s(p['created_at']);
  if (amount <= 0 || at == null) return null;
  return FeeIncome(
    id: '${p['id'] ?? ''}',
    studentId: '${p['student_id'] ?? ''}',
    amount: amount,
    method: _s(p['payment_method']) ?? 'upi',
    date: formatDateIST(at),
    at: at,
  );
}

// ---------------------------------------------------------------- aggregation

class FinanceSummary {
  int feeIncome = 0, otherIncome = 0, expenses = 0, cashIn = 0, onlineIn = 0, cashOut = 0, onlineOut = 0, feeCount = 0, otherCount = 0, expenseCount = 0;
  final byCategory = <String, int>{};
}

FinanceSummary summarizeFinance(List<FeeIncome> fees, List<FinanceEntry> entries, DateRange r) {
  final out = FinanceSummary();
  for (final f in fees) {
    if (!inRange(r, f.date)) continue;
    out.feeIncome += f.amount;
    out.feeCount++;
    if (isCashMethod(f.method)) {
      out.cashIn += f.amount;
    } else {
      out.onlineIn += f.amount;
    }
  }
  for (final e in entries) {
    if (!inRange(r, e.date)) continue;
    final cash = isCashMethod(e.method);
    if (e.kind == 'expense') {
      out.expenses += e.amount;
      out.expenseCount++;
      out.byCategory[e.category] = (out.byCategory[e.category] ?? 0) + e.amount;
      if (cash) {
        out.cashOut += e.amount;
      } else {
        out.onlineOut += e.amount;
      }
    } else {
      out.otherIncome += e.amount;
      out.otherCount++;
      if (cash) {
        out.cashIn += e.amount;
      } else {
        out.onlineIn += e.amount;
      }
    }
  }
  return out;
}

typedef BudgetLine = ({String category, int spent, int? budget});

/// Spend vs budget per category (any with spend or a budget), biggest spend first. Budgets scale to the period.
List<BudgetLine> budgetLines(Map<String, int> byCategory, Map<String, int> limits, DateRange r) {
  // ponytail: partial ranges use a flat 30-day month (same as the web).
  final factor = wholeMonths(r) ?? rangeDays(r) / 30;
  final cats = {...byCategory.keys, ...limits.keys};
  return [for (final c in cats) (category: c, spent: byCategory[c] ?? 0, budget: limits[c] == null ? null : (limits[c]! * factor).round())]
    ..sort((a, b) => b.spent != a.spent ? b.spent - a.spent : (b.budget ?? 0) - (a.budget ?? 0));
}

/// One cashbook line: a fee, an other-income row or an expense.
class FinanceTxn {
  final String id, type, category, title, date, method;
  final int amount;
  final FinanceEntry? entry;
  const FinanceTxn({
    required this.id,
    required this.type,
    required this.category,
    required this.title,
    required this.amount,
    required this.date,
    required this.method,
    this.entry,
  });
  bool get isIn => type != 'expense';
}

FinanceTxn txnOf(FinanceEntry e) =>
    FinanceTxn(id: '${e.kind}-${e.id}', type: e.kind, category: e.category, title: e.title, amount: e.amount, date: e.date, method: e.method, entry: e);

/// Fees + other income + expenses inside r, newest first.
List<FinanceTxn> mergedLedger(List<FeeIncome> fees, List<FinanceEntry> entries, DateRange r, Map<String, String> names) {
  final out = <(FinanceTxn, String)>[
    for (final f in fees)
      if (inRange(r, f.date))
        (
          FinanceTxn(id: 'fee-${f.id}', type: 'fee', category: 'fee', title: names[f.studentId] ?? 'Student', amount: f.amount, date: f.date, method: f.method),
          f.at,
        ),
    for (final e in entries)
      if (inRange(r, e.date)) (txnOf(e), e.createdAt ?? ''),
  ]..sort((a, b) => a.$1.date != b.$1.date ? b.$1.date.compareTo(a.$1.date) : b.$2.compareTo(a.$2));
  return [for (final t in out) t.$1];
}

// ---------------------------------------------------------------- cockpit extras (Flutter only)

const defaultMonthlyFeePaise = 100000; // computeStudentDues' default when a student has never paid

typedef FeeMonth = ({int year, int month, int expected, int collected});

bool _exempt(JsonRow p) => _s(p['waived_at']) != null || _int(p['amount']) == 0;

/// Expected vs collected per fee month. Expected = every active student who had joined by that month (and was not
/// waived for it) × their monthly fee, where the fee is their latest non-zero paid amount else ₹1,000 — the same rule
/// as `computeStudentDues`. Collected = paid rows for that fee month. [paid] = paid payment rows
/// (student_id, amount, month, year, waived_at, created_at); [students] = active students (id, created_at).
/// ponytail: the fee comes from the paid rows in the fetched window only; a student whose last payment is older
/// falls back to ₹1,000. Widen the window (or add a fee column) if that ever matters.
List<FeeMonth> feeMonths(List<(int, int)> months, List<JsonRow> students, List<JsonRow> paid) {
  final fee = <String, (String, int)>{}; // student → (created_at, amount) of the latest paid row
  final waived = <String>{};
  final collected = <int, int>{};
  for (final p in paid) {
    final sid = '${p['student_id']}';
    final y = _int(p['year']), m = _int(p['month']);
    if (_exempt(p)) {
      waived.add('$sid|$y|$m');
      continue;
    }
    collected[y * 12 + m] = (collected[y * 12 + m] ?? 0) + _int(p['amount']);
    final at = _s(p['created_at']) ?? '';
    final cur = fee[sid];
    if (cur == null || at.compareTo(cur.$1) > 0) fee[sid] = (at, _int(p['amount']));
  }
  final joined = [
    for (final s in students)
      () {
        final created = _s(s['created_at']);
        final d = created == null ? null : getISTDateParts(created);
        return (id: '${s['id']}', key: d == null ? 0 : d.year * 12 + d.month);
      }(),
  ];
  return [
    for (final (y, m) in months)
      (
        year: y,
        month: m,
        expected: joined.fold<int>(
          0,
          (sum, s) => s.key <= y * 12 + m && !waived.contains('${s.id}|$y|$m') ? sum + (fee[s.id]?.$2 ?? defaultMonthlyFeePaise) : sum,
        ),
        collected: collected[y * 12 + m] ?? 0,
      ),
  ];
}

/// Overdue ageing buckets: days past due, inclusive.
const ageBuckets = [(label: '0–30 days', min: 1, max: 30), (label: '31–60 days', min: 31, max: 60), (label: '60+ days', min: 61, max: 1 << 30)];

/// Due date of a payment row: `due_date`, else the 10th of its fee month (same default as the reminder jobs).
String? dueDateOf(JsonRow p) {
  final due = _s(p['due_date']);
  if (due != null && due.length >= 10) return due.substring(0, 10);
  final y = _int(p['year']), m = _int(p['month']);
  return y > 0 && m > 0 ? '$y-${_p2(m)}-10' : null;
}

/// Bucket index (into [ageBuckets]) of a pending row on [today], or null when it is not pending / not yet overdue.
int? ageBucketOf(JsonRow p, String today) {
  if (!isPendingPaymentStatus(p['status'])) return null;
  final due = dueDateOf(p);
  if (due == null) return null;
  final days = dayDiff(due, today);
  if (days < 1) return null;
  return days <= 30
      ? 0
      : days <= 60
      ? 1
      : 2;
}

typedef OverdueStudent = ({String studentId, int amount, int payments, int maxDays});

class AgeBucket {
  final String label;
  int count = 0, amount = 0;
  final List<OverdueStudent> students;
  AgeBucket(this.label, this.students);
}

/// Pending payments past due, grouped into [ageBuckets]; each student lands in the bucket of their oldest overdue
/// payment (the one dunning escalates on), with every overdue amount of theirs summed there. Biggest debt first.
List<AgeBucket> ageOverdue(Iterable<JsonRow> rows, String today) {
  final perStudent = <String, ({int amount, int payments, int maxDays})>{};
  final buckets = [for (final b in ageBuckets) AgeBucket(b.label, [])];
  for (final p in rows) {
    final b = ageBucketOf(p, today);
    if (b == null) continue;
    final amount = _int(p['amount']);
    buckets[b].count++;
    buckets[b].amount += amount;
    final sid = '${p['student_id']}';
    final days = dayDiff(dueDateOf(p)!, today);
    final cur = perStudent[sid];
    perStudent[sid] = (
      amount: (cur?.amount ?? 0) + amount,
      payments: (cur?.payments ?? 0) + 1,
      maxDays: cur == null || days > cur.maxDays ? days : cur.maxDays,
    );
  }
  for (final e in perStudent.entries) {
    final v = e.value;
    buckets[v.maxDays <= 30
            ? 0
            : v.maxDays <= 60
            ? 1
            : 2]
        .students
        .add((studentId: e.key, amount: v.amount, payments: v.payments, maxDays: v.maxDays));
  }
  for (final b in buckets) {
    b.students.sort((a, b) => b.amount - a.amount);
  }
  return buckets;
}

// ---------------------------------------------------------------- reminder schedule (vercel.json crons)

/// Next automatic runs in IST: fee dunning daily 09:00 (engagement cron "30 3 * * *"); reminder emails 08:30 on the
/// 10th (payment-reminders cron "0 3 10-12 * *", the 11th/12th only resume what the 10th left).
({DateTime dunning, DateTime emails}) nextReminderRuns(DateTime now, {String? dunningLastRunDate}) {
  final ist = now.toUtc().add(const Duration(hours: 5, minutes: 30));
  final todayStr = _ymd(ist);
  final beforeNine = ist.hour < 9;
  final dunningToday = beforeNine && dunningLastRunDate != todayStr;
  final dunningDay = dunningToday ? DateTime.utc(ist.year, ist.month, ist.day) : DateTime.utc(ist.year, ist.month, ist.day + 1);
  final emailsThisMonth = ist.day < 10 || (ist.day == 10 && (ist.hour < 8 || (ist.hour == 8 && ist.minute < 30)));
  final emailDay = emailsThisMonth ? DateTime.utc(ist.year, ist.month, 10) : DateTime.utc(ist.year, ist.month + 1, 10);
  return (dunning: dunningDay.add(const Duration(hours: 9)), emails: emailDay.add(const Duration(hours: 8, minutes: 30)));
}

// ---------------------------------------------------------------- input & export

/// "1,250.50" / "₹ 800" → paise; null when not a plain rupee amount with at most 2 decimals.
int? parseRupeesToPaise(String text) {
  final t = text.replaceAll(RegExp(r'[₹,\s]'), '');
  if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(t)) return null;
  final parts = t.split('.');
  return int.parse(parts[0]) * 100 + (parts.length > 1 ? int.parse(parts[1].padRight(2, '0')) : 0);
}

String paiseToInput(int paise) => paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');

const maxEntryPaise = 1000000000;

String _rs(int paise) => (paise / 100).toStringAsFixed(paise % 100 == 0 ? 0 : 2);

/// One CSV cell, safe to open in Excel / Google Sheets: text starting with = + - @ (or a tab / CR) is prefixed with
/// an apostrophe so a student name or expense title can never run as a formula (CSV injection). Plain numbers,
/// including negative amounts, stay numbers.
String safeCsvCell(String v) {
  final s = RegExp(r'^[=+\-@\t\r]').hasMatch(v) && !RegExp(r'^-?\d+(\.\d+)?$').hasMatch(v) ? "'$v" : v;
  return RegExp(r'[",\n\r]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
}

/// Rows → CSV text with [safeCsvCell] escaping.
String csvTable(List<List<String>> rows) => rows.map((r) => r.map(safeCsvCell).join(',')).join('\n');
String _csv(List<List<String>> rows) => csvTable(rows);

/// Profit & loss for r followed by the cashbook (money in / out per line), as one CSV (web `financeCsv`).
String financeCsv(DateRange r, List<FeeIncome> fees, List<FinanceEntry> entries, Map<String, String> names, Map<String, int> budgets) {
  final sm = summarizeFinance(fees, entries, r);
  final total = sm.feeIncome + sm.otherIncome;
  final net = total - sm.expenses;
  final pnl = _csv([
    ['Profit & Loss', rangeLabel(r), 'Budget'],
    ['Tuition fee income', _rs(sm.feeIncome), ''],
    ['Other income', _rs(sm.otherIncome), ''],
    ['Total income', _rs(total), ''],
    ['Expenses', _rs(sm.expenses), ''],
    ['Net profit', _rs(net), ''],
    ['Margin %', total > 0 ? (net * 100 / total).toStringAsFixed(1) : '', ''],
    ['Cash received', _rs(sm.cashIn), ''],
    ['Online received', _rs(sm.onlineIn), ''],
    ['Cash paid out', _rs(sm.cashOut), ''],
    ['Online paid out', _rs(sm.onlineOut), ''],
    [],
    ['Expenses by category', '', ''],
    for (final l in budgetLines(sm.byCategory, budgets, r)) [categoryLabel(l.category), _rs(l.spent), l.budget == null ? '' : _rs(l.budget!)],
  ]);
  final ledger = _csv([
    ['Date', 'Type', 'Category', 'Description', 'Method', 'In (Rs)', 'Out (Rs)', 'Paid to', 'Reference', 'Notes'],
    for (final t in mergedLedger(fees, entries, r, names).reversed)
      [
        t.date,
        t.type == 'fee'
            ? 'Fee'
            : t.type == 'income'
            ? 'Other income'
            : 'Expense',
        categoryLabel(t.category),
        t.title,
        methodLabel(t.method),
        t.isIn ? _rs(t.amount) : '',
        t.isIn ? '' : _rs(t.amount),
        t.entry?.paidTo ?? '',
        t.entry?.referenceNo ?? '',
        t.entry?.notes ?? '',
      ],
  ]);
  return '$pnl\n\n$ledger';
}
