import 'json_helpers.dart';

class Enrollment {
  final String id;
  final String studentId;
  final String batchId;
  final String? enrolledAt;
  final bool isActive;
  final Map<String, dynamic> raw;

  const Enrollment({
    required this.id,
    required this.studentId,
    required this.batchId,
    this.enrolledAt,
    this.isActive = true,
    this.raw = const {},
  });

  factory Enrollment.fromJson(Map<String, dynamic> j) => Enrollment(
        id: (j['id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        enrolledAt: j['enrolled_at'] as String?,
        isActive: (j['is_active'] as bool?) ?? true,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'student_id': studentId,
        'batch_id': batchId,
        'enrolled_at': enrolledAt,
        'is_active': isActive,
      };

  /// `batch:batches(...)` or `batches:batch_id(...)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);

  /// `student:profiles(...)` / `profiles:student_id(...)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);
}
