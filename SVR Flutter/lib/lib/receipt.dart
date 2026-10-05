/// Fee receipts: pure helpers from RN `components/payments/ReceiptSheet.tsx` plus the branded receipt PDF
/// (package:pdf widgets, built on a background isolate — no HTML conversion, so nothing can hang a WebView).
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'date_utils.dart';
import 'payment_status.dart';
import 'pdf_brand.dart';

class ReceiptData {
  final String receiptNumber;
  final String institutionName;
  final String studentName;
  final String? studentEmail;
  final String? payerName;
  final int amountPaise;
  final String? currency;
  final String paymentStatus;
  final String? paymentMethod;
  final String? transactionId;
  final String? description;
  final int? month;
  final int? year;
  final String createdAt;
  final String? paidAt;

  const ReceiptData({
    required this.receiptNumber,
    required this.institutionName,
    required this.studentName,
    this.studentEmail,
    this.payerName,
    required this.amountPaise,
    this.currency,
    required this.paymentStatus,
    this.paymentMethod,
    this.transactionId,
    this.description,
    this.month,
    this.year,
    required this.createdAt,
    this.paidAt,
  });
}

/// Receipt number for a payment: its server `reference_id` (SVR1727…) when it has one, else a stable short id from
/// the row id (`SVR-1A2B3C4D`), so the same payment always prints the same number. A UUID reference (the app's
/// idempotency key) is shortened the same way.
String receiptNumberFor({required String id, String? referenceId}) {
  String short(String uuid) {
    final hex = uuid.replaceAll('-', '');
    return 'SVR-${(hex.length > 8 ? hex.substring(0, 8) : hex).toUpperCase()}';
  }

  final ref = (referenceId ?? '').trim();
  if (ref.isEmpty) return short(id);
  return RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-').hasMatch(ref) ? short(ref) : ref.toUpperCase();
}

const _ones = [
  '',
  'One',
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
  'Eight',
  'Nine',
  'Ten',
  'Eleven',
  'Twelve',
  'Thirteen',
  'Fourteen',
  'Fifteen',
  'Sixteen',
  'Seventeen',
  'Eighteen',
  'Nineteen',
];
const _tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
String _two(int n) => n < 20 ? _ones[n] : '${_tens[n ~/ 10]}${n % 10 > 0 ? ' ${_ones[n % 10]}' : ''}';
String _three(int n) => n >= 100 ? '${_ones[n ~/ 100]} Hundred${n % 100 > 0 ? ' ${_two(n % 100)}' : ''}' : _two(n);

/// Indian numbering in words: 1,25,000 → "One Lakh Twenty Five Thousand".
String indianNumberWords(int n) {
  if (n == 0) return 'Zero';
  final parts = <String>[];
  final crore = n ~/ 10000000;
  final lakh = n % 10000000 ~/ 100000;
  final thousand = n % 100000 ~/ 1000;
  final rest = n % 1000;
  if (crore > 0) parts.add('${indianNumberWords(crore)} Crore');
  if (lakh > 0) parts.add('${_two(lakh)} Lakh');
  if (thousand > 0) parts.add('${_two(thousand)} Thousand');
  if (rest > 0) parts.add(_three(rest));
  return parts.join(' ');
}

/// "Rupees One Thousand Five Hundred and Fifty Paise Only" (the line every Indian fee receipt carries).
String amountInWords(int paise) {
  final p = paise.abs();
  final rupees = p ~/ 100, rest = p % 100;
  return 'Rupees ${indianNumberWords(rupees)}${rest > 0 ? ' and ${_two(rest)} Paise' : ''} Only';
}

String formatAmount(int amountPaise) => 'INR ${formatIndianNumber(amountPaise / 100, minFractionDigits: 2, maxFractionDigits: 2)}';

/// "15 Jan 2024, 10:05 am" (device-local, en-IN style)
String formatReceiptDate(String? dateValue) {
  if (dateValue == null || dateValue.isEmpty) return 'N/A';
  try {
    final d = DateTime.tryParse(dateValue)?.toLocal();
    if (d == null) return 'N/A';
    return DateFormat('dd MMM y, hh:mm a').format(d).replaceAll('AM', 'am').replaceAll('PM', 'pm');
  } catch (_) {
    return 'N/A';
  }
}

String getBillingPeriod(int? month, int? year) {
  if (month == null || month < 1 || month > 12 || year == null || year == 0) return 'Tuition Fee';
  return '${DateFormat('MMMM').format(DateTime(year, month, 1))} $year';
}

bool _isOnline(String? m) => m != null && m.isNotEmpty && m.toLowerCase() != 'cash' && m.toLowerCase() != 'offline';

String buildReceiptText(ReceiptData r) {
  final rupees = formatIndianNumber(r.amountPaise / 100);
  final status = (normalizePaymentStatus(r.paymentStatus) ?? r.paymentStatus).toUpperCase();
  return [
    '========================================',
    '       SVR TUITION                      ',
    '          FEE RECEIPT                   ',
    '========================================',
    'Receipt No.  : ${r.receiptNumber}',
    'Date & Time  : ${formatReceiptDate(r.paidAt ?? r.createdAt)}',
    'Student Name : ${r.studentName}',
    'Billing Month: ${getBillingPeriod(r.month, r.year)}',
    'Amount Paid  : ₹$rupees (${formatAmount(r.amountPaise)})',
    'In words     : ${amountInWords(r.amountPaise)}',
    'Payment Mode : ${paymentMethodLabel(r.paymentMethod)}',
    if (_isOnline(r.paymentMethod) && r.transactionId != null && r.transactionId!.isNotEmpty) 'UTR / Txn ID : ${r.transactionId}',
    'Status       : $status${status == 'PAID' ? ' ✓' : ''}',
    '========================================',
    'Computer-generated receipt',
    'Thank you for your payment.',
  ].join('\n');
}

/// The branded A4 receipt as PDF bytes. Loads the logo / fonts here, then lays out and encodes the document on a
/// background isolate so the viewer's spinner never freezes on a low-end phone.
Future<Uint8List> receiptPdfBytes(ReceiptData r, {DateTime? issuedAt}) async {
  final assets = await loadPdfAssets();
  final issued = issuedAt ?? DateTime.now();
  return Isolate.run(() => buildReceiptPdf(r, assets, issuedAt: issued));
}

PdfColor _statusColor(String? s) => switch (s) {
  'paid' => Brand.good,
  'pending' => Brand.warn,
  'failed' => Brand.bad,
  _ => Brand.info,
};

/// Lays out the receipt (pure: safe inside `Isolate.run`, testable without a device).
Future<Uint8List> buildReceiptPdf(ReceiptData r, PdfAssets assets, {DateTime? issuedAt}) {
  final k = PdfKit(assets);
  final status = normalizePaymentStatus(r.paymentStatus);
  final statusLabel = (status ?? (r.paymentStatus.isEmpty ? 'unknown' : r.paymentStatus)).toUpperCase();
  final period = getBillingPeriod(r.month, r.year);
  final online = _isOnline(r.paymentMethod);
  final hasUtr = r.transactionId != null && r.transactionId!.trim().isNotEmpty;
  final issued = DateFormat('d MMM y').format(issuedAt ?? DateTime.now());
  final desc = (r.description ?? '').trim();
  final doc = pw.Document(
    title: k.t('SVR Tuition fee receipt ${r.receiptNumber}'),
    author: 'SVR Tuition',
    creator: 'SVR Tuition',
    subject: k.t('Fee receipt · ${r.studentName} · $period'),
  );

  pw.Widget pair(pw.Widget a, pw.Widget b) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 8),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(child: a),
        pw.SizedBox(width: 8),
        pw.Expanded(child: b),
      ],
    ),
  );

  pw.Widget cell(String s, {bool head = false, bool bold = false, pw.TextAlign align = pw.TextAlign.left, PdfColor? color}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    child: k.text(s, head ? 8 : 10, color: color ?? (head ? Brand.gold : Brand.ink), bold: head || bold, letterSpacing: head ? 0.6 : null, align: align),
  );

  int? firstPage;
  doc.addPage(
    pw.MultiPage(
      pageTheme: k.pageTheme(),
      header: (ctx) {
        firstPage ??= ctx.pageNumber;
        return ctx.pageNumber == firstPage
            ? k.headerBand(
                subtitle: 'Fee Receipt',
                tagline: 'Tuition & Academic Mentorship',
                rightTitle: 'RECEIPT',
                rightLines: ['No. ${r.receiptNumber}', 'Issued $issued'],
              )
            : k.slimBand('Receipt ${r.receiptNumber}');
      },
      footer: (ctx) => k.footer(ctx, 'SVR Tuition · Receipt ${r.receiptNumber} · valid without signature'),
      build: (ctx) => [
        pw.SizedBox(height: 18),
        k.body(
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    k.text('RECEIVED FROM', 7.5, color: Brand.muted, bold: true, letterSpacing: 0.8),
                    pw.SizedBox(height: 3),
                    k.text(r.studentName, 16, bold: true, maxLines: 2),
                    if ((r.studentEmail ?? '').isNotEmpty) ...[pw.SizedBox(height: 2), k.text(r.studentEmail!, 9, color: Brand.muted)],
                  ],
                ),
              ),
              k.pill(statusLabel, _statusColor(status)),
            ],
          ),
        ),
        pw.SizedBox(height: 12),
        k.body(
          k.card(
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      k.text(status == 'paid' ? 'AMOUNT RECEIVED' : 'AMOUNT', 7.5, color: Brand.muted, bold: true, letterSpacing: 0.8),
                      pw.SizedBox(height: 4),
                      k.text(k.money(r.amountPaise, decimals: true), 26, bold: true),
                      pw.SizedBox(height: 4),
                      k.text(amountInWords(r.amountPaise), 9, color: Brand.body),
                    ],
                  ),
                ),
                pw.SizedBox(width: 12),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    k.text('FEE PERIOD', 7.5, color: Brand.muted, bold: true, letterSpacing: 0.8),
                    pw.SizedBox(height: 4),
                    k.text(period, 14, bold: true, align: pw.TextAlign.right),
                  ],
                ),
              ],
            ),
            fill: Brand.goldSoft,
            border: Brand.goldLight,
            padding: const pw.EdgeInsets.all(14),
          ),
        ),
        k.body(k.heading('Payment details')),
        k.body(
          pw.Column(
            children: [
              pair(
                k.tile('Paid on', formatReceiptDate(r.paidAt ?? r.createdAt)),
                k.tile('Payment mode', paymentMethodLabel(r.paymentMethod), sub: online ? 'UPI / bank transfer' : 'Received at the desk'),
              ),
              pair(
                k.tile('UTR / Transaction ID', hasUtr ? r.transactionId!.trim() : (online ? 'Not provided' : 'Not applicable (cash)')),
                k.tile('Receipt no.', r.receiptNumber, sub: (r.payerName ?? '').isNotEmpty ? 'Paid by ${r.payerName}' : null),
              ),
            ],
          ),
        ),
        k.body(k.heading('Particulars')),
        k.body(
          pw.Container(
            decoration: pw.BoxDecoration(
              borderRadius: pw.BorderRadius.circular(8),
              border: pw.Border.all(color: Brand.line, width: 0.8),
            ),
            child: pw.ClipRRect(
              horizontalRadius: 8,
              verticalRadius: 8,
              child: pw.Table(
                columnWidths: const {0: pw.FixedColumnWidth(28), 1: pw.FlexColumnWidth(3), 2: pw.FlexColumnWidth(1.6), 3: pw.FlexColumnWidth(1.6)},
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(color: Brand.black),
                    children: [
                      cell('#', head: true),
                      cell('PARTICULARS', head: true),
                      cell('FEE MONTH', head: true),
                      cell('AMOUNT', head: true, align: pw.TextAlign.right),
                    ],
                  ),
                  pw.TableRow(
                    verticalAlignment: pw.TableCellVerticalAlignment.middle,
                    children: [
                      cell('1'),
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            k.text('Tuition & academic mentoring', 10, bold: true),
                            if (desc.isNotEmpty && desc.toLowerCase() != 'tuition fee') ...[
                              pw.SizedBox(height: 2),
                              k.text(desc, 8, color: Brand.muted, maxLines: 3),
                            ],
                          ],
                        ),
                      ),
                      cell(period),
                      cell(k.money(r.amountPaise, decimals: true), align: pw.TextAlign.right),
                    ],
                  ),
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(
                      color: Brand.goldSoft,
                      border: pw.Border(top: pw.BorderSide(color: Brand.gold, width: 1)),
                    ),
                    children: [
                      cell(''),
                      cell(status == 'paid' ? 'Total received' : 'Total', bold: true),
                      cell(''),
                      cell(k.money(r.amountPaise, decimals: true), bold: true, align: pw.TextAlign.right, color: status == 'paid' ? Brand.good : Brand.ink),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        pw.SizedBox(height: 26),
        k.body(
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Expanded(
                child: k.text(
                  status == 'paid'
                      ? 'Received with thanks. This receipt confirms the fee for $period. Please keep it for your records.'
                      : 'This payment is $statusLabel. It is not a confirmation of fee received.',
                  8.5,
                  color: Brand.body,
                ),
              ),
              pw.SizedBox(width: 24),
              pw.SizedBox(
                width: 150,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(height: 0.8, color: Brand.ink),
                    pw.SizedBox(height: 4),
                    k.text('Accounts Desk', 9, bold: true),
                    k.text('SVR Tuition', 8, color: Brand.muted),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  return doc.save();
}
