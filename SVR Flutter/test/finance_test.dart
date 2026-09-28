import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/finance.dart';

FinanceEntry _exp(String date, int amount, {String category = 'rent', String title = 'Rent', String method = 'cash', bool recurring = false}) =>
    FinanceEntry(kind: EntryKind.expense, id: '$title-$date', category: category, title: title, amount: amount, date: date, method: method, isRecurring: recurring);

FinanceEntry _inc(String date, int amount, {String method = 'upi'}) => FinanceEntry(kind: EntryKind.income, id: 'i-$date', category: 'admission_fee', title: 'Admission', amount: amount, date: date, method: method);

FeeIncome _fee(String date, int amount, {String method = 'gpay', String student = 's1'}) => FeeIncome(id: 'f-$date-$amount', studentId: student, amount: amount, method: method, date: date, at: '${date}T10:00:00Z');

void main() {
  group('periods', () {
    test('month, last month across a year boundary, quarter and Indian FY', () {
      expect(resolvePeriod(PeriodKind.thisMonth, '2026-02-14'), const DateRange('2026-02-01', '2026-02-28'));
      expect(resolvePeriod(PeriodKind.lastMonth, '2026-01-10'), const DateRange('2025-12-01', '2025-12-31'));
      expect(resolvePeriod(PeriodKind.thisQuarter, '2026-09-27'), const DateRange('2026-07-01', '2026-09-30'));
      expect(resolvePeriod(PeriodKind.thisFy, '2026-09-27'), const DateRange('2026-04-01', '2027-03-31'));
      // January–March still belongs to the FY that started last April.
      expect(resolvePeriod(PeriodKind.thisFy, '2027-02-01'), const DateRange('2026-04-01', '2027-03-31'));
      expect(resolvePeriod(PeriodKind.thisFy, '2026-04-01'), const DateRange('2026-04-01', '2027-03-31'));
    });

    test('custom ranges are normalised; missing custom falls back to this month', () {
      expect(resolvePeriod(PeriodKind.custom, '2026-09-27', const DateRange('2026-09-20', '2026-09-01')), const DateRange('2026-09-01', '2026-09-20'));
      expect(resolvePeriod(PeriodKind.custom, '2026-09-27'), const DateRange('2026-09-01', '2026-09-30'));
    });

    test('previous period shifts whole months, else the same number of days', () {
      expect(previousRange(const DateRange('2026-03-01', '2026-03-31')), const DateRange('2026-02-01', '2026-02-28'));
      expect(previousRange(const DateRange('2026-07-01', '2026-09-30')), const DateRange('2026-04-01', '2026-06-30'));
      expect(previousRange(const DateRange('2026-04-01', '2027-03-31')), const DateRange('2025-04-01', '2026-03-31'));
      expect(previousRange(const DateRange('2026-09-11', '2026-09-20')), const DateRange('2026-09-01', '2026-09-10'));
      expect(comparisonLabel(const DateRange('2026-09-01', '2026-09-30')), 'vs last month');
      expect(comparisonLabel(const DateRange('2026-09-11', '2026-09-20')), 'vs previous 10 days');
    });

    test('whole months, labels, chart and fetch windows', () {
      expect(const DateRange('2026-02-01', '2026-02-28').wholeMonths, 1);
      expect(const DateRange('2026-02-01', '2026-02-27').wholeMonths, isNull);
      expect(rangeLabel(const DateRange('2026-09-01', '2026-09-30')), 'September 2026');
      expect(rangeLabel(const DateRange('2026-04-01', '2027-03-31')), 'Apr 2026 – Mar 2027');
      // A period that runs past today charts up to today's month.
      expect(chartWindow(const DateRange('2026-04-01', '2027-03-31'), '2026-09-27'), const DateRange('2025-10-01', '2026-09-30'));
      expect(fetchWindow(const DateRange('2026-09-01', '2026-09-30'), '2026-09-27'), const DateRange('2025-10-01', '2026-09-30'));
      expect(istDayStartUtcIso('2026-09-01'), '2026-08-31T18:30:00.000Z');
      expect(istUtcBounds(const DateRange('2026-09-01', '2026-09-30')), ('2026-08-31T18:30:00.000Z', '2026-09-30T18:30:00.000Z'));
    });
  });

  group('aggregation', () {
    const sep = DateRange('2026-09-01', '2026-09-30');

    test('P&L, margin and cash vs online split only count rows inside the range', () {
      final s = summarizeFinance(
        [_fee('2026-09-02', 150000, method: 'cash'), _fee('2026-09-05', 200000), _fee('2026-08-31', 999900)],
        [_exp('2026-09-03', 80000), _exp('2026-09-04', 20000, category: 'internet', method: 'upi'), _inc('2026-09-10', 50000), _exp('2026-10-01', 70000)],
        sep,
      );
      expect(s.feeIncome, 350000);
      expect(s.otherIncome, 50000);
      expect(s.totalIncome, 400000);
      expect(s.expenses, 100000);
      expect(s.net, 300000);
      expect(s.margin, 75);
      expect((s.cashIn, s.onlineIn, s.cashOut, s.onlineOut), (150000, 250000, 80000, 20000));
      expect(s.expenseByCategory, {'rent': 80000, 'internet': 20000});
      expect((s.feeCount, s.otherCount, s.expenseCount), (2, 1, 2));
      expect(summarizeFinance(const [], const [], sep).margin, isNull);
    });

    test('fee rows: only money actually received, dated in IST', () {
      expect(FeeIncome.fromPayment({'id': 'p', 'status': 'pending', 'amount': 100, 'paid_at': '2026-09-01T00:00:00Z'}), isNull);
      expect(FeeIncome.fromPayment({'id': 'p', 'status': 'paid', 'amount': 0, 'paid_at': '2026-09-01T00:00:00Z'}), isNull, reason: 'a ₹0 waiver is not income');
      final f = FeeIncome.fromPayment({'id': 'p', 'student_id': 's', 'status': 'paid', 'amount': 150000, 'paid_at': '2026-08-31T20:00:00Z'})!;
      expect(f.date, '2026-09-01', reason: '8 pm UTC is 1:30 am IST the next day');
      expect(f.method, 'upi', reason: 'a missing method is a UPI submission');
      expect(FeeIncome.fromPayment({'id': 'p', 'status': 'paid', 'amount': 5, 'created_at': '2026-09-02T05:00:00Z'})!.date, '2026-09-02');
    });

    test('change %, month buckets, budgets and top expenses', () {
      expect(pctChange(150, 100), 50);
      expect(pctChange(50, 0), isNull);
      expect(changeLabel(pctChange(80, 100)), '−20%');
      expect(changeLabel(12.4), '+12%');

      final buckets = monthBuckets([_fee('2026-09-02', 100), _fee('2025-10-15', 7)], [_exp('2026-08-03', 40), _inc('2026-09-10', 5), _exp('2025-09-30', 1)], '2026-09-27');
      expect(buckets.length, 12);
      expect((buckets.first.year, buckets.first.month, buckets.first.income), (2025, 10, 7));
      expect((buckets.last.label, buckets.last.income, buckets.last.expense), ('Sep', 105, 0));
      expect(buckets[10].expense, 40);

      final lines = budgetLines({'rent': 120000, 'misc': 5000}, {'rent': 100000, 'software': 20000}, const DateRange('2026-07-01', '2026-09-30'));
      expect(lines.map((l) => l.category), ['rent', 'misc', 'software']);
      expect(lines.first.budget, 300000, reason: 'a quarter is worth three monthly budgets');
      expect(lines.first.over, isFalse);
      expect(lines[1].budget, isNull);
      expect(lines[2].used, 0);
      expect(budgetLines({'rent': 60000}, {'rent': 100000}, const DateRange('2026-09-01', '2026-09-15')).single.budget, 50000);

      final top = topExpenses([_exp('2026-09-01', 5), _exp('2026-09-02', 50), _inc('2026-09-03', 500), _exp('2026-08-01', 900)], sep, 1);
      expect(top.single.amount, 50);
    });

    test('merged ledger is newest first and names fee payers', () {
      final l = mergedLedger([_fee('2026-09-05', 100, student: 's9')], [_exp('2026-09-06', 20), _inc('2026-09-01', 30)], sep, {'s9': 'Ravi'});
      expect(l.map((t) => t.type), ['expense', 'fee', 'income']);
      expect(l[1].title, 'Ravi');
      expect(l[1].isIn, isTrue);
    });
  });

  group('recurring', () {
    test('copies last month\'s recurring expenses once, clamped to month end and today', () {
      final rows = [
        _exp('2026-08-31', 100, title: 'Rent', recurring: true),
        _exp('2026-08-05', 200, category: 'internet', title: 'Broadband', recurring: true),
        _exp('2026-08-20', 300, category: 'salary', title: 'Salary Anita', recurring: true),
        _exp('2026-08-10', 400, category: 'misc', title: 'One-off'),
        _exp('2026-09-01', 200, category: 'internet', title: 'broadband ', recurring: true), // already repeated
      ];
      final copies = recurringCopies(rows, '2026-09-27');
      expect(copies.map((e) => (e.title, e.date)), [('Rent', '2026-09-27'), ('Salary Anita', '2026-09-20')]);
      expect(copies.first.isRecurring, isTrue);
      expect((copies.first.id, copies.first.receiptUrl, copies.first.referenceNo), ('', null, null), reason: 'a fresh row, not a copy of last month');
      // Feb has 28 days: the 31st lands on the 28th.
      expect(recurringCopies([_exp('2027-01-31', 1, recurring: true)], '2027-02-28').single.date, '2027-02-28');
      expect(recurringCopies([_exp('2026-06-01', 1, recurring: true)], '2026-09-27'), isEmpty, reason: 'only last month repeats');
    });
  });

  group('input', () {
    test('rupee parsing and display', () {
      expect(parseRupeesToPaise('1,250.5'), 125050);
      expect(parseRupeesToPaise('₹ 800'), 80000);
      expect(parseRupeesToPaise('12.345'), isNull);
      expect(parseRupeesToPaise('-5'), isNull);
      expect(parseRupeesToPaise(''), isNull);
      expect(paiseToInput(125050), '1250.5');
      expect(paiseToInput(80000), '800');
      expect(paiseToInput(105), '1.05');
    });

    test('validation', () {
      Map<String, String> v({String category = 'rent', String title = 'Rent', String amount = '100', String date = '2026-09-01', EntryKind kind = EntryKind.expense}) =>
          validateFinanceEntry(kind: kind, category: category, title: title, amount: amount, date: date, today: '2026-09-27');
      expect(v(), isEmpty);
      expect(v(kind: EntryKind.income).keys, ['category'], reason: 'rent is not an income category');
      expect(v(title: '  ').keys, ['title']);
      expect(v(amount: '0').keys, ['amount']);
      expect(v(amount: '10000001').keys, ['amount']);
      expect(v(date: '2026-09-28').keys, ['date']);
      expect(v(date: '').keys, ['date']);
    });

    test('rows written to the database', () {
      final row = _exp('2026-09-01', 100).toRow();
      expect(row['expense_date'], '2026-09-01');
      expect(row.containsKey('receipt_url'), isTrue);
      final income = _inc('2026-09-01', 100).toRow();
      expect(income['income_date'], '2026-09-01');
      expect(income.containsKey('paid_to'), isFalse);
      final back = FinanceEntry.fromJson(EntryKind.expense, {'id': 'x', ..._exp('2026-09-01', 100, recurring: true).toRow()});
      expect((back.date, back.isRecurring, back.amount), ('2026-09-01', true, 100));
    });
  });

  test('missing-table errors and the fee cache round trip', () {
    expect(isMissingTableError('PGRST205', "Could not find the table 'public.expenses' in the schema cache"), isTrue);
    expect(isMissingTableError('42P01', 'relation "public.other_income" does not exist'), isTrue);
    expect(isMissingTableError('42501', 'new row violates row-level security policy'), isFalse);
    final f = _fee('2026-09-02', 150000, method: 'cash');
    final back = FeeIncome.fromJson(f.toJson());
    expect((back.id, back.studentId, back.amount, back.method, back.date, back.at), (f.id, f.studentId, f.amount, f.method, f.date, f.at));
  });

  test('compact rupees and CSV export', () {
    expect(formatCompactRupees(95000), '₹950');
    expect(formatCompactRupees(1250000), '₹12.5K');
    expect(formatCompactRupees(12000000), '₹1.2L');
    expect(formatCompactRupees(-2300000000), '-₹2.3Cr');

    const sep = DateRange('2026-09-01', '2026-09-30');
    final fees = [_fee('2026-09-02', 150000, student: 's1')];
    final entries = [_exp('2026-09-03', 80050, title: 'Rent, Sept')];
    final csv = financeCsv(r: sep, s: summarizeFinance(fees, entries, sep), fees: fees, entries: entries, studentNames: {'s1': 'Ravi'}, budgets: {'rent': 100000});
    expect(csv, contains('Profit & Loss,September 2026,Budget'));
    expect(csv, contains('Net profit,699.50,'));
    expect(csv, contains('Rent,800.50,1000'));
    expect(csv, contains('2026-09-02,Fee,Tuition fee,Ravi,GPay,1500,,'));
    expect(csv, contains('2026-09-03,Expense,Rent,"Rent, Sept",Cash,,800.50'));
  });
}
