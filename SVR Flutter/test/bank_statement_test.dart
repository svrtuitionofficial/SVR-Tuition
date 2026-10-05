import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/bank_statement.dart';
import 'package:svr_tuition/lib/fee_engine.dart';

const _ravi = '3f0e9a52-8c1b-4d7e-9a11-2b6c5d4e7f80';
const _priya = '7a1c2b3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
final _code = studentFeeCode(_ravi);

/// One sample per bank layout: (name, file text, expected credits, expected first credit paise, first UTR).
final _samples = <(String, String, int, int, String?)>[
  (
    'SBI (tab separated, details above header, "6 Oct 2026")',
    'State Bank of India\nAccount Number\t:\t00000012345678901\n\n'
        'Txn Date\tValue Date\tDescription\tRef No./Cheque No.\tBranch Code\tDebit\tCredit\tBalance\n'
        '6 Oct 2026\t6 Oct 2026\tBY TRANSFER-UPI/CR/612345678901/RAVI KUMAR/SBIN/ravi@oksbi/SVR-$_code-0926 Fee--\tTRANSFER FROM 3199\t1234\t\t1,500.00\t25,000.00\n'
        '7 Oct 2026\t7 Oct 2026\tTO TRANSFER-UPI/DR/612345678999/ELECTRICITY\t\t1234\t2,000.00\t\t23,000.00\n',
    1,
    150000,
    '612345678901',
  ),
  (
    'HDFC (dd/MM/yy, Deposit Amt.)',
    'Date,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,Closing Balance\n'
        '06/10/26,UPI-RAVI KUMAR-RAVI@OKAXIS-UTIB0000123-612345678902-SVR${_code}0926,0000612345678902,06/10/26,,1500.00,26500.00\n'
        '06/10/26,NEFT DR-SALARY,N123,06/10/26,10000.00,,16500.00\n',
    1,
    150000,
    '612345678902',
  ),
  (
    'ICICI (Transaction Remarks, Deposit Amount (INR ))',
    'S No.,Value Date,Transaction Date,Cheque Number,Transaction Remarks,Withdrawal Amount (INR ),Deposit Amount (INR ),Balance (INR )\n'
        '1,06/10/2026,06/10/2026,-,UPI/612345678903/Fee Sep/priya@okicici/ICICI Bank,0.00,"1,350.00","27,850.00"\n',
    1,
    135000,
    '612345678903',
  ),
  (
    'Axis (DR / CR columns)',
    'Tran Date,CHQNO,PARTICULARS,DR,CR,BAL,SOL\n06-10-2026,,UPI/P2A/612345678904/RAVI KUMAR/SVR-$_code-0926,,1500.00,29350.00,123\n',
    1,
    150000,
    '612345678904',
  ),
  (
    'Kotak (Amount + Dr / Cr flag)',
    'Sl. No.,Transaction Date,Value Date,Description,Chq / Ref No.,Amount,Dr / Cr,Balance,Dr / Cr\n'
        '1,06-10-2026,06-10-2026,UPI/RAVI KUMAR/612345678905/SVR$_code,UPI-612345678905,"1,500.00",CR,"30,850.00",CR\n'
        '2,06-10-2026,06-10-2026,UPI/SHOP/612345678906,UPI-612345678906,200.00,DR,"30,650.00",CR\n',
    1,
    150000,
    '612345678905',
  ),
  (
    'Canara (date with time)',
    'Txn Date,Value Date,Cheque No.,Description,Branch Code,Debit,Credit,Balance\n06-10-2026 10:15:22,06 Oct 2026,,UPI/CR/612345678907/PRIYA S/IOBA/priya@okhdfcbank/Fee,,,1350,32000\n',
    1,
    135000,
    '612345678907',
  ),
  (
    'IOB (WITHDRAWALS / DEPOSITS)',
    'DATE,PARTICULARS,CHQ NO,WITHDRAWALS,DEPOSITS,BALANCE\n06-OCT-2026,UPI/612345678908/RAVI/SVR-$_code-0926,,,1500.00,33500.00\n',
    1,
    150000,
    '612345678908',
  ),
  (
    'Indian Bank (Post Date preferred over Value Date)',
    'Value Date,Post Date,Details,Ref No,Debit,Credit,Balance\n05/10/2026,06/10/2026,UPI CR 612345678909 RAVI KUMAR,612345678909,,1500.00,35000.00\n',
    1,
    150000,
    '612345678909',
  ),
  (
    'PhonePe Business (no narration column, Status)',
    'Date,Transaction ID,UTR No,Customer Name,Amount,Status\n'
        '2026-10-06 10:15:00,T2610061015001234567,612345678910,Ravi Kumar,1500.00,SUCCESS\n'
        '2026-10-06 11:00:00,T2610061100001234567,612345678911,Someone,999.00,FAILED\n',
    1,
    150000,
    '612345678910',
  ),
  (
    'Bank ".xls" that is really an HTML table',
    '<html><body><table><tr><th>Date</th><th>Narration</th><th>Withdrawal</th><th>Deposit</th><th>Balance</th></tr>'
        '<tr><td>06/10/2026</td><td>UPI/612345678912/RAVI&nbsp;KUMAR</td><td></td><td>1,500.00</td><td>1,500.00</td></tr></table></body></html>',
    1,
    150000,
    '612345678912',
  ),
];

BankCredit _credit(String id, int paise, {String date = '2026-10-06', String narration = 'UPI CREDIT', String? utr, String? feeRef, int allocated = 0}) =>
    BankCredit(id: id, date: date, amountPaise: paise, allocatedPaise: allocated, narration: narration, utr: utr, feeRef: feeRef);

PendingFee _pending(String id, String student, String name, int month, int paise, {String? utr, String? ref, String? bundle, String date = '2026-10-06'}) =>
    PendingFee(id: id, studentId: student, studentName: name, month: month, year: 2026, amountPaise: paise, utr: utr, referenceId: ref, bundleRef: bundle, date: date);

void main() {
  group('statement parsing', () {
    for (final (name, text, count, first, utr) in _samples) {
      test(name, () {
        final p = parseStatement(text, fileName: 'statement.csv');
        expect(p, isNotNull, reason: 'header not detected');
        expect(p!.credits.length, count);
        expect(p.credits.first.amountPaise, first);
        expect(p.credits.first.date, '2026-10-06');
        expect(p.credits.first.utr, utr);
      });
    }

    test('our reference is lifted out of the narration', () {
      final p = parseStatement(_samples[1].$2)!;
      expect(p.credits.first.feeRef, 'SVR-$_code-0926');
      expect(p.debits, 1);
      expect(parseStatement(_samples[0].$2)!.bank, 'SBI');
    });

    test('identical lines in one file both survive; same file again gives the same hashes', () {
      const t = 'Date,Narration,Deposit\n06/10/2026,CASH DEPOSIT,500\n06/10/2026,CASH DEPOSIT,500\n';
      final a = parseStatement(t)!.credits;
      expect(a.length, 2);
      expect(a[0].hash, isNot(a[1].hash));
      expect(parseStatement(t)!.credits.map((c) => c.hash), a.map((c) => c.hash));
    });

    test('manual mapping when the header is not recognised', () {
      const t = 'When,What,In\n06/10/2026,UPI/612345678913/X,"2,000.00"\n';
      expect(parseStatement(t), isNull);
      final rows = statementRows(t);
      final p = extractCredits(rows, 0, const ColumnMap(date: 0, narration: 1, credit: 2));
      expect(p.credits.single.amountPaise, 200000);
      expect(p.credits.single.utr, '612345678913');
    });

    test('binary Excel is refused with a clear message', () {
      expect(() => statementRows('\u00D0\u00CF\u0011\u00E0garbage'), throwsFormatException);
    });

    test('dates and amounts', () {
      expect(parseStatementDate('06/10/2026'), '2026-10-06');
      expect(parseStatementDate('6-Oct-26'), '2026-10-06');
      expect(parseStatementDate('06 Oct, 2026'), '2026-10-06');
      expect(parseStatementDate('Oct 06, 2026'), '2026-10-06');
      expect(parseStatementDate('2026-10-06T10:00:00'), '2026-10-06');
      expect(parseStatementDate('10/25/2026'), '2026-10-25'); // MM/dd only when dd/MM is impossible
      expect(parseStatementDate('31/02/2026'), isNull);
      expect(parseStatementDate('Opening Balance'), isNull);
      expect(parseStatementAmount('₹ 1,500.50'), 150050);
      expect(parseStatementAmount('1500.00 Cr'), 150000);
      expect(parseStatementAmount('200.00 Dr'), -20000);
      expect(parseStatementAmount('(200)'), -20000);
      expect(parseStatementAmount('INR 1,00,000'), 10000000);
      expect(parseStatementAmount('-'), isNull);
    });
  });

  group('reconcile', () {
    test('exact by UTR; amount mismatch on UTR is only suggested', () {
      final r = reconcile([
        _credit('c1', 150000, utr: '612345678901'),
        _credit('c2', 130000, utr: '612345678902'),
      ], [
        _pending('p1', _ravi, 'Ravi Kumar', 9, 150000, utr: '612345678901'),
        _pending('p2', _priya, 'Priya S', 9, 135000, utr: '612345678902'),
      ]);
      expect(r.exact.single.claim!.payments.single.id, 'p1');
      expect(r.suggested.single.reason, contains('amount differs'));
      expect(r.suggested.single.differencePaise, -5000);
      expect(r.unclaimed, isEmpty);
    });

    test('two siblings paid in one transfer: one credit settles both rows', () {
      final r = reconcile([_credit('c1', 285000, utr: '612345678920')], [
        _pending('p1', _ravi, 'Ravi', 9, 150000, utr: '612345678920'),
        _pending('p2', _priya, 'Priya', 9, 135000, utr: '612345678920'),
      ]);
      expect(r.exact.single.claim!.payments.map((p) => p.id), ['p1', 'p2']);
    });

    test('multi-month bundle by reference when the UTR was mistyped', () {
      final r = reconcile([_credit('c1', 450000, utr: '612345678930', feeRef: 'SVR-$_code-0726M3')], [
        for (final m in [7, 8, 9]) _pending('p$m', _ravi, 'Ravi', m, 150000, utr: '999999999999', ref: feeReference(_ravi, m, 2026), bundle: 'SVR-$_code-0726M3'),
      ]);
      expect(r.exact.single.claim!.payments.length, 3);
      expect(r.exact.single.reason, contains('Reference'));
    });

    test('reference but no submission → suggest that student and its months', () {
      final r = reconcile([_credit('c1', 300000, narration: 'UPI/612345678940/SVR-$_code-0826M2/ravi@ybl', feeRef: 'SVR-$_code-0826M2')], const [], studentsByCode: {
        _code: [_ravi],
      });
      final s = r.suggested.single;
      expect(s.claim, isNull);
      expect(s.studentId, _ravi);
      expect(s.months, [(month: 8, year: 2026), (month: 9, year: 2026)]);
    });

    test('shared code never auto-verifies on the reference alone', () {
      final r = reconcile([_credit('c1', 150000, feeRef: 'SVR-$_code-0926')], [
        _pending('p1', _ravi, 'Ravi', 9, 150000, ref: feeReference(_ravi, 9, 2026)),
      ], studentsByCode: {
        _code: [_ravi, _priya],
      });
      expect(r.exact, isEmpty);
      expect(r.suggested.single.claim!.payments.single.id, 'p1');
    });

    test('fuzzy: same amount within 2 days, name decides between families', () {
      final r = reconcile([
        _credit('c1', 150000, date: '2026-10-07', narration: 'UPI/612345678950/KUMAR RAMESH/ramesh@okaxis'),
      ], [
        _pending('p1', _ravi, 'Ravi Kumar', 9, 150000, date: '2026-10-06'),
        _pending('p2', _priya, 'Priya Sharma', 9, 150000, date: '2026-10-06'),
        _pending('p3', 'x', 'Old Payment', 9, 150000, date: '2026-09-01'),
      ]);
      expect(r.suggested.single.claim!.payments.single.id, 'p1');
      expect(r.suggested.single.reason, 'Same amount, date and name');
      expect(r.unclaimed.map((c) => c.payments.single.id), unorderedEquals(['p2', 'p3']));
    });

    test('ambiguous same-amount credits stay unmatched; partly allocated credits use what is left', () {
      final r = reconcile([
        _credit('c1', 150000, narration: 'UPI/612345678960/SOMEONE'),
        _credit('c2', 300000, allocated: 150000, utr: '612345678961'),
      ], [
        _pending('p1', _ravi, 'Ravi', 9, 150000),
        _pending('p2', _priya, 'Priya', 9, 150000, utr: '612345678961'),
      ]);
      expect(r.unmatched.single.credit.id, 'c1');
      expect(r.unmatched.single.reason, contains('families'));
      expect(r.exact.single.credit.id, 'c2');
    });

    test('splitEvenly keeps every paisa', () {
      expect(splitEvenly(100000, 3), [33333, 33333, 33334]);
      expect(splitEvenly(450000, 3).fold<int>(0, (a, b) => a + b), 450000);
    });
  });
}
