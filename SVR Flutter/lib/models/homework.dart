import 'enums.dart';
import 'json_helpers.dart';

class Homework {
  final String id;
  final String title;
  final String? description;
  final String batchId;
  final String? studentId;
  final String? dueDate;
  final String? fileUrl;
  final HomeworkType homeworkType;
  final String? createdBy;
  final bool isLocked;
  final bool autoLockAfterDue;
  final String? createdAt;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const Homework({
    required this.id,
    required this.title,
    this.description,
    required this.batchId,
    this.studentId,
    this.dueDate,
    this.fileUrl,
    this.homeworkType = HomeworkType.write,
    this.createdBy,
    this.isLocked = false,
    this.autoLockAfterDue = false,
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  factory Homework.fromJson(Map<String, dynamic> j) => Homework(
        id: (j['id'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        description: j['description'] as String?,
        batchId: (j['batch_id'] as String?) ?? '',
        studentId: j['student_id'] as String?,
        dueDate: j['due_date'] as String?,
        fileUrl: j['file_url'] as String?,
        homeworkType: HomeworkType.parse(j['homework_type'] as String?) ?? HomeworkType.write,
        createdBy: j['created_by'] as String?,
        isLocked: (j['is_locked'] as bool?) ?? false,
        autoLockAfterDue: (j['auto_lock_after_due'] as bool?) ?? false,
        createdAt: j['created_at'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'batch_id': batchId,
        'student_id': studentId,
        'due_date': dueDate,
        'file_url': fileUrl,
        'homework_type': homeworkType.name,
        'created_by': createdBy,
        'is_locked': isLocked,
        'auto_lock_after_due': autoLockAfterDue,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  /// `batch:batches(name)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
