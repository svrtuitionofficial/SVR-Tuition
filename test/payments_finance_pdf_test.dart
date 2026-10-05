// Pure logic behind admin payments / finance / PDFs: receipt numbers, amount in words, CSV injection escaping,
// dues across the year boundary, the "safe to fall back" network check, and that the branded PDFs actually build.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/core/api.dart';
import 'package:svr_tuition/lib/pdf_brand.dart';
import 'package:svr_tuition/lib/receipt.dart';
import 'package:svr_tuition/lib/report_card.dart';
import 'package:svr_tuition/screens/admin/payments/finance_math.dart';
import 'package:svr_tuition/screens/admin/payments/payments_common.dart';
import 'package:svr_tuition/screens/admin/payments/record_payment_sheet.dart' show notSentNetworkError;

void main() {
  test('receipt number: server reference first, else a stable short id', () {
    expect(receiptNumberFor(id: '1a2b3c4d-0000-4000-8000-000000000000', referenceId: 'svr1727000000abcd'), 'SVR1727000000ABCD');
    expect(receiptNumberFor(id: '1a2b3c4d-0000-4000-8000-000000000000'), 'SVR-1A2B3C4D');
    expect(receiptNumberFor(id: '1a2b3c4d-0000-4000-8000-000000000000', referenceId: '  '), 'SVR-1A2B3C4D');
    // The app's idempotency key (a UUID) is shortened, not printed in full.
    expect(receiptNumberFor(id: 'x', referenceId: '9f8e7d6c-1111-4222-8333-444455556666'), 'SVR-9F8E7D6C');
  });

  test('amount in words uses the Indian system', () {
    expect(amountInWords(150000), 'Rupees One Thousand Five Hundred Only');
    expect(amountInWords(12500050), 'Rupees One Lakh Twenty Five Thousand and Fifty Paise Only');
    expect(amountInWords(2500000000), 'Rupees Two Crore Fifty Lakh Only');
    expect(amountInWords(0), 'Rupees Zero Only');
  });

  test('CSV cells cannot run as spreadsheet formulas', () {
    expect(safeCsvCell('=HYPERLINK("x")'), '"\'=HYPERLINK(""x"")"');
    expect(safeCsvCell('+91 98765'), "'+91 98765");
    expect(safeCsvCell('@cmd'), "'@cmd");
    expect(safeCsvCell('-2+3'), "'-2+3");
    expect(safeCsvCell('-500.00'), '-500.00'); // a net loss stays a number
    expect(safeCsvCell('Rent, Oct'), '"Rent, Oct"');
    expect(csvTable([
      ['a', '=1'],
      ['b', 'c'],
    ]), "a,'=1\nb,c");
  });

  test('November / December dues survive into January (previous + current year)', () {
    final year = DateTime.now().year;
    final rows = <Map<String, dynamic>>[
      for (var m = DateTime.now().month; m >= 1; m--) {'year': year, 'month': m, 'status': 'paid', 'amount': 150000},
      for (var m = 11; m >= 1; m--) {'year': year - 1, 'month': m, 'status': 'paid', 'amount': 150000},
    ];
    final dues = computeDuesAcrossYears('${year - 1}-01-05T10:00:00Z', rows, year);
    expect([for (final m in dues.unpaidMonths) '${m.month}/${m.year}'], ['12/${year - 1}']);
    expect(dues.totalDuePaise, 150000);
    expect(dues.oldestUnpaidMonth?.month, 12);
  });

  test('fee period labels never index past monthNames', () {
    expect(feePeriodLabel(9, 2026), 'September 2026');
    expect(feePeriodLabel(13, 2026), '2026');
    expect(feePeriodLabel(0, null), 'this term');
    expect(monthNameOf(null), isNull);
  });

  test('UPI id format', () {
    expect(isValidUpiId('svrtuition@okhdfcbank'), isTrue);
    expect(isValidUpiId(' 9344628724@ybl '), isTrue);
    expect(isValidUpiId('9344628724'), isFalse);
    expect(isValidUpiId('a b@ybl'), isFalse);
    expect(isValidUpiId('name@'), isFalse);
  });

  test('direct-write fallback only when the request never left the phone', () {
    expect(notSentNetworkError(const SocketException('Failed host lookup: api.example.com')), isTrue);
    expect(notSentNetworkError(const SocketException('Connection refused')), isTrue);
    expect(notSentNetworkError(TimeoutException('slow')), isFalse);
    expect(notSentNetworkError(const SocketException('Connection reset by peer')), isFalse);
    expect(notSentNetworkError(ApiError(500, 'Failed host lookup')), isFalse);
  });

  test('PDF text falls back to Latin-1 without the Noto font', () {
    expect(pdfText('₹500 – paid 🙂', unicode: false), 'Rs.500 - paid ');
    expect(pdfText('அருண்', unicode: false), '?????');
    expect(pdfText('₹500 அருண்', unicode: true), '₹500 அருண்');
  });

  test('receipt PDF builds with the built-in font (offline)', () async {
    const r = ReceiptData(
      receiptNumber: 'SVR-1A2B3C4D',
      institutionName: 'SVR Tuition',
      studentName: 'அருண் Kumar <script>',
      studentEmail: 'arun@example.com',
      amountPaise: 150050,
      paymentStatus: 'paid',
      paymentMethod: 'upi',
      transactionId: '412345678901',
      description: 'October fee',
      month: 10,
      year: 2026,
      createdAt: '2026-10-03T05:00:00Z',
      paidAt: '2026-10-03T05:00:00Z',
    );
    final bytes = await buildReceiptPdf(r, const PdfAssets(), issuedAt: DateTime(2026, 10, 5));
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(1500));
  });

  test('report cards PDF builds one section per student', () async {
    const meta = ReportCardMeta(batchName: 'Std 10 A', subject: 'Maths', examName: 'Unit Test 2', tutorName: 'Ms. Priya', generatedOn: '5 Oct 2026');
    const rows = [ReportCardRow(exam: 'Unit Test 2', date: '1 Oct', score: 46, total: 60), ReportCardRow(exam: 'Unit Test 1', date: '1 Sep', score: null, total: 50)];
    const students = [
      ReportCardStudent(name: 'Asha', email: 'a@x.com', rank: 1, classSize: 20, attendance: (present: 18, total: 20), remark: 'Excellent – keep it up', rows: rows),
      ReportCardStudent(name: 'Ravi', email: '', rank: null, classSize: 20, attendance: (present: 0, total: 0), remark: '', rows: []),
    ];
    final bytes = await buildReportCardsPdf(meta, students, const PdfAssets());
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
  });
}
