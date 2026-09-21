import 'json_helpers.dart';

class BatchTutor {
  final String id;
  final String batchId;
  final String tutorId;
  final bool isPrimary;
  final String? assignedAt;
  final Map<String, dynamic> raw;

  const BatchTutor({
    required this.id,
    required this.batchId,
    required this.tutorId,
    this.isPrimary = false,
    this.assignedAt,
    this.raw = const {},
  });

  factory BatchTutor.fromJson(Map<String, dynamic> j) => BatchTutor(
        id: (j['id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        tutorId: (j['tutor_id'] as String?) ?? '',
        isPrimary: (j['is_primary'] as bool?) ?? false,
        assignedAt: j['assigned_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'tutor_id': tutorId,
        'is_primary': isPrimary,
        'assigned_at': assignedAt,
      };

  /// `batch:batches(...)` or `batches:batch_id(...)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);

  /// `profiles(full_name)` embed.
  Map<String, dynamic>? get tutor => asMap(raw['tutor'] ?? raw['profiles']);
}
