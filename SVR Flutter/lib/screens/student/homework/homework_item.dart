import '../../../models/models.dart';

/// `{ id, name, subject }` batch projection used by the student homework list.
class BatchLite {
  final String id;
  final String name;
  final String? subject;
  const BatchLite({required this.id, required this.name, this.subject});

  factory BatchLite.fromJson(Map<String, dynamic> j) => BatchLite(id: (j['id'] as String?) ?? '', name: (j['name'] as String?) ?? '', subject: j['subject'] as String?);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subject': subject};
}

/// Student-side submission row (+ offline queue flags).
class Submission {
  final String id;
  final String homeworkId;
  final String? fileUrl;
  final String submittedAt;
  final String? grade;
  final String? feedback;
  final String? correctedFileUrl;
  final String? correctedFileName;
  final bool isPending;
  final bool isFailed;
  const Submission({
    required this.id,
    required this.homeworkId,
    this.fileUrl,
    required this.submittedAt,
    this.grade,
    this.feedback,
    this.correctedFileUrl,
    this.correctedFileName,
    this.isPending = false,
    this.isFailed = false,
  });

  factory Submission.fromJson(Map<String, dynamic> j) => Submission(
        id: (j['id'] as String?) ?? '',
        homeworkId: (j['homework_id'] as String?) ?? '',
        fileUrl: j['file_url'] as String?,
        submittedAt: (j['submitted_at'] as String?) ?? '',
        grade: j['grade'] as String?,
        feedback: j['feedback'] as String?,
        correctedFileUrl: j['corrected_file_url'] as String?,
        correctedFileName: j['corrected_file_name'] as String?,
        isPending: (j['is_pending'] as bool?) ?? false,
        isFailed: (j['is_failed'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'homework_id': homeworkId,
        'file_url': fileUrl,
        'submitted_at': submittedAt,
        'grade': grade,
        'feedback': feedback,
        'corrected_file_url': correctedFileUrl,
        'corrected_file_name': correctedFileName,
        'is_pending': isPending,
        'is_failed': isFailed,
      };
}

/// RN `HomeworkItem = Homework & { batch?, submission? }`.
class HomeworkItem {
  final Homework hw;
  final BatchLite? batch;
  final Submission? submission;
  const HomeworkItem({required this.hw, this.batch, this.submission});

  String get id => hw.id;
  String get title => hw.title;
  String? get description => hw.description;
  String get batchId => hw.batchId;
  String? get dueDate => hw.dueDate;
  String? get fileUrl => hw.fileUrl;
  bool get write => hw.homeworkType == HomeworkType.write;
  bool get study => hw.homeworkType == HomeworkType.study;

  HomeworkItem withSubmission(Submission? s) => HomeworkItem(hw: hw, batch: batch, submission: s);

  factory HomeworkItem.fromJson(Map<String, dynamic> j) => HomeworkItem(
        hw: Homework.fromJson(Map<String, dynamic>.from(j['homework'] as Map)),
        batch: j['batch'] is Map ? BatchLite.fromJson(Map<String, dynamic>.from(j['batch'] as Map)) : null,
        submission: j['submission'] is Map ? Submission.fromJson(Map<String, dynamic>.from(j['submission'] as Map)) : null,
      );

  Map<String, dynamic> toJson() => {'homework': hw.toJson(), 'batch': batch?.toJson(), 'submission': submission?.toJson()};
}
