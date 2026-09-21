/// Pure receipt helpers from RN `components/payments/ReceiptSheet.tsx` (the sheet widget lives in components/).
library;

import 'package:intl/intl.dart';

import 'date_utils.dart';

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
  if (month == null || month == 0 || year == null || year == 0) return 'Tuition Fee';
  return '${DateFormat('MMMM').format(DateTime(year, month, 1))} $year';
}

String buildReceiptText(ReceiptData r) {
  final isOnline = r.paymentMethod != null && r.paymentMethod!.isNotEmpty && r.paymentMethod!.toLowerCase() != 'cash';
  final rupees = formatIndianNumber(r.amountPaise / 100);
  return [
    '========================================',
    '       SVR TUITION ACADEMY              ',
    '          FEE RECEIPT                   ',
    '========================================',
    'Receipt ID   : ${r.receiptNumber}',
    'Date & Time  : ${formatReceiptDate(r.paidAt ?? r.createdAt)}',
    'Student Name : ${r.studentName}',
    'Billing Month: ${getBillingPeriod(r.month, r.year)}',
    'Amount Paid  : ₹$rupees (${formatAmount(r.amountPaise)})',
    'Payment Mode : ${(r.paymentMethod ?? 'UPI').toUpperCase()}',
    if (isOnline && r.transactionId != null && r.transactionId!.isNotEmpty) 'Transaction  : ${r.transactionId}',
    'Status       : PAID ✓',
    '========================================',
    'Computer-Generated Receipt',
    'Thank you for your payment.',
  ].join('\n');
}

String buildReceiptHtml(ReceiptData r) {
  final rupees = formatIndianNumber(r.amountPaise / 100, minFractionDigits: 2, maxFractionDigits: 2);
  final isOnline = r.paymentMethod != null && r.paymentMethod!.isNotEmpty && r.paymentMethod!.toLowerCase() != 'cash';
  final billingMonth = getBillingPeriod(r.month, r.year);
  final paidDate = formatReceiptDate(r.paidAt ?? r.createdAt);
  final method = (r.paymentMethod == null || r.paymentMethod!.isEmpty ? 'UPI' : r.paymentMethod!).toUpperCase();
  final txn = (r.transactionId == null || r.transactionId!.isEmpty) ? 'N/A' : r.transactionId!;

  return '''

<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8" />
  <title>Receipt ${r.receiptNumber}</title>
  <style>
    body {
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
      color: #0f172a;
      margin: 0;
      padding: 36px 32px;
      background: #ffffff;
      font-size: 14px;
      line-height: 1.5;
    }
    .header {
      border-bottom: 2px solid #0f172a;
      padding-bottom: 16px;
      margin-bottom: 24px;
      display: flex;
      justify-content: space-between;
      align-items: flex-start;
    }
    .brand-title {
      font-size: 22px;
      font-weight: 800;
      color: #0f172a;
      letter-spacing: 0.5px;
      margin: 0;
    }
    .brand-sub {
      font-size: 12px;
      color: #64748b;
      margin-top: 2px;
    }
    .voucher-title {
      text-align: right;
    }
    .voucher-title h2 {
      margin: 0;
      font-size: 18px;
      font-weight: 700;
      color: #2563eb;
    }
    .voucher-no {
      font-family: monospace;
      font-size: 13px;
      font-weight: 700;
      color: #334155;
      margin-top: 4px;
    }
    .grid {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 16px;
      margin-bottom: 28px;
    }
    .card {
      border: 1px solid #e2e8f0;
      border-radius: 8px;
      padding: 12px 14px;
      background: #f8fafc;
    }
    .label {
      font-size: 11px;
      text-transform: uppercase;
      color: #64748b;
      font-weight: 700;
      letter-spacing: 0.5px;
      margin-bottom: 2px;
    }
    .val {
      font-size: 14px;
      font-weight: 700;
      color: #0f172a;
    }
    .subval {
      font-size: 12px;
      color: #64748b;
    }
    table {
      width: 100%;
      border-collapse: collapse;
      margin-bottom: 28px;
    }
    th {
      background: #f1f5f9;
      color: #334155;
      font-weight: 700;
      font-size: 12px;
      text-transform: uppercase;
      letter-spacing: 0.5px;
      padding: 10px 14px;
      text-align: left;
      border-top: 1px solid #cbd5e1;
      border-bottom: 1px solid #cbd5e1;
    }
    td {
      padding: 12px 14px;
      border-bottom: 1px solid #e2e8f0;
      font-size: 13px;
    }
    .total-row {
      font-weight: 800;
      background: #f8fafc;
    }
    .total-row td {
      border-top: 2px solid #0f172a;
      border-bottom: 2px solid #0f172a;
      font-size: 15px;
    }
    .footer {
      margin-top: 36px;
      border-top: 1px solid #e2e8f0;
      padding-top: 16px;
      display: flex;
      justify-content: space-between;
      align-items: flex-end;
    }
    .footer-note {
      font-size: 11px;
      color: #64748b;
      max-width: 360px;
    }
    .sign-box {
      text-align: right;
    }
    .sign-line {
      font-weight: 700;
      font-size: 12px;
      color: #0f172a;
    }
    .sign-desk {
      font-size: 11px;
      color: #64748b;
    }
  </style>
</head>
<body>
  <div class="header">
    <div>
      <h1 class="brand-title">SVR TUITION ACADEMY</h1>
      <div class="brand-sub">Academic Mentorship & Board Coaching</div>
    </div>
    <div class="voucher-title">
      <h2>FEE RECEIPT</h2>
      <div class="voucher-no">ID: ${r.receiptNumber}</div>
    </div>
  </div>

  <div class="grid">
    <div class="card">
      <div class="label">Student Name</div>
      <div class="val">${r.studentName}</div>
      ${r.studentEmail != null && r.studentEmail!.isNotEmpty ? '<div class="subval">${r.studentEmail}</div>' : ''}
    </div>
    <div class="card">
      <div class="label">Payment Date & Time</div>
      <div class="val">$paidDate</div>
      <div class="subval">Timestamp</div>
    </div>
    <div class="card">
      <div class="label">Payment Mode</div>
      <div class="val">$method</div>
      ${isOnline ? '<div class="subval">Online Banking / UPI</div>' : ''}
    </div>
    <div class="card">
      <div class="label">Transaction / UTR Reference</div>
      <div class="val" style="font-family: monospace;">$txn</div>
      <div class="subval">Status: Paid</div>
    </div>
  </div>

  <table>
    <thead>
      <tr>
        <th>Fee Particulars</th>
        <th style="text-align: center;">Billing Month</th>
        <th style="text-align: right;">Amount (INR)</th>
      </tr>
    </thead>
    <tbody>
      <tr>
        <td>
          <strong>Tuition & Academic Mentoring</strong>
        </td>
        <td style="text-align: center;">$billingMonth</td>
        <td style="text-align: right; font-weight: 700;">₹$rupees</td>
      </tr>
      <tr class="total-row">
        <td colspan="2">Amount Paid</td>
        <td style="text-align: right; color: #047857;">₹$rupees</td>
      </tr>
    </tbody>
  </table>

  <div class="footer">
    <div class="footer-note">
      This is a system-generated tuition fee receipt from SVR Tuition Academy. Valid for academic records.
    </div>
    <div class="sign-box">
      <div class="sign-line">Accounts Desk</div>
      <div class="sign-desk">SVR Tuition Academy</div>
    </div>
  </div>
</body>
</html>
  ''';
}
