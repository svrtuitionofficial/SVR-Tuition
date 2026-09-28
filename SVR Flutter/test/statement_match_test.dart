import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/statement_match.dart';
import 'package:svr_tuition/lib/upi_payment.dart';
import 'package:svr_tuition/models/payment.dart';

// Layouts as the banks export them (column names, preambles, date & number formats); values are made up.
const _sbi = '''Account Name\t:\tMr. SVR TUITION CENTRE
Address\t:\tNo 12, Anna Nagar, Chennai
Account Number\t:\t_00000012345678901
Start Date\t:\t1 Sep 2026
End Date\t:\t30 Sep 2026

Txn Date\tValue Date\tDescription\tRef No./Cheque No.\tBranch Code\tDebit\tCredit\tBalance
2 Sep 2026\t2 Sep 2026\tBY TRANSFER-UPI/CR/624512345678/RAVI KUMA/SBIN/ravikumar@oksbi/Fee SVR 3F2A9C Sep 26\tTRANSFER FROM 3199\t\t\t1,500.00\t26,500.00
3 Sep 2026\t3 Sep 2026\tTO TRANSFER-UPI/DR/624598765432/EB BILL/UTIB/tneb@axis/Paid\tTRANSFER TO 4897\t\t820.00\t\t25,680.00
**This is a computer generated statement and does not require a signature.''';

const _hdfc = '''Date,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,Closing Balance
  01/09/26  ,UPI-PRIYA S-priya.s@okicici-ICIC0001234-624600000001-Fee Sep,0000624600000001,01/09/26,0.00,"1,200.00","41,200.00"
  02/09/26  ,UPI-ANAND R-anand@ybl-YESB0YBLUPI-624600000002-SVR AB12CD,0000624600000002,02/09/26,0.00,"3,600.00","44,800.00"
  03/09/26  ,ATW-512345XXXXXX1234-S1ANCH01-CHENNAI,0000000000001234,03/09/26,"2,000.00",0.00,"42,800.00"
''';

const _icici = '''DETAILED STATEMENT
Transactions List - SVR TUITION (INR) - 000401234567
S No.,Value Date,Transaction Date,Cheque Number,Transaction Remarks,Withdrawal Amount (INR ),Deposit Amount (INR ),Balance (INR )
1,05/09/2026,05/09/2026,-,"UPI/624700000003/Tuition fee/kavya.m@okaxis/AXIS BANK/AXI1234",0.00,"1,50,000.00","1,80,000.00"
2,06/09/2026,06/09/2026,-,"UPI/624700000004/Payment from Ph/meena@ybl/YES BANK",0.00,"2,000.00","1,82,000.00"
Legends Used in Account Statement
''';

const _axis = '''Statement of Axis Account No :912010012345678 for the period (From : 01-09-2026 To : 30-09-2026)
Tran Date,CHQNO,PARTICULARS,DR,CR,BAL,SOL
08-09-2026,,UPI/P2A/624800000005/LAKSHMI N/State Bank Of India/Fee,,1500.00,51500.00,1234
09-09-2026,,UPI/P2M/624800000006/SWIGGY/HDFC Bank/Food,450.00,,51050.00,1234
''';

const _kotak = '''Sl. No.,Transaction Date,Value Date,Description,Chq / Ref No.,Amount,Dr / Cr,Balance,Dr / Cr
1,10-Sep-26,10-Sep-26,UPI/DEEPA K/624900000007/Fee SVR 77E1B0,UPI-624900000007,"2,500.00",CR,"12,500.00",CR
2,11-Sep-26,11-Sep-26,UPI/ZOMATO/624900000008/Order,UPI-624900000008,300.00,DR,"12,200.00",CR
''';

const _iob = '''DATE,CHQ NO,NARATION,COD,DEBIT,CREDIT,BALANCE
12.09.2026,,UPI/CR/625000000009/SURESH/IOBA/suresh@okhdfcbank/fee,,,"1,000.00","9,000.00"
''';

Payment _pay(String id, String student, int paise, {String? utr, String? paidAt, int? month}) => Payment.fromJson({
      'id': id,
      'student_id': student,
      'amount': paise,
      'status': 'pending',
      'transaction_id': utr,
      'paid_at': paidAt,
      'created_at': paidAt ?? '2026-09-01T05:00:00+00:00',
      'month': month ?? 9,
      'year': 2026,
    });

void main() {
  test('dates, UTR normalisation, binary spreadsheet sniffing', () {
    expect(parseStatementDate('01/09/26'), DateTime.utc(2026, 9, 1));
    expect(parseStatementDate('10-Sep-26'), DateTime.utc(2026, 9, 10));
    expect(parseStatementDate('2 Sep 2026'), DateTime.utc(2026, 9, 2));
    expect(parseStatementDate('12.09.2026 10:22:33'), DateTime.utc(2026, 9, 12));
    expect(parseStatementDate('2026-09-05'), DateTime.utc(2026, 9, 5));
    expect(parseStatementDate('31/02/2026'), isNull);
    expect(parseStatementDate('Opening Balance'), isNull);
    expect(normalizeUtr('4123 4567 8901 (Backup UPI)'), '412345678901');
    expect(normalizeUtr('0000412345678901'), '412345678901');
    expect(normalizeUtr('UPI-PRIMARY'), isNull);
    expect(isBinarySpreadsheet([0x50, 0x4B, 0x03, 0x04, 0]), isTrue);
    expect(isBinarySpreadsheet([0xD0, 0xCF, 0x11, 0xE0, 0]), isTrue);
    expect(isBinarySpreadsheet('Date,Narration'.codeUnits), isFalse);
  });

  test('parses credits from six bank layouts, skipping debits, preambles and footers', () {
    final sbi = parseBankStatement(_sbi);
    expect(sbi.error, isNull);
    expect(sbi.credits, hasLength(1));
    expect(sbi.credits.single.amountPaise, 150000);
    expect(sbi.credits.single.date, DateTime.utc(2026, 9, 2));
    expect(sbi.credits.single.refs, {'624512345678'});

    final hdfc = parseBankStatement(_hdfc);
    expect(hdfc.credits.map((c) => c.amountPaise), [120000, 360000]);
    expect(hdfc.credits.first.refs, {'624600000001'});

    final icici = parseBankStatement(_icici);
    expect(icici.credits.map((c) => c.amountPaise), [15000000, 200000]);
    expect(icici.credits.first.narration, contains('kavya.m@okaxis'));

    final axis = parseBankStatement(_axis);
    expect(axis.credits.single.amountPaise, 150000);
    expect(axis.credits.single.refs, {'624800000005'});

    final kotak = parseBankStatement(_kotak);
    expect(kotak.credits.single.amountPaise, 250000);
    expect(kotak.credits.single.date, DateTime.utc(2026, 9, 10));

    final iob = parseBankStatement(_iob);
    expect(iob.credits.single.amountPaise, 100000);
  });

  test('unreadable files explain themselves', () {
    expect(parseBankStatement('').error, 'The file is empty.');
    expect(parseBankStatement('<html><table>').error, excelNotSupported);
    expect(parseBankStatement('hello,world\n1,2').error, contains('Could not find the transaction table'));
    expect(reconcileStatement('Date,Narration,Credit\nx,y,z', [_pay('a', 's', 100)], const {}).unmatched, hasLength(1));
  });

  test('strong: typed UTR + equal amount; multi-month rows share one UTR', () {
    final credits = parseBankStatement(_hdfc).credits;
    final r = matchStatement(credits, [
      _pay('p1', 'stu-1', 120000, utr: '624600000001', paidAt: '2026-09-01T06:00:00+00:00'),
      _pay('p2', 'stu-2', 120000, utr: '6246 0000 0002 (Backup UPI)', month: 8),
      _pay('p3', 'stu-2', 120000, utr: '624600000002', month: 9),
      _pay('p4', 'stu-2', 120000, utr: '624600000002', month: 10),
    ], const {});
    expect(r.strong.map((m) => m.payment.id), ['p1', 'p2', 'p3', 'p4']);
    expect(r.strong.last.reasons, contains('3 months = ₹3600'));
    expect(r.possible, isEmpty);
    expect(r.unmatched, isEmpty);
  });

  test('strong needs the amount too; wrong amount falls to unmatched', () {
    final r = matchStatement(parseBankStatement(_axis).credits, [_pay('p1', 's', 100000, utr: '624800000005', paidAt: '2026-09-08')], const {});
    expect(r.strong, isEmpty);
    expect(r.possible, isEmpty);
    expect(r.unmatched.single.id, 'p1');
  });

  test('possible: same amount within 3 days plus note code, name or partial UTR — never pre-approved', () {
    final credits = [...parseBankStatement(_sbi).credits, ...parseBankStatement(_kotak).credits, ...parseBankStatement(_iob).credits];
    final r = matchStatement(credits, [
      // Name only (SBI truncates "RAVI KUMAR" to "RAVI KUMA"); UTR placeholder, paid a day earlier.
      _pay('name', 'aaaa-1', 150000, utr: 'UPI-PRIMARY', paidAt: '2026-09-01T12:00:00+00:00'),
      // Note code "SVR 77E1B0" from upiReference().
      _pay('code', '77e1b0c4-0000-4000-8000-000000000000', 250000, paidAt: '2026-09-10'),
      // Mistyped UTR (one digit off at the front) — last 6 digits agree.
      _pay('typo', 'bbbb-2', 100000, utr: '725000000009', paidAt: '2026-09-12'),
      // Right amount, nothing else in common.
      _pay('none', 'cccc-3', 100000, paidAt: '2026-09-12'),
      // Right name, but paid a week before the credit.
      _pay('late', 'aaaa-1', 150000, paidAt: '2026-08-25'),
    ], const {
      'aaaa-1': ['Ravi Kumar', 'Kumar Swamy'],
    });
    expect(r.strong, isEmpty);
    expect({for (final m in r.possible) m.payment.id: m.reasons}, {
      'name': ['Name in narration', '1 day apart'],
      'code': ['Note has SVR 77E1B0', 'Same day'],
      'typo': ['UTR ends 0009', 'Same day'],
    });
    expect(r.unmatched.map((p) => p.id), ['none', 'late']);
    expect(r.creditCount, 3);
  });

  test('a credit is claimed once, by the best candidate', () {
    final credits = parseBankStatement(_axis).credits; // one ₹1,500 credit from LAKSHMI N
    final r = matchStatement(credits, [
      _pay('weak', 'x', 150000, paidAt: '2026-09-05'),
      _pay('best', 'y', 150000, paidAt: '2026-09-08'),
    ], const {
      'x': ['Lakshmi'],
      'y': ['Lakshmi Narayanan'],
    });
    expect(r.possible.single.payment.id, 'best');
    expect(r.unmatched.single.id, 'weak');
  });

  test('UPI links stay P2P-safe and carry the reference note', () {
    expect(upiReference(studentId: '3f2a9c1e-1111-4111-8111-111111111111', month: 9, year: 2026), 'SVR 3F2A9C Sep 26');
    expect(upiReference(studentId: 'ab'), 'SVR AB');
    expect(upiNote('Fee - Sep & Oct (2 months) ₹3000 #1 with a very long tail that keeps going'), 'Fee - Sep Oct 2 months 3000 1 with a very long tai');
    const pay = PaymentDetails(amount: 1500.5, studentId: 's', studentName: 'n', description: 'x', note: 'SVR 3F2A9C Sep 26');
    final link = generateUPILink(pay, const UpiAccount(id: 'p', label: 'p', upiId: ' ravi@oksbi ', phone: '1', merchantName: 'Ravi'));
    expect(link, 'upi://pay?pa=ravi%40oksbi&pn=Ravi&am=1500.50&cu=INR&tn=SVR%203F2A9C%20Sep%2026');
    expect(Uri.parse(link).queryParameters.keys, unorderedEquals(['pa', 'pn', 'am', 'cu', 'tn']));
  });
}
