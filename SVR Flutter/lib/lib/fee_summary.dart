import '../models/payment.dart';
import 'date_utils.dart' show monthNames;
import 'payment_status.dart';
import 'share.dart' show toCsv;

String paymentStatusOf(Payment p) => (p.raw['status'] as String?) ?? p.status.name;

/// A UPI/GPay submission with a UTR or screenshot, waiting for a tutor or admin to approve it.
bool isAwaitingApproval(Payment p) => isPendingPaymentStatus(paymentStatusOf(p)) && ((p.proofUrl ?? '').isNotEmpty || (p.transactionId ?? '').isNotEmpty);

class FeeMonthSummary {
  final int collectedPaise;
  final int collectedCount;
  final int awaitingPaise;
  final int awaitingCount;
  /// Students with neither an approved payment nor one awaiting approval for the month.
  final int dueStudents;
  const FeeMonthSummary({required this.collectedPaise, required this.collectedCount, required this.awaitingPaise, required this.awaitingCount, required this.dueStudents});
}

/// One month of a tutor's collections, from payments already loaded (no extra query).
FeeMonthSummary summarizeFeeMonth(Iterable<Payment> payments, Iterable<String> studentIds, int month, int year) {
  var collected = 0, collectedCount = 0, awaiting = 0, awaitingCount = 0;
  final settled = <String>{};
  for (final p in payments) {
    if (p.month != month || p.year != year) continue;
    if (isPaidLikePaymentStatus(paymentStatusOf(p))) {
      collected += p.amount;
      collectedCount++;
      settled.add(p.studentId);
    } else if (isAwaitingApproval(p)) {
      awaiting += p.amount;
      awaitingCount++;
      settled.add(p.studentId);
    }
  }
  final due = studentIds.where((id) => !settled.contains(id)).length;
  return FeeMonthSummary(collectedPaise: collected, collectedCount: collectedCount, awaitingPaise: awaiting, awaitingCount: awaitingCount, dueStudents: due);
}

/// Fee ledger as CSV (amounts in rupees). [students] maps student id → (name, email).
String feeLedgerCsv(Iterable<Payment> payments, Map<String, ({String name, String email})> students) => toCsv(
      ['Student', 'Email', 'Month', 'Year', 'Amount (Rs)', 'Method', 'Status', 'Paid on', 'UTR', 'Verified'],
      [
        for (final p in payments)
          [
            students[p.studentId]?.name ?? 'Student',
            students[p.studentId]?.email ?? '',
            p.month != null && p.month! >= 1 && p.month! <= 12 ? monthNames[p.month! - 1] : '',
            p.year ?? '',
            (p.amount / 100).toStringAsFixed(p.amount % 100 == 0 ? 0 : 2),
            paymentMethodLabel(p.paymentMethod),
            formatPaymentStatusLabel(paymentStatusOf(p)),
            (p.paidAt ?? '').length >= 10 ? p.paidAt!.substring(0, 10) : '',
            p.transactionId ?? '',
            p.verifiedBy != null ? 'Yes' : 'No',
          ],
      ],
    );
