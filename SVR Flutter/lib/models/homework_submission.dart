import 'json_helpers.dart';

class HomeworkSubmission {
  final String id;
  final String homeworkId;
  final String studentId;
  final String? fileUrl;
  final String? submittedAt;
  final String? grade;
  final String? feedback;
  final String? gradedBy;
  final String? gradedAt;
  final bool isLocked;
  final Map<String, dynamic> raw;

  const HomeworkSubmission({
    required this.id,
    required this.homeworkId,
    required this.studentId,
    this.fileUrl,
    this.submittedAt,
    this.grade,
    this.feedback,
    this.gradedBy,
    this.gradedAt,
    this.isLocked = false,
    this.raw = const {},
  });

  factory HomeworkSubmission.fromJson(Map<String, dynamic> j) => HomeworkSubmission(
        id: (j['id'] as String?) ?? '',
        homeworkId: (j['homework_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        fileUrl: j['file_url'] as String?,
        submittedAt: j['submitted_at'] as String?,
        grade: j['grade'] as String?,
        feedback: j['feedback'] as String?,
        gradedBy: j['graded_by'] as String?,
        gradedAt: j['graded_at'] as String?,
        isLocked: (j['is_locked'] as bool?) ?? false,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'homework_id': homeworkId,
        'student_id': studentId,
        'file_url': fileUrl,
        'submitted_at': submittedAt,
        'grade': grade,
        'feedback': feedback,
        'graded_by': gradedBy,
        'graded_at': gradedAt,
        'is_locked': isLocked,
      };

  /// `student:profiles(...)` / `profiles:student_id(...)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);

  /// `homework:homework_id(...)` embed.
  Map<String, dynamic>? get homework => asMap(raw['homework']);
}
