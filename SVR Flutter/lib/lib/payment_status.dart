/// Canonical DB statuses: 'pending' | 'paid' | 'failed' | 'refunded'.
/// Input may be any string (legacy 'confirmed' / 'rejected'), or null.
library;

/// Converts legacy status values to canonical DB-backed statuses.
String? normalizePaymentStatus(Object? status) {
  if (status is! String) return null;
  switch (status.trim().toLowerCase()) {
    case 'paid':
    case 'confirmed':
      return 'paid';
    case 'failed':
    case 'rejected':
      return 'failed';
    case 'pending':
      return 'pending';
    case 'refunded':
      return 'refunded';
    default:
      return null;
  }
}

/// Payment verification may only move pending payments to paid/failed.
String? normalizeVerificationStatus(Object? status) {
  final normalized = normalizePaymentStatus(status);
  if (normalized == 'paid' || normalized == 'failed') return normalized;
  return null;
}

/// Admin manual records may set any canonical status.
String? normalizeAdminRecordStatus(Object? status) {
  final normalized = normalizePaymentStatus(status);
  if (normalized == null) return null;
  if (normalized == 'pending' || normalized == 'paid' || normalized == 'failed' || normalized == 'refunded') return normalized;
  return null;
}

bool isPaidLikePaymentStatus(Object? status) => normalizePaymentStatus(status) == 'paid';

bool isPendingPaymentStatus(Object? status) => normalizePaymentStatus(status) == 'pending';

/// How a fee was paid, as families and staff read it ("Cash" / "GPay" / "UPI" / "Offline"). Missing = UPI, the
/// default the backend writes for student/parent submissions.
String paymentMethodLabel(Object? method) => switch (method is String ? method.trim().toLowerCase() : '') {
      'gpay' => 'GPay',
      'cash' => 'Cash',
      'upi' || '' => 'UPI',
      'offline' => 'Offline',
      final m => m[0].toUpperCase() + m.substring(1),
    };

String formatPaymentStatusLabel(Object? status) {
  final normalized = normalizePaymentStatus(status);
  if (normalized == null) {
    if (status is! String || status.trim().isEmpty) return 'Unknown';
    return status[0].toUpperCase() + status.substring(1);
  }
  return normalized[0].toUpperCase() + normalized.substring(1);
}
