import 'json_helpers.dart';

class Quiz {
  final String id;
  final String batchId;
  final String? examId;
  final String title;
  final String? description;
  final List<dynamic> questions;
  final int durationMinutes;
  final int maxScore;
  final bool isPublished;
  final String createdBy;
  final String? createdAt;
  final List<String>? studentIds;
  final Map<String, dynamic> raw;

  const Quiz({
    required this.id,
    required this.batchId,
    this.examId,
    required this.title,
    this.description,
    this.questions = const [],
    this.durationMinutes = 0,
    this.maxScore = 0,
    this.isPublished = false,
    this.createdBy = '',
    this.createdAt,
    this.studentIds,
    this.raw = const {},
  });

  factory Quiz.fromJson(Map<String, dynamic> j) => Quiz(
        id: (j['id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        examId: j['exam_id'] as String?,
        title: (j['title'] as String?) ?? '',
        description: j['description'] as String?,
        questions: asList(j['questions']) ?? const [],
        durationMinutes: asInt(j['duration_minutes']) ?? 0,
        maxScore: asInt(j['max_score']) ?? 0,
        isPublished: (j['is_published'] as bool?) ?? false,
        createdBy: (j['created_by'] as String?) ?? '',
        createdAt: j['created_at'] as String?,
        studentIds: asStringList(j['student_ids']),
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'exam_id': examId,
        'title': title,
        'description': description,
        'questions': questions,
        'duration_minutes': durationMinutes,
        'max_score': maxScore,
        'is_published': isPublished,
        'created_by': createdBy,
        'created_at': createdAt,
        'student_ids': studentIds,
      };

  /// `batch:batches(name)` / `batches:batch_id(...)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
