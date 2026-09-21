import 'json_helpers.dart';

class ParentStudent {
  final String id;
  final String parentId;
  final String studentId;
  final String relationship;
  final bool isPrimary;
  final bool canReceiveNotifications;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const ParentStudent({
    required this.id,
    required this.parentId,
    required this.studentId,
    this.relationship = 'parent',
    this.isPrimary = false,
    this.canReceiveNotifications = true,
    this.createdAt,
    this.raw = const {},
  });

  factory ParentStudent.fromJson(Map<String, dynamic> j) => ParentStudent(
        id: (j['id'] as String?) ?? '',
        parentId: (j['parent_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        relationship: (j['relationship'] as String?) ?? 'parent',
        isPrimary: (j['is_primary'] as bool?) ?? false,
        canReceiveNotifications: (j['can_receive_notifications'] as bool?) ?? true,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'parent_id': parentId,
        'student_id': studentId,
        'relationship': relationship,
        'is_primary': isPrimary,
        'can_receive_notifications': canReceiveNotifications,
        'created_at': createdAt,
      };

  /// `student:profiles(...)` / `profiles:student_id(...)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);
}
