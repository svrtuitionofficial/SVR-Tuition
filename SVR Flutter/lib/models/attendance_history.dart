import 'enums.dart';

class AttendanceHistory {
  final String id;
  final String attendanceId;
  final String studentId;
  final String batchId;
  final String date;
  final AttendanceStatus status;
  final AttendanceStatus? oldStatus;
  final String changedBy;
  final String? changeReason;
  final String? changedAt;
  final Map<String, dynamic> raw;

  const AttendanceHistory({
    required this.id,
    required this.attendanceId,
    required this.studentId,
    required this.batchId,
    required this.date,
    required this.status,
    this.oldStatus,
    required this.changedBy,
    this.changeReason,
    this.changedAt,
    this.raw = const {},
  });

  factory AttendanceHistory.fromJson(Map<String, dynamic> j) => AttendanceHistory(
        id: (j['id'] as String?) ?? '',
        attendanceId: (j['attendance_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        date: (j['date'] as String?) ?? '',
        status: AttendanceStatus.parse(j['status'] as String?) ?? AttendanceStatus.present,
        oldStatus: AttendanceStatus.parse(j['old_status'] as String?),
        changedBy: (j['changed_by'] as String?) ?? '',
        changeReason: j['change_reason'] as String?,
        changedAt: j['changed_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'attendance_id': attendanceId,
        'student_id': studentId,
        'batch_id': batchId,
        'date': date,
        'status': status.name,
        'old_status': oldStatus?.name,
        'changed_by': changedBy,
        'change_reason': changeReason,
        'changed_at': changedAt,
      };
}
