import 'enums.dart';
import 'json_helpers.dart';

class Doubt {
  final String id;
  final String studentId;
  final String batchId;
  final String? subject;
  final String? chapter;
  final String question;
  final String? attachmentUrl;
  final String? attachmentName;
  final DoubtStatus status;
  final String? firstResponseAt;
  final String? resolvedAt;
  final String? resolvedBy;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const Doubt({
    required this.id,
    required this.studentId,
    required this.batchId,
    this.subject,
    this.chapter,
    required this.question,
    this.attachmentUrl,
    this.attachmentName,
    this.status = DoubtStatus.open,
    this.firstResponseAt,
    this.resolvedAt,
    this.resolvedBy,
    this.createdAt,
    this.raw = const {},
  });

  factory Doubt.fromJson(Map<String, dynamic> j) => Doubt(
        id: (j['id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        subject: j['subject'] as String?,
        chapter: j['chapter'] as String?,
        question: (j['question'] as String?) ?? '',
        attachmentUrl: j['attachment_url'] as String?,
        attachmentName: j['attachment_name'] as String?,
        status: DoubtStatus.parse(j['status'] as String?) ?? DoubtStatus.open,
        firstResponseAt: j['first_response_at'] as String?,
        resolvedAt: j['resolved_at'] as String?,
        resolvedBy: j['resolved_by'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'student_id': studentId,
        'batch_id': batchId,
        'subject': subject,
        'chapter': chapter,
        'question': question,
        'attachment_url': attachmentUrl,
        'attachment_name': attachmentName,
        'status': status.name,
        'first_response_at': firstResponseAt,
        'resolved_at': resolvedAt,
        'resolved_by': resolvedBy,
        'created_at': createdAt,
      };

  /// `student:profiles(...)` / `profiles:student_id(...)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);

  /// `batch:batches(name)` / `batches:batch_id(...)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
