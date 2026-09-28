/// UPI Payment Integration for SVR Tuition (ported from web src/lib/upi-payment.ts)
/// Direct UPI deep linking — GPay first, generic upi:// chooser as fallback.
library;

import 'dart:io';
import 'dart:math';

import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/storage.dart';

class UpiConfig {
  static const merchantId = '9344628724@ybl';
  static const merchantPhone = '9344628724';
  static const merchantName = 'SVR Tuition';
  static const currency = 'INR';
}

class UpiAccount {
  final String id;
  final String label;
  final String upiId;
  final String phone;
  final String merchantName;
  final bool? isDefault;
  const UpiAccount({required this.id, required this.label, required this.upiId, required this.phone, required this.merchantName, this.isDefault});

  factory UpiAccount.fromJson(Map<String, dynamic> j) => UpiAccount(
        id: (j['id'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        upiId: (j['upiId'] ?? '').toString(),
        phone: (j['phone'] ?? '').toString(),
        merchantName: (j['merchantName'] ?? '').toString(),
        isDefault: j['isDefault'] as bool?,
      );
  Map<String, dynamic> toJson() => {'id': id, 'label': label, 'upiId': upiId, 'phone': phone, 'merchantName': merchantName, if (isDefault != null) 'isDefault': isDefault};
}

class PaymentGatewaysConfig {
  final List<UpiAccount> accounts;
  const PaymentGatewaysConfig({required this.accounts});
  factory PaymentGatewaysConfig.fromJson(Map<String, dynamic> j) =>
      PaymentGatewaysConfig(accounts: ((j['accounts'] as List?) ?? const []).map((a) => UpiAccount.fromJson((a as Map).cast<String, dynamic>())).toList());
}

const defaultUpiAccounts = <UpiAccount>[
  UpiAccount(id: 'primary', label: 'Primary UPI (PhonePe / YBL)', upiId: '9344628724@ybl', phone: '9344628724', merchantName: 'SVR Tuition', isDefault: true),
  UpiAccount(id: 'backup', label: 'Backup UPI (Paytm / GPay)', upiId: '9344628724@paytm', phone: '9344628724', merchantName: 'SVR Tuition', isDefault: false),
];

const defaultUpiConfig = PaymentGatewaysConfig(accounts: defaultUpiAccounts);

const upiConfigSettingKey = 'payment_upi_config';

class PaymentDetails {
  final double amount; // rupees
  final String studentId;
  final String studentName;
  final String description;
  final int? month;
  final int? year;
  /// UPI note (`tn`) override, e.g. [upiReference]; default `Fee payment - <description>`.
  final String? note;
  const PaymentDetails({required this.amount, required this.studentId, required this.studentName, required this.description, this.month, this.year, this.note});
}

class GPayDeepLinkOptions {
  final double? amountRupees;
  final String? transactionNote;
  const GPayDeepLinkOptions({this.amountRupees, this.transactionNote});
}

/// Short, stable per-student code ("3F2A9C") carried in the UPI note so it lands in the bank narration.
String upiRefCode(String studentId) {
  final a = studentId.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  return a.length > 6 ? a.substring(0, 6) : a;
}

/// UPI note for a fee: "SVR 3F2A9C Sep 26" (period left out when unknown). The bank statement matcher
/// (`statement_match.dart`) looks for "SVR <code>" in the narration.
String upiReference({required String studentId, int? month, int? year}) {
  final period = month != null && month >= 1 && month <= 12 && year != null && year > 0 ? ' ${DateFormat('MMM yy').format(DateTime(year, month))}' : '';
  return 'SVR ${upiRefCode(studentId)}$period';
}

/// GPay/PhonePe decline P2P intents whose note carries symbols or runs long on some banks: keep letters,
/// digits, space, `- . /`, max 50 chars.
String upiNote(String s) {
  final t = s.replaceAll(RegExp(r'[^A-Za-z0-9 .\-/]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > 50 ? t.substring(0, 50).trim() : t;
}

String _params(Map<String, String> entries) => entries.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}').join('&');

String _pa(UpiAccount? a) => a?.upiId.trim().isNotEmpty == true ? a!.upiId.trim() : UpiConfig.merchantId;
String _pn(UpiAccount? a) => a?.merchantName.trim().isNotEmpty == true ? a!.merchantName.trim() : UpiConfig.merchantName;

// P2P-safe on purpose: the fee account is a personal VPA, so only pa/pn/am/cu/tn. Merchant params
// (mc, tr, tid, url, mode, purpose, sign) make GPay/PhonePe reject a non-merchant payee.
Map<String, String> _payParams(PaymentDetails payment, UpiAccount? account) =>
    {'pa': _pa(account), 'pn': _pn(account), 'am': payment.amount.toStringAsFixed(2), 'cu': UpiConfig.currency, 'tn': upiNote(payment.note ?? 'Fee payment - ${payment.description}')};

Map<String, String> _optParams(GPayDeepLinkOptions options, UpiAccount? account) {
  final p = <String, String>{'pa': _pa(account), 'pn': _pn(account), 'cu': UpiConfig.currency, 'tn': upiNote(options.transactionNote?.isNotEmpty == true ? options.transactionNote! : 'Fee payment - SVR Tuition')};
  final am = options.amountRupees;
  if (am != null && am > 0) p['am'] = am.toStringAsFixed(2);
  return p;
}

String generateUPILink(PaymentDetails payment, [UpiAccount? account]) => 'upi://pay?${_params(_payParams(payment, account))}';

String generateGPayLink(PaymentDetails payment, [UpiAccount? account]) => 'gpay://upi/pay?${_params(_payParams(payment, account))}';

String buildGPayDeepLink([GPayDeepLinkOptions options = const GPayDeepLinkOptions(), UpiAccount? account]) => 'gpay://upi/pay?${_params(_optParams(options, account))}';

String generatePhonePeLink(PaymentDetails payment, [UpiAccount? account]) => 'phonepe://pay?${_params(_payParams(payment, account))}';

String buildPhonePeDeepLink([GPayDeepLinkOptions options = const GPayDeepLinkOptions(), UpiAccount? account]) => 'phonepe://pay?${_params(_optParams(options, account))}';

String generatePaytmLink(PaymentDetails payment, [UpiAccount? account]) => 'paytmmp://pay?${_params(_payParams(payment, account))}';

String buildPaytmDeepLink([GPayDeepLinkOptions options = const GPayDeepLinkOptions(), UpiAccount? account]) => 'paytmmp://pay?${_params(_optParams(options, account))}';

String buildGenericUpiLink([GPayDeepLinkOptions options = const GPayDeepLinkOptions(), UpiAccount? account]) => 'upi://pay?${_params(_optParams(options, account))}';

String formatINR(num amount) => '₹${NumberFormat.decimalPattern('en_IN').format(amount.round())}';

String generateTransactionRef() {
  final timestamp = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final r = Random();
  final random = List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
  return 'SVR$timestamp$random'.toUpperCase();
}

String getMobilePlatform() => Platform.isIOS
    ? 'ios'
    : Platform.isAndroid
        ? 'android'
        : 'other';

/// Whether an app claims this deep-link scheme (needs the scheme in the manifest `<queries>` on Android 11+).
Future<bool> isUpiAppInstalled(String link) async {
  try {
    return await canLaunchUrl(Uri.parse(link));
  } catch (_) {
    return false;
  }
}

/// Open a UPI deep link (replaces `window.location.href = gpay://…`).
/// Tries the GPay scheme, then the generic upi:// app chooser. Returns false if nothing opened.
Future<bool> openUpiLink(String gpayLink) async {
  final generic = gpayLink.replaceFirst(RegExp(r'^gpay://upi/pay'), 'upi://pay');
  for (final url in [gpayLink, generic]) {
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) return true;
    } catch (_) {
      // try next scheme
    }
  }
  return false;
}

Future<bool> openUPIPayment(PaymentDetails payment) => openUpiLink(generateGPayLink(payment));

enum PaymentVerificationStatus { pending, awaitingConfirmation, paid, failed }

class ManualPaymentConfirmation {
  final String paymentId;
  final String transactionId;
  final double amount;
  final DateTime paidAt;
  final String? screenshot;
  final String? confirmedBy;
  const ManualPaymentConfirmation({required this.paymentId, required this.transactionId, required this.amount, required this.paidAt, this.screenshot, this.confirmedBy});
}

/* ---------------------------------------------------------------------------------------------
   Process-death safety: Android may kill the app while PhonePe/GPay/Paytm is in front (common on
   2-3 GB phones). Persist only what is needed to reopen the same bill: no UTR, no proof, no PII.
---------------------------------------------------------------------------------------------- */
class PendingUpiMonth {
  final int month;
  final int year;
  final int amountPaise;
  const PendingUpiMonth({required this.month, required this.year, required this.amountPaise});
  Map<String, dynamic> toJson() => {'month': month, 'year': year, 'amountPaise': amountPaise};
  factory PendingUpiMonth.fromJson(Map<String, dynamic> j) => PendingUpiMonth(month: (j['month'] as num).toInt(), year: (j['year'] as num).toInt(), amountPaise: (j['amountPaise'] as num).toInt());
}

class PendingUpiTarget {
  final String? paymentId;
  final int? month;
  final int? year;
  final List<PendingUpiMonth>? monthsList;
  final int amountPaise;
  final String label;
  const PendingUpiTarget({this.paymentId, this.month, this.year, this.monthsList, required this.amountPaise, required this.label});

  Map<String, dynamic> toJson() => {
        'paymentId': paymentId,
        'month': month,
        'year': year,
        if (monthsList != null) 'monthsList': monthsList!.map((m) => m.toJson()).toList(),
        'amountPaise': amountPaise,
        'label': label,
      };
  factory PendingUpiTarget.fromJson(Map<String, dynamic> j) => PendingUpiTarget(
        paymentId: j['paymentId'] as String?,
        month: (j['month'] as num?)?.toInt(),
        year: (j['year'] as num?)?.toInt(),
        monthsList: (j['monthsList'] as List?)?.map((m) => PendingUpiMonth.fromJson((m as Map).cast<String, dynamic>())).toList(),
        amountPaise: (j['amountPaise'] as num?)?.toInt() ?? 0,
        label: (j['label'] ?? '').toString(),
      );
}

class PendingUpi {
  final String studentId;
  final PendingUpiTarget target;
  final String paidAmount;
  final int accountIndex;
  final int at;
  const PendingUpi({required this.studentId, required this.target, required this.paidAmount, required this.accountIndex, required this.at});

  Map<String, dynamic> toJson() => {'studentId': studentId, 'target': target.toJson(), 'paidAmount': paidAmount, 'accountIndex': accountIndex, 'at': at};
  factory PendingUpi.fromJson(Map<String, dynamic> j) => PendingUpi(
        studentId: (j['studentId'] ?? '').toString(),
        target: PendingUpiTarget.fromJson((j['target'] as Map).cast<String, dynamic>()),
        paidAmount: (j['paidAmount'] ?? '').toString(),
        accountIndex: (j['accountIndex'] as num?)?.toInt() ?? 0,
        at: (j['at'] as num?)?.toInt() ?? 0,
      );
}

const _pendingUpiKey = 'svr:pending-upi';
const _pendingUpiTtlMs = 2 * 60 * 60 * 1000;

Future<void> savePendingUpi({required String studentId, required PendingUpiTarget target, required String paidAmount, required int accountIndex}) =>
    Storage.setJSON(_pendingUpiKey, PendingUpi(studentId: studentId, target: target, paidAmount: paidAmount, accountIndex: accountIndex, at: DateTime.now().millisecondsSinceEpoch).toJson());

Future<void> clearPendingUpi() => Storage.remove(_pendingUpiKey);

Future<PendingUpi?> _readPending() async {
  final j = await Storage.getJSON<Map<String, dynamic>?>(_pendingUpiKey, null);
  if (j == null) return null;
  try {
    return PendingUpi.fromJson(j);
  } catch (_) {
    return null;
  }
}

/// The unfinished UPI payment for this student, if one was started in the last 2 hours.
Future<PendingUpi?> getPendingUpi(String? studentId) async {
  if (studentId == null || studentId.isEmpty) return null;
  final p = await _readPending();
  if (p == null || DateTime.now().millisecondsSinceEpoch - p.at > _pendingUpiTtlMs) {
    if (p != null) await clearPendingUpi();
    return null;
  }
  return p.studentId == studentId ? p : null;
}

/// Any unexpired pending UPI payment on this device (studentId check happens on the Payments screen).
Future<bool> hasPendingUpi() async {
  final p = await _readPending();
  return p != null && DateTime.now().millisecondsSinceEpoch - p.at <= _pendingUpiTtlMs;
}
