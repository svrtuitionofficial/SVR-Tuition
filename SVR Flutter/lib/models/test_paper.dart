import 'enums.dart';
import 'json_helpers.dart';

class TestPaper {
  final String id;
  final String title;
  final String? description;
  final String? batchId;
  final String? studentId;
  final String fileUrl;
  final TestPaperType testType;
  final String testDate;
  final String? uploadedBy;
  final int? totalMarks;
  final bool isLocked;
  final String? lockedAt;
  final String? lockedBy;
  final int version;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const TestPaper({
    required this.id,
    required this.title,
    this.description,
    this.batchId,
    this.studentId,
    required this.fileUrl,
    this.testType = TestPaperType.tuition,
    required this.testDate,
    this.uploadedBy,
    this.totalMarks,
    this.isLocked = false,
    this.lockedAt,
    this.lockedBy,
    this.version = 1,
    this.createdAt,
    this.raw = const {},
  });

  factory TestPaper.fromJson(Map<String, dynamic> j) => TestPaper(
        id: (j['id'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        description: j['description'] as String?,
        batchId: j['batch_id'] as String?,
        studentId: j['student_id'] as String?,
        fileUrl: (j['file_url'] as String?) ?? '',
        testType: TestPaperType.parse(j['test_type'] as String?) ?? TestPaperType.tuition,
        testDate: (j['test_date'] as String?) ?? '',
        uploadedBy: j['uploaded_by'] as String?,
        totalMarks: asInt(j['total_marks']),
        isLocked: (j['is_locked'] as bool?) ?? false,
        lockedAt: j['locked_at'] as String?,
        lockedBy: j['locked_by'] as String?,
        version: asInt(j['version']) ?? 1,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'batch_id': batchId,
        'student_id': studentId,
        'file_url': fileUrl,
        'test_type': testType.name,
        'test_date': testDate,
        'uploaded_by': uploadedBy,
        if (totalMarks != null) 'total_marks': totalMarks,
        'is_locked': isLocked,
        'locked_at': lockedAt,
        'locked_by': lockedBy,
        'version': version,
        'created_at': createdAt,
      };

  /// `batch:batches(name)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
