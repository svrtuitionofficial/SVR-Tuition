import 'json_helpers.dart';

class Exam {
  final String id;
  final String name;
  final String? description;
  final String batchId;
  final String? category;
  final String examDate;
  final String? startTime;
  final String? endTime;
  final int totalMarks;
  final String? createdBy;
  final String? createdAt;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const Exam({
    required this.id,
    required this.name,
    this.description,
    required this.batchId,
    this.category,
    required this.examDate,
    this.startTime,
    this.endTime,
    this.totalMarks = 100,
    this.createdBy,
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  factory Exam.fromJson(Map<String, dynamic> j) => Exam(
        id: (j['id'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        description: j['description'] as String?,
        batchId: (j['batch_id'] as String?) ?? '',
        category: j['category'] as String?,
        examDate: (j['exam_date'] as String?) ?? '',
        startTime: j['start_time'] as String?,
        endTime: j['end_time'] as String?,
        totalMarks: asInt(j['total_marks']) ?? 100,
        createdBy: j['created_by'] as String?,
        createdAt: j['created_at'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'batch_id': batchId,
        'category': category,
        'exam_date': examDate,
        'start_time': startTime,
        'end_time': endTime,
        'total_marks': totalMarks,
        'created_by': createdBy,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  /// `batch:batches(name)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
