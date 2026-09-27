import 'json_helpers.dart';

class Marks {
  final String id;
  final String examId;
  final String studentId;
  final double score;
  final String? remarks;
  final String? marksheetUrl;
  final String? marksheetFileName;
  final Object? marksheetPhotos;
  final String? gradedBy;
  final String? createdAt;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const Marks({
    required this.id,
    required this.examId,
    required this.studentId,
    required this.score,
    this.remarks,
    this.marksheetUrl,
    this.marksheetFileName,
    this.marksheetPhotos,
    this.gradedBy,
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  factory Marks.fromJson(Map<String, dynamic> j) => Marks(
        id: (j['id'] as String?) ?? '',
        examId: (j['exam_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        score: asDouble(j['score']) ?? 0,
        remarks: j['remarks'] as String?,
        marksheetUrl: j['marksheet_url'] as String?,
        marksheetFileName: j['marksheet_file_name'] as String?,
        marksheetPhotos: j['marksheet_photos'],
        gradedBy: j['graded_by'] as String?,
        createdAt: j['created_at'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'exam_id': examId,
        'student_id': studentId,
        'score': score,
        'remarks': remarks,
        'marksheet_url': marksheetUrl,
        'marksheet_file_name': marksheetFileName,
        'marksheet_photos': marksheetPhotos,
        'graded_by': gradedBy,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  /// `student:profiles!marks_student_id_fkey(full_name)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);

  /// `exam:exams(name, total_marks, ...)` / `exam:exam_id(...)` embed.
  Map<String, dynamic>? get exam => asMap(raw['exam'] ?? raw['exams']);
}
