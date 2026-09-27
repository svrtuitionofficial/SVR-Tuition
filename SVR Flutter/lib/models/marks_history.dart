import 'json_helpers.dart';

class MarksHistory {
  final String id;
  final String marksId;
  final String examId;
  final String studentId;
  final double? oldScore;
  final double newScore;
  final String? oldRemarks;
  final String? newRemarks;
  final String changedBy;
  final String? changeReason;
  final String? changedAt;
  final Map<String, dynamic> raw;

  const MarksHistory({
    required this.id,
    required this.marksId,
    required this.examId,
    required this.studentId,
    this.oldScore,
    required this.newScore,
    this.oldRemarks,
    this.newRemarks,
    required this.changedBy,
    this.changeReason,
    this.changedAt,
    this.raw = const {},
  });

  factory MarksHistory.fromJson(Map<String, dynamic> j) => MarksHistory(
        id: (j['id'] as String?) ?? '',
        marksId: (j['marks_id'] as String?) ?? '',
        examId: (j['exam_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        oldScore: asDouble(j['old_score']),
        newScore: asDouble(j['new_score']) ?? 0,
        oldRemarks: j['old_remarks'] as String?,
        newRemarks: j['new_remarks'] as String?,
        changedBy: (j['changed_by'] as String?) ?? '',
        changeReason: j['change_reason'] as String?,
        changedAt: j['changed_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'marks_id': marksId,
        'exam_id': examId,
        'student_id': studentId,
        'old_score': oldScore,
        'new_score': newScore,
        'old_remarks': oldRemarks,
        'new_remarks': newRemarks,
        'changed_by': changedBy,
        'change_reason': changeReason,
        'changed_at': changedAt,
      };
}
