import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/admin/payments/dunning_card.dart';
import 'package:svr_tuition/screens/admin/payments/finance_math.dart';

void main() {
  test('periods resolve like the web (IST dates, Indian FY, swapped custom range)', () {
    expect(resolvePeriod(PeriodKind.thisMonth, '2026-10-03'), const DateRange('2026-10-01', '2026-10-31'));
    expect(resolvePeriod(PeriodKind.lastMonth, '2026-01-15'), const DateRange('2025-12-01', '2025-12-31'));
    expect(resolvePeriod(PeriodKind.thisQuarter, '2026-11-20'), const DateRange('2026-10-01', '2026-12-31'));
    expect(resolvePeriod(PeriodKind.thisFy, '2026-02-01'), const DateRange('2025-04-01', '2026-03-31'));
    expect(resolvePeriod(PeriodKind.custom, '2026-10-03', const DateRange('2026-09-18', '2026-09-03')), const DateRange('2026-09-03', '2026-09-18'));
    expect(wholeMonths(const DateRange('2026-04-01', '2027-03-31')), 12);
    expect(wholeMonths(const DateRange('2026-09-03', '2026-09-18')), isNull);
    expect(rangeLabel(const DateRange('2026-09-01', '2026-09-30')), 'September 2026');
    expect(rangeLabel(const DateRange('2026-04-01', '2027-03-31')), 'Apr 2026 – Mar 2027');
    expect(istUtcBounds(const DateRange('2026-09-01', '2026-09-30')), ('2026-08-31T18:30:00.000Z', '2026-09-30T18:30:00.000Z'));
    expect(monthsTouching(const DateRange('2026-11-15', '2027-01-02')), [(2026, 11), (2026, 12), (2027, 1)]);
    expect(lastSixMonths('2026-03-10').first, (2025, 10));
  });

  test('summary, budgets and ledger follow the web finance maths', () {
    const r = DateRange('2026-09-01', '2026-09-30');
    final fees = [
      feeFromPayment({'id': 'a', 'student_id': 's1', 'amount': 150000, 'status': 'paid', 'payment_method': 'cash', 'paid_at': '2026-09-10T05:00:00Z'})!,
      feeFromPayment({'id': 'b', 'student_id': 's2', 'amount': 100000, 'status': 'paid', 'payment_method': 'gpay', 'paid_at': '2026-08-31T19:00:00Z'})!, // 1 Sep IST
    ];
    expect(feeFromPayment({'id': 'c', 'amount': 0, 'status': 'paid', 'paid_at': '2026-09-01'}), isNull, reason: '₹0 waiver is not income');
    expect(feeFromPayment({'id': 'd', 'amount': 500, 'status': 'pending', 'paid_at': '2026-09-01'}), isNull);
    final entries = [
      FinanceEntry.fromRow('expense', {'id': 'e1', 'category': 'rent', 'title': 'Rent', 'amount': 800000, 'expense_date': '2026-09-05', 'payment_method': 'bank'}),
      FinanceEntry.fromRow('income', {'id': 'i1', 'category': 'exam_fee', 'title': 'Mock exam', 'amount': 20000, 'income_date': '2026-09-07', 'payment_method': 'cash'}),
    ];
    final s = summarizeFinance(fees, entries, r);
    expect((s.feeIncome, s.otherIncome, s.expenses, s.cashIn, s.onlineIn, s.onlineOut), (250000, 20000, 800000, 170000, 100000, 800000));
    final lines = budgetLines(s.byCategory, {'rent': 700000, 'salary': 100000}, const DateRange('2026-09-01', '2026-09-15'));
    expect(lines.first, (category: 'rent', spent: 800000, budget: 350000));
    final ledger = mergedLedger(fees, entries, r, {'s1': 'Priya'});
    expect(ledger.map((t) => t.id), ['fee-a', 'income-i1', 'expense-e1', 'fee-b']);
    expect(ledger.first.title, 'Priya');
    final csv = financeCsv(r, fees, entries, {'s1': 'Priya'}, const {});
    expect(csv, contains('Net profit,-5300,'));
    expect(csv, contains('2026-09-10,Fee,Tuition fee,Priya,Cash,1500,,,,'));
  });

  test('expected uses each active student\'s last paid fee from their join month; waivers excluded', () {
    final students = [
      {'id': 's1', 'created_at': '2026-01-05T00:00:00Z'},
      {'id': 's2', 'created_at': '2026-09-20T00:00:00Z'}, // joins in September
    ];
    final paid = [
      {'student_id': 's1', 'amount': 120000, 'month': 8, 'year': 2026, 'created_at': '2026-08-02T00:00:00Z'},
      {'student_id': 's1', 'amount': 150000, 'month': 9, 'year': 2026, 'created_at': '2026-09-02T00:00:00Z'},
      {'student_id': 's2', 'amount': 0, 'month': 9, 'year': 2026, 'waived_at': '2026-09-21T00:00:00Z', 'created_at': '2026-09-21T00:00:00Z'},
      {'student_id': 'gone', 'amount': 90000, 'month': 8, 'year': 2026, 'created_at': '2026-08-03T00:00:00Z'},
    ];
    final m = feeMonths([(2026, 8), (2026, 9), (2026, 10)], students, paid);
    expect(m[0], (year: 2026, month: 8, expected: 150000, collected: 210000));
    expect(m[1], (year: 2026, month: 9, expected: 150000, collected: 150000), reason: 's2 is waived for September');
    expect(m[2], (year: 2026, month: 10, expected: 250000, collected: 0), reason: 's2 has never paid: ₹1,000 default');
  });

  test('overdue ageing buckets by days past due (due_date, else the 10th)', () {
    final rows = [
      {'id': '1', 'student_id': 's1', 'amount': 1000, 'status': 'pending', 'due_date': '2026-10-02'}, // 1 day
      {'id': '2', 'student_id': 's1', 'amount': 2000, 'status': 'pending', 'month': 8, 'year': 2026}, // due 10 Aug: 54 days
      {'id': '3', 'student_id': 's2', 'amount': 4000, 'status': 'pending', 'due_date': '2026-07-01'}, // 94 days
      {'id': '4', 'student_id': 's3', 'amount': 8000, 'status': 'pending', 'due_date': '2026-10-03'}, // due today: not overdue
      {'id': '5', 'student_id': 's4', 'amount': 9000, 'status': 'paid', 'due_date': '2026-01-01'},
    ];
    final b = ageOverdue(rows, '2026-10-03');
    expect([for (final x in b) (x.count, x.amount)], [(1, 1000), (1, 2000), (1, 4000)]);
    // s1 is listed once, in the bucket of their oldest overdue payment, with both amounts.
    expect(b[1].students.single, (studentId: 's1', amount: 3000, payments: 2, maxDays: 54));
    expect(b[0].students, isEmpty);
    expect(ageBucketOf(rows[3], '2026-10-03'), isNull);
    expect(ageBucketOf(rows[2], '2026-10-03'), 2);
  });

  test('next automatic runs follow the vercel.json crons in IST', () {
    // 2026-10-03 08:00 IST
    var n = nextReminderRuns(DateTime.utc(2026, 10, 3, 2, 30));
    expect(n.dunning, DateTime.utc(2026, 10, 3, 9));
    expect(n.emails, DateTime.utc(2026, 10, 10, 8, 30));
    // Already ran today / after 9 am → tomorrow; emails after the 10th → next month.
    n = nextReminderRuns(DateTime.utc(2026, 10, 3, 2, 30), dunningLastRunDate: '2026-10-03');
    expect(n.dunning, DateTime.utc(2026, 10, 4, 9));
    n = nextReminderRuns(DateTime.utc(2026, 12, 31, 18, 0)); // 31 Dec 23:30 IST: rolls over the year
    expect(n.dunning, DateTime.utc(2027, 1, 1, 9));
    expect(nextReminderRuns(DateTime.utc(2026, 12, 11)).emails, DateTime.utc(2027, 1, 10, 8, 30));
  });

  test('run-now summaries read the API response JSON', () {
    expect(dunningSummary({'skipped': true, 'reason': 'Fee reminders already ran today.'}), 'Fee reminders already ran today.');
    final d = dunningSummary({'success': true, 'studentsReminded': 4, 'stages': {'upcoming': 1, 'due': 0, 'overdue': 3}, 'notifications': 9, 'pushSent': 5, 'stoppedEarly': true, 'remaining': 2});
    expect(d, contains('Reminded 4 student(s)'));
    expect(d, contains('1 upcoming · 0 due today · 3 overdue'));
    expect(d, contains('2 left'));
    expect(reminderSummary({'sentEmails': 0, 'failures': [{'reason': 'Daily limit'}]}), (text: 'No reminder emails were accepted by the mail server. Daily limit', ok: false));
    expect(reminderSummary({'sentEmails': 5, 'remindersMarked': 5, 'failedEmails': 0}).text, '5 email(s) sent for 5 unpaid record(s).');
    expect(parseRupeesToPaise('₹1,250.5'), 125050);
    expect(parseRupeesToPaise('12.345'), isNull);
    expect(paiseToInput(125050), '1250.5');
  });
}
