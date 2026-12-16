import 'json_helpers.dart';

class TestSubmission {
  final String id;
  final String testPaperId;
  final String studentId;
  final String fileUrl;
  final String? fileName;
  final String? submittedAt;
  final String? grade;
  final String? feedback;
  final String? gradedBy;
  final String? gradedAt;
  final bool isLocked;
  final String? correctedFileUrl;
  final String? correctedFileName;
  final Map<String, dynamic> raw;

  const TestSubmission({
    required this.id,
    required this.testPaperId,
    required this.studentId,
    required this.fileUrl,
    this.fileName,
    this.submittedAt,
    this.grade,
    this.feedback,
    this.gradedBy,
    this.gradedAt,
    this.isLocked = false,
    this.correctedFileUrl,
    this.correctedFileName,
    this.raw = const {},
  });

  factory TestSubmission.fromJson(Map<String, dynamic> j) => TestSubmission(
        id: (j['id'] as String?) ?? '',
        testPaperId: (j['test_paper_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        fileUrl: (j['file_url'] as String?) ?? '',
        fileName: j['file_name'] as String?,
        submittedAt: j['submitted_at'] as String?,
        grade: j['grade'] as String?,
        feedback: j['feedback'] as String?,
        gradedBy: j['graded_by'] as String?,
        gradedAt: j['graded_at'] as String?,
        isLocked: (j['is_locked'] as bool?) ?? false,
        correctedFileUrl: j['corrected_file_url'] as String?,
        correctedFileName: j['corrected_file_name'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'test_paper_id': testPaperId,
        'student_id': studentId,
        'file_url': fileUrl,
        'file_name': fileName,
        'submitted_at': submittedAt,
        'grade': grade,
        'feedback': feedback,
        'graded_by': gradedBy,
        'graded_at': gradedAt,
        'is_locked': isLocked,
        'corrected_file_url': correctedFileUrl,
        'corrected_file_name': correctedFileName,
      };

  /// `student:profiles(...)` / `profiles:student_id(...)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);
}
