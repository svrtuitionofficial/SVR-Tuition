/// Tuition finance: fee income (paid `payments`) + other income vs expenses. Pure calculations only — the
/// admin Finance screens fetch rows and hand them here. Amounts are PAISE ints; dates are IST YYYY-MM-DD.
library;

import 'dart:math';

import '../models/json_helpers.dart';
import 'date_utils.dart' show formatDateIST, formatDisplayDate, monthNames;
import 'payment_status.dart' show isPaidLikePaymentStatus, paymentMethodLabel;
import 'share.dart' show toCsv;

// ---------------------------------------------------------------- categories & methods

const expenseCategories = ['salary', 'rent', 'electricity', 'internet', 'stationery', 'printing', 'marketing', 'maintenance', 'software', 'travel', 'refreshments', 'equipment', 'tax', 'misc'];

const incomeCategories = ['admission_fee', 'material_sale', 'exam_fee', 'donation', 'other'];

const financeMethods = ['cash', 'upi', 'bank', 'card', 'other'];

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

String financeCategoryLabel(String category) => _categoryLabels[category] ?? category;

/// Expense / other-income methods, falling back to the fee labels (GPay, Offline, ...) for payments rows.
String financeMethodLabel(String? method) => switch (method) {
      'bank' => 'Bank transfer',
      'card' => 'Card',
      'other' => 'Other',
      _ => paymentMethodLabel(method),
    };

/// Cash (and the legacy "offline" fee method) is cash in hand; every other method moved through a bank.
bool isCashMethod(String? method) => method == 'cash' || method == 'offline';

// ---------------------------------------------------------------- dates & periods

String _p2(int n) => n.toString().padLeft(2, '0');
String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${_p2(d.month)}-${_p2(d.day)}';
DateTime _day(String ymd) => DateTime.utc(int.parse(ymd.substring(0, 4)), int.parse(ymd.substring(5, 7)), int.parse(ymd.substring(8, 10)));

/// Inclusive calendar range of IST dates (YYYY-MM-DD compare lexically).
class DateRange {
  final String start, end;
  const DateRange(this.start, this.end);

  bool contains(String ymd) => ymd.compareTo(start) >= 0 && ymd.compareTo(end) <= 0;
  int get days => _day(end).difference(_day(start)).inDays + 1;
  String get key => '${start}_$end';

  /// Number of whole calendar months (1st through last day) this range covers, or null for a partial range.
  int? get wholeMonths {
    final s = _day(start), e = _day(end);
    if (s.day != 1 || _day(end).add(const Duration(days: 1)).day != 1) return null;
    return (e.year * 12 + e.month) - (s.year * 12 + s.month) + 1;
  }

  factory DateRange.fromJson(Map<String, dynamic> j) => DateRange(j['start'] as String, j['end'] as String);
  Map<String, dynamic> toJson() => {'start': start, 'end': end};

  @override
  bool operator ==(Object other) => other is DateRange && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
  @override
  String toString() => 'DateRange($start, $end)';
}

DateRange monthRange(int year, int month) => DateRange(_ymd(DateTime.utc(year, month, 1)), _ymd(DateTime.utc(year, month + 1, 0)));

DateRange monthRangeOf(String ymd) => monthRange(int.parse(ymd.substring(0, 4)), int.parse(ymd.substring(5, 7)));

enum PeriodKind { thisMonth, lastMonth, thisQuarter, thisFy, custom }

const periodLabels = {
  PeriodKind.thisMonth: 'This month',
  PeriodKind.lastMonth: 'Last month',
  PeriodKind.thisQuarter: 'This quarter',
  PeriodKind.thisFy: 'This FY',
  PeriodKind.custom: 'Custom',
};

/// The range a period chip stands for on [today]. Indian financial year: 1 April – 31 March.
DateRange resolvePeriod(PeriodKind kind, String today, [DateRange? custom]) {
  final y = int.parse(today.substring(0, 4)), m = int.parse(today.substring(5, 7));
  switch (kind) {
    case PeriodKind.thisMonth:
      return monthRange(y, m);
    case PeriodKind.lastMonth:
      return monthRange(y, m - 1);
    case PeriodKind.thisQuarter:
      final qs = ((m - 1) ~/ 3) * 3 + 1;
      return DateRange(_ymd(DateTime.utc(y, qs, 1)), _ymd(DateTime.utc(y, qs + 3, 0)));
    case PeriodKind.thisFy:
      final fy = m >= 4 ? y : y - 1;
      return DateRange('$fy-04-01', '${fy + 1}-03-31');
    case PeriodKind.custom:
      if (custom == null) return monthRange(y, m);
      return custom.start.compareTo(custom.end) <= 0 ? custom : DateRange(custom.end, custom.start);
  }
}

/// The comparison period: the same number of whole months before (month → previous month, quarter →
/// previous quarter, FY → previous FY), or the same number of days before a partial range.
DateRange previousRange(DateRange r) {
  final s = _day(r.start);
  final months = r.wholeMonths;
  if (months != null) return DateRange(_ymd(DateTime.utc(s.year, s.month - months, 1)), _ymd(DateTime.utc(s.year, s.month, 0)));
  final end = s.subtract(const Duration(days: 1));
  return DateRange(_ymd(end.subtract(Duration(days: r.days - 1))), _ymd(end));
}

/// "vs last month" / "vs last quarter" / "vs last FY" / "vs previous 10 days".
String comparisonLabel(DateRange r) => switch (r.wholeMonths) {
      1 => 'vs last month',
      3 => 'vs last quarter',
      12 => 'vs last year',
      final int n => 'vs previous $n months',
      null => 'vs previous ${r.days} days',
    };

/// "September 2026" / "Apr 2026 – Mar 2027" / "3 Sep 2026 – 18 Sep 2026".
String rangeLabel(DateRange r) {
  final months = r.wholeMonths;
  if (months == 1) return formatDisplayDate(r.start, 'MMMM y');
  if (months != null) return '${formatDisplayDate(r.start, 'MMM y')} – ${formatDisplayDate(r.end, 'MMM y')}';
  return '${formatDisplayDate(r.start, 'd MMM y')} – ${formatDisplayDate(r.end, 'd MMM y')}';
}

/// The 12 chart months end at the period's last month, or the current month when the period runs past today.
DateRange chartWindow(DateRange r, String today, {int months = 12}) {
  final endYmd = r.end.compareTo(today) <= 0 ? r.end : today;
  final e = _day(endYmd);
  return DateRange(_ymd(DateTime.utc(e.year, e.month - months + 1, 1)), monthRangeOf(endYmd).end);
}

/// Everything the overview needs in one fetch: the period, its comparison period and the chart months.
DateRange fetchWindow(DateRange r, String today) {
  final prev = previousRange(r), chart = chartWindow(r, today);
  final start = [r.start, prev.start, chart.start].reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
  final end = r.end.compareTo(chart.end) >= 0 ? r.end : chart.end;
  return DateRange(start, end);
}

/// Midnight IST at the start of [ymd] as a UTC ISO string (a `+05:30` offset would need URL escaping).
String istDayStartUtcIso(String ymd) => _day(ymd).subtract(const Duration(hours: 5, minutes: 30)).toIso8601String();

/// `[start, end)` timestamps covering every IST day of [r], for `timestamptz` filters.
(String, String) istUtcBounds(DateRange r) => (istDayStartUtcIso(r.start), istDayStartUtcIso(_ymd(_day(r.end).add(const Duration(days: 1)))));

/// PostgREST ≥ 12 answers a missing table with PGRST205; older servers pass Postgres' 42P01 through.
bool isMissingTableError(String? code, String message) =>
    code == '42P01' || code == 'PGRST205' || message.contains('Could not find the table') || (message.contains('relation') && message.contains('does not exist'));

// ---------------------------------------------------------------- rows

enum EntryKind { expense, income }

extension EntryKindX on EntryKind {
  String get table => this == EntryKind.expense ? 'expenses' : 'other_income';
  String get dateColumn => this == EntryKind.expense ? 'expense_date' : 'income_date';
  List<String> get categories => this == EntryKind.expense ? expenseCategories : incomeCategories;
  String get columns => this == EntryKind.expense
      ? 'id, category, title, amount, expense_date, payment_method, paid_to, tutor_id, batch_id, reference_no, notes, receipt_url, is_recurring, created_at'
      : 'id, category, title, amount, income_date, payment_method, notes, created_at';
}

/// One `expenses` or `other_income` row.
class FinanceEntry {
  final EntryKind kind;
  final String id;
  final String category;
  final String title;
  final int amount;
  final String date;
  final String method;
  final String? paidTo;
  final String? tutorId;
  final String? batchId;
  final String? referenceNo;
  final String? notes;
  final String? receiptUrl;
  final bool isRecurring;
  final String? createdAt;

  const FinanceEntry({
    required this.kind,
    this.id = '',
    required this.category,
    required this.title,
    required this.amount,
    required this.date,
    this.method = 'cash',
    this.paidTo,
    this.tutorId,
    this.batchId,
    this.referenceNo,
    this.notes,
    this.receiptUrl,
    this.isRecurring = false,
    this.createdAt,
  });

  bool get isExpense => kind == EntryKind.expense;

  factory FinanceEntry.fromJson(EntryKind kind, Map<String, dynamic> j) => FinanceEntry(
        kind: kind,
        id: (j['id'] ?? '').toString(),
        category: (j['category'] as String?) ?? (kind == EntryKind.expense ? 'misc' : 'other'),
        title: (j['title'] as String?) ?? '',
        amount: asInt(j['amount']) ?? 0,
        date: formatDateIST(j[kind.dateColumn] ?? j['created_at']),
        method: (j['payment_method'] as String?) ?? 'cash',
        paidTo: j['paid_to'] as String?,
        tutorId: j['tutor_id'] as String?,
        batchId: j['batch_id'] as String?,
        referenceNo: j['reference_no'] as String?,
        notes: j['notes'] as String?,
        receiptUrl: j['receipt_url'] as String?,
        isRecurring: j['is_recurring'] == true,
        createdAt: j['created_at'] as String?,
      );

  /// Columns written on insert / update (id, created_by and timestamps come from the database).
  Map<String, dynamic> toRow() => {
        'category': category,
        'title': title.trim(),
        'amount': amount,
        kind.dateColumn: date,
        'payment_method': method,
        'notes': _blankToNull(notes),
        if (isExpense) ...{
          'paid_to': _blankToNull(paidTo),
          'tutor_id': tutorId,
          'batch_id': batchId,
          'reference_no': _blankToNull(referenceNo),
          'receipt_url': _blankToNull(receiptUrl),
          'is_recurring': isRecurring,
        },
      };

  Map<String, dynamic> toJson() => {'id': id, ...toRow(), 'created_at': createdAt};
}

String? _blankToNull(String? s) => s == null || s.trim().isEmpty ? null : s.trim();

/// A paid tuition fee, dated the IST day the money came in (`paid_at`, else when it was recorded).
class FeeIncome {
  final String id;
  final String studentId;
  final int amount;
  final String method;
  final String date;
  final String at;
  const FeeIncome({required this.id, required this.studentId, required this.amount, required this.method, required this.date, required this.at});

  /// Null for anything that is not money received (pending / failed / refunded, or a ₹0 waiver).
  static FeeIncome? fromPayment(Map<String, dynamic> p) {
    if (!isPaidLikePaymentStatus(p['status'])) return null;
    final amount = asInt(p['amount']) ?? 0;
    final at = (p['paid_at'] ?? p['created_at']) as String?;
    if (amount <= 0 || at == null || at.isEmpty) return null;
    final method = p['payment_method'] as String?;
    return FeeIncome(id: (p['id'] ?? '').toString(), studentId: (p['student_id'] ?? '').toString(), amount: amount, method: method == null || method.isEmpty ? 'upi' : method, date: formatDateIST(at), at: at);
  }

  factory FeeIncome.fromJson(Map<String, dynamic> j) =>
      FeeIncome(id: j['id'] as String, studentId: j['studentId'] as String, amount: asInt(j['amount']) ?? 0, method: j['method'] as String, date: j['date'] as String, at: j['at'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'studentId': studentId, 'amount': amount, 'method': method, 'date': date, 'at': at};
}

// ---------------------------------------------------------------- aggregation

class FinanceSummary {
  final int feeIncome, otherIncome, expenses;
  final int cashIn, onlineIn, cashOut, onlineOut;
  final int feeCount, otherCount, expenseCount;
  final Map<String, int> expenseByCategory;
  const FinanceSummary({
    this.feeIncome = 0,
    this.otherIncome = 0,
    this.expenses = 0,
    this.cashIn = 0,
    this.onlineIn = 0,
    this.cashOut = 0,
    this.onlineOut = 0,
    this.feeCount = 0,
    this.otherCount = 0,
    this.expenseCount = 0,
    this.expenseByCategory = const {},
  });

  int get totalIncome => feeIncome + otherIncome;
  int get net => totalIncome - expenses;
  int get netCash => cashIn - cashOut;
  int get netOnline => onlineIn - onlineOut;

  /// Net profit as a % of income; null when nothing came in.
  double? get margin => totalIncome > 0 ? net * 100 / totalIncome : null;
}

FinanceSummary summarizeFinance(Iterable<FeeIncome> fees, Iterable<FinanceEntry> entries, DateRange r) {
  var fee = 0, other = 0, out = 0, cashIn = 0, onlineIn = 0, cashOut = 0, onlineOut = 0, feeN = 0, otherN = 0, outN = 0;
  final byCat = <String, int>{};
  for (final f in fees) {
    if (!r.contains(f.date)) continue;
    fee += f.amount;
    feeN++;
    if (isCashMethod(f.method)) {
      cashIn += f.amount;
    } else {
      onlineIn += f.amount;
    }
  }
  for (final e in entries) {
    if (!r.contains(e.date)) continue;
    final cash = isCashMethod(e.method);
    if (e.isExpense) {
      out += e.amount;
      outN++;
      byCat[e.category] = (byCat[e.category] ?? 0) + e.amount;
      if (cash) {
        cashOut += e.amount;
      } else {
        onlineOut += e.amount;
      }
    } else {
      other += e.amount;
      otherN++;
      if (cash) {
        cashIn += e.amount;
      } else {
        onlineIn += e.amount;
      }
    }
  }
  return FinanceSummary(
    feeIncome: fee,
    otherIncome: other,
    expenses: out,
    cashIn: cashIn,
    onlineIn: onlineIn,
    cashOut: cashOut,
    onlineOut: onlineOut,
    feeCount: feeN,
    otherCount: otherN,
    expenseCount: outN,
    expenseByCategory: byCat,
  );
}

/// % change from [previous] to [current]; null when there is nothing to compare against.
double? pctChange(int current, int previous) => previous == 0 ? null : (current - previous) * 100 / previous.abs();

/// "+12%" / "−8%"; null when [pct] is null.
String? changeLabel(double? pct) => pct == null ? null : '${pct >= 0 ? '+' : '−'}${pct.abs().round()}%';

class MonthBucket {
  final int year, month, income, expense;
  const MonthBucket(this.year, this.month, this.income, this.expense);
  int get net => income - expense;
  String get label => monthNames[month - 1].substring(0, 3);
}

/// [count] calendar months ending with the month of [endYmd], oldest first.
List<MonthBucket> monthBuckets(Iterable<FeeIncome> fees, Iterable<FinanceEntry> entries, String endYmd, {int count = 12}) {
  final e = _day(endYmd);
  final keys = [for (var i = count - 1; i >= 0; i--) DateTime.utc(e.year, e.month - i, 1)];
  final index = {for (var i = 0; i < keys.length; i++) _ymd(keys[i]).substring(0, 7): i};
  final income = List.filled(count, 0), expense = List.filled(count, 0);
  for (final f in fees) {
    final i = index[f.date.substring(0, 7)];
    if (i != null) income[i] += f.amount;
  }
  for (final x in entries) {
    final i = index[x.date.substring(0, 7)];
    if (i == null) continue;
    if (x.isExpense) {
      expense[i] += x.amount;
    } else {
      income[i] += x.amount;
    }
  }
  return [for (var i = 0; i < count; i++) MonthBucket(keys[i].year, keys[i].month, income[i], expense[i])];
}

class BudgetLine {
  final String category;
  final int spent;
  /// The monthly limit scaled to the period; null when no budget is set.
  final int? budget;
  const BudgetLine(this.category, this.spent, this.budget);
  double? get used => budget == null || budget == 0 ? null : spent / budget!;
  bool get over => budget != null && spent > budget!;
}

/// How many monthly budgets a range is worth: whole months count exactly, partial ranges pro rata.
// ponytail: partial ranges use a flat 30-day month; exact per-month day counts only if admins budget by week.
double budgetFactor(DateRange r) => r.wholeMonths?.toDouble() ?? r.days / 30;

/// Spend vs budget per category (every category with spend or a budget), biggest spend first.
List<BudgetLine> budgetLines(Map<String, int> spentByCategory, Map<String, int> monthlyLimits, DateRange r) {
  final f = budgetFactor(r);
  final cats = {...spentByCategory.keys, ...monthlyLimits.keys};
  final lines = [
    for (final c in cats) BudgetLine(c, spentByCategory[c] ?? 0, monthlyLimits[c] == null ? null : (monthlyLimits[c]! * f).round()),
  ];
  lines.sort((a, b) => b.spent != a.spent ? b.spent.compareTo(a.spent) : (b.budget ?? 0).compareTo(a.budget ?? 0));
  return lines;
}

List<FinanceEntry> topExpenses(Iterable<FinanceEntry> entries, DateRange r, [int n = 5]) {
  final list = entries.where((e) => e.isExpense && r.contains(e.date)).toList()..sort((a, b) => b.amount.compareTo(a.amount));
  return list.take(n).toList();
}

/// One line of the merged cashbook: a fee, an other-income row or an expense.
class FinanceTxn {
  final String id;
  /// 'fee' | 'income' | 'expense'
  final String type;
  final String category;
  final String title;
  final int amount;
  final String date;
  final String method;
  final FinanceEntry? entry;
  const FinanceTxn({required this.id, required this.type, required this.category, required this.title, required this.amount, required this.date, required this.method, this.entry});

  factory FinanceTxn.of(FinanceEntry e) =>
      FinanceTxn(id: '${e.kind.name}-${e.id}', type: e.isExpense ? 'expense' : 'income', category: e.category, title: e.title, amount: e.amount, date: e.date, method: e.method, entry: e);

  bool get isIn => type != 'expense';
}

/// Fees + other income + expenses inside [r], newest first. [names] maps student id → name.
List<FinanceTxn> mergedLedger(Iterable<FeeIncome> fees, Iterable<FinanceEntry> entries, DateRange r, Map<String, String> names) {
  final out = <(FinanceTxn, String)>[
    for (final f in fees)
      if (r.contains(f.date)) (FinanceTxn(id: 'fee-${f.id}', type: 'fee', category: 'fee', title: names[f.studentId] ?? 'Student', amount: f.amount, date: f.date, method: f.method), f.at),
    for (final e in entries)
      if (r.contains(e.date)) (FinanceTxn.of(e), e.createdAt ?? ''),
  ];
  out.sort((a, b) => b.$1.date != a.$1.date ? b.$1.date.compareTo(a.$1.date) : b.$2.compareTo(a.$2));
  return [for (final t in out) t.$1];
}

// ---------------------------------------------------------------- recurring

String _recurringKey(FinanceEntry e) => '${e.category}|${e.title.trim().toLowerCase()}';

/// Last month's recurring expenses that are not yet in this month, re-dated to the same day this month
/// (clamped to the month's last day and to [today], so nothing is future-dated). [expenses] must cover last
/// month and this month.
List<FinanceEntry> recurringCopies(Iterable<FinanceEntry> expenses, String today) {
  final thisMonth = monthRangeOf(today);
  final lastMonth = previousRange(thisMonth);
  final present = {for (final e in expenses) if (e.isExpense && thisMonth.contains(e.date)) _recurringKey(e)};
  final lastDay = int.parse(thisMonth.end.substring(8));
  final out = <FinanceEntry>[];
  for (final e in expenses) {
    if (!e.isExpense || !e.isRecurring || !lastMonth.contains(e.date)) continue;
    if (!present.add(_recurringKey(e))) continue;
    final day = min(int.parse(e.date.substring(8)), lastDay);
    final date = '${thisMonth.start.substring(0, 8)}${_p2(day)}';
    // A new payment: last month's receipt and reference number do not carry over.
    out.add(FinanceEntry(
      kind: e.kind,
      category: e.category,
      title: e.title,
      amount: e.amount,
      date: date.compareTo(today) > 0 ? today : date,
      method: e.method,
      paidTo: e.paidTo,
      tutorId: e.tutorId,
      batchId: e.batchId,
      notes: e.notes,
      isRecurring: true,
    ));
  }
  return out;
}

// ---------------------------------------------------------------- input

/// "1,250.50" / "₹ 800" → paise; null when not a plain rupee amount with at most 2 decimals.
int? parseRupeesToPaise(String text) {
  final t = text.replaceAll(RegExp(r'[₹,\s]'), '');
  if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(t)) return null;
  final parts = t.split('.');
  return int.parse(parts[0]) * 100 + (parts.length > 1 ? int.parse(parts[1].padRight(2, '0')) : 0);
}

/// Paise → the text an amount field shows ("1250", "1250.5").
String paiseToInput(int paise) => paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2).replaceAll(RegExp(r'0$'), '');

/// ₹1 crore: comfortably inside the int4 paise column (₹2.1 crore max).
const maxEntryPaise = 1000000000;

/// Field → message for the add/edit sheet; empty when valid.
Map<String, String> validateFinanceEntry({required EntryKind kind, required String category, required String title, required String amount, required String date, required String today}) {
  final errors = <String, String>{};
  if (!kind.categories.contains(category)) errors['category'] = 'Pick a category';
  final t = title.trim();
  if (t.isEmpty) {
    errors['title'] = 'Enter a title';
  } else if (t.length > 120) {
    errors['title'] = 'Keep the title under 120 characters';
  }
  final paise = parseRupeesToPaise(amount);
  if (paise == null || paise <= 0) {
    errors['amount'] = 'Enter a valid amount';
  } else if (paise > maxEntryPaise) {
    errors['amount'] = 'Amount cannot exceed ₹1,00,00,000';
  }
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
    errors['date'] = 'Pick a date';
  } else if (date.compareTo(today) > 0) {
    errors['date'] = 'Date cannot be in the future';
  }
  return errors;
}

// ---------------------------------------------------------------- formatting & export

/// ₹950 / ₹12.5K / ₹1.2L / ₹2.3Cr for chart axes.
String formatCompactRupees(int paise) {
  final r = paise.abs() / 100;
  final sign = paise < 0 ? '-' : '';
  String f(double v, String unit) => '$sign₹${v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '')}$unit';
  if (r >= 1e7) return f(r / 1e7, 'Cr');
  if (r >= 1e5) return f(r / 1e5, 'L');
  if (r >= 1e3) return f(r / 1e3, 'K');
  return '$sign₹${r.round()}';
}

String _rs(int paise) => (paise / 100).toStringAsFixed(paise % 100 == 0 ? 0 : 2);

/// Profit & loss for [r] followed by the cashbook (money in / money out per line), as one CSV.
String financeCsv({
  required DateRange r,
  required FinanceSummary s,
  required Iterable<FeeIncome> fees,
  required Iterable<FinanceEntry> entries,
  required Map<String, String> studentNames,
  Map<String, int> budgets = const {},
}) {
  final lines = budgetLines(s.expenseByCategory, budgets, r);
  final pnl = toCsv(
    ['Profit & Loss', rangeLabel(r), 'Budget'],
    [
      ['Tuition fee income', _rs(s.feeIncome), ''],
      ['Other income', _rs(s.otherIncome), ''],
      ['Total income', _rs(s.totalIncome), ''],
      ['Expenses', _rs(s.expenses), ''],
      ['Net profit', _rs(s.net), ''],
      ['Margin %', s.margin == null ? '' : s.margin!.toStringAsFixed(1), ''],
      ['Cash received', _rs(s.cashIn), ''],
      ['Online received', _rs(s.onlineIn), ''],
      ['Cash paid out', _rs(s.cashOut), ''],
      ['Online paid out', _rs(s.onlineOut), ''],
      [],
      ['Expenses by category', '', ''],
      for (final l in lines) [financeCategoryLabel(l.category), _rs(l.spent), l.budget == null ? '' : _rs(l.budget!)],
    ],
  );
  final txns = mergedLedger(fees, entries, r, studentNames).reversed;
  final ledger = toCsv(
    ['Date', 'Type', 'Category', 'Description', 'Method', 'In (Rs)', 'Out (Rs)', 'Paid to', 'Reference', 'Notes'],
    [
      for (final t in txns)
        [
          t.date,
          switch (t.type) { 'fee' => 'Fee', 'income' => 'Other income', _ => 'Expense' },
          financeCategoryLabel(t.category),
          t.title,
          financeMethodLabel(t.method),
          t.isIn ? _rs(t.amount) : '',
          t.isIn ? '' : _rs(t.amount),
          t.entry?.paidTo ?? '',
          t.entry?.referenceNo ?? '',
          t.entry?.notes ?? '',
        ],
    ],
  );
  return '$pnl\n\n$ledger';
}
