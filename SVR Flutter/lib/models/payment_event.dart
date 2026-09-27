import 'enums.dart';
import 'json_helpers.dart';

class PaymentEvent {
  final String id;
  final String paymentId;
  /// Raw `event_type` string; see [eventType] for the parsed enum.
  final String eventTypeRaw;
  final PaymentStatus? oldStatus;
  final PaymentStatus? newStatus;
  /// Paise.
  final int amountChange;
  final Object? metadata;
  final String? createdBy;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const PaymentEvent({
    required this.id,
    required this.paymentId,
    required this.eventTypeRaw,
    this.oldStatus,
    this.newStatus,
    this.amountChange = 0,
    this.metadata,
    this.createdBy,
    this.createdAt,
    this.raw = const {},
  });

  PaymentEventType? get eventType => PaymentEventType.parse(eventTypeRaw);

  factory PaymentEvent.fromJson(Map<String, dynamic> j) => PaymentEvent(
        id: (j['id'] as String?) ?? '',
        paymentId: (j['payment_id'] as String?) ?? '',
        eventTypeRaw: (j['event_type'] as String?) ?? '',
        oldStatus: PaymentStatus.parse(j['old_status'] as String?),
        newStatus: PaymentStatus.parse(j['new_status'] as String?),
        amountChange: asInt(j['amount_change']) ?? 0,
        metadata: j['metadata'],
        createdBy: j['created_by'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'payment_id': paymentId,
        'event_type': eventTypeRaw,
        'old_status': oldStatus?.name,
        'new_status': newStatus?.name,
        'amount_change': amountChange,
        'metadata': metadata,
        'created_by': createdBy,
        'created_at': createdAt,
      };
}
