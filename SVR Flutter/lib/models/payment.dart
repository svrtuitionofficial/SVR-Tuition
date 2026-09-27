import 'enums.dart';
import 'json_helpers.dart';

class Payment {
  final String id;
  final String studentId;
  /// Paise.
  final int amount;
  final String currency;
  final String? stripePaymentId;
  final String? stripeSessionId;
  final String? paymentMethod;
  final String? transactionId;
  final PaymentStatus status;
  final String? description;
  final int? month;
  final int? year;
  final String? dueDate;
  final String? paidAt;
  final int gracePeriodDays;
  final bool isOverdue;
  final String? overdueAt;
  final String? reminderSentAt;
  final String? waivedBy;
  final String? waivedAt;
  final String? waivedReason;
  final String? paidBy;
  final String? referenceId;
  final String? verifiedBy;
  final String? verifiedAt;
  final String? notes;
  final String? proofUrl;
  final String? createdAt;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const Payment({
    required this.id,
    required this.studentId,
    required this.amount,
    this.currency = 'INR',
    this.stripePaymentId,
    this.stripeSessionId,
    this.paymentMethod,
    this.transactionId,
    this.status = PaymentStatus.pending,
    this.description,
    this.month,
    this.year,
    this.dueDate,
    this.paidAt,
    this.gracePeriodDays = 0,
    this.isOverdue = false,
    this.overdueAt,
    this.reminderSentAt,
    this.waivedBy,
    this.waivedAt,
    this.waivedReason,
    this.paidBy,
    this.referenceId,
    this.verifiedBy,
    this.verifiedAt,
    this.notes,
    this.proofUrl,
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  factory Payment.fromJson(Map<String, dynamic> j) => Payment(
        id: (j['id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        amount: asInt(j['amount']) ?? 0,
        currency: (j['currency'] as String?) ?? 'INR',
        stripePaymentId: j['stripe_payment_id'] as String?,
        stripeSessionId: j['stripe_session_id'] as String?,
        paymentMethod: j['payment_method'] as String?,
        transactionId: j['transaction_id'] as String?,
        status: PaymentStatus.parse(j['status'] as String?) ?? PaymentStatus.pending,
        description: j['description'] as String?,
        month: asInt(j['month']),
        year: asInt(j['year']),
        dueDate: j['due_date'] as String?,
        paidAt: j['paid_at'] as String?,
        gracePeriodDays: asInt(j['grace_period_days']) ?? 0,
        isOverdue: (j['is_overdue'] as bool?) ?? false,
        overdueAt: j['overdue_at'] as String?,
        reminderSentAt: j['reminder_sent_at'] as String?,
        waivedBy: j['waived_by'] as String?,
        waivedAt: j['waived_at'] as String?,
        waivedReason: j['waived_reason'] as String?,
        paidBy: j['paid_by'] as String?,
        referenceId: j['reference_id'] as String?,
        verifiedBy: j['verified_by'] as String?,
        verifiedAt: j['verified_at'] as String?,
        notes: j['notes'] as String?,
        proofUrl: j['proof_url'] as String?,
        createdAt: j['created_at'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'student_id': studentId,
        'amount': amount,
        'currency': currency,
        'stripe_payment_id': stripePaymentId,
        'stripe_session_id': stripeSessionId,
        'payment_method': paymentMethod,
        'transaction_id': transactionId,
        'status': status.name,
        'description': description,
        'month': month,
        'year': year,
        'due_date': dueDate,
        'paid_at': paidAt,
        'grace_period_days': gracePeriodDays,
        'is_overdue': isOverdue,
        'overdue_at': overdueAt,
        'reminder_sent_at': reminderSentAt,
        'waived_by': waivedBy,
        'waived_at': waivedAt,
        'waived_reason': waivedReason,
        'paid_by': paidBy,
        'reference_id': referenceId,
        'verified_by': verifiedBy,
        'verified_at': verifiedAt,
        'notes': notes,
        'proof_url': proofUrl,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  /// `student:profiles!payments_student_id_fkey(full_name, email)` / `profiles:student_id(...)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);
}
