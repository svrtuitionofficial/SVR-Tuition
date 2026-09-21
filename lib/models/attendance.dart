import 'enums.dart';
import 'json_helpers.dart';

class Attendance {
  final String id;
  final String studentId;
  final String batchId;
  final String date;
  final AttendanceStatus status;
  final String? markedBy;
  final String? notes;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const Attendance({
    required this.id,
    required this.studentId,
    required this.batchId,
    required this.date,
    this.status = AttendanceStatus.present,
    this.markedBy,
    this.notes,
    this.createdAt,
    this.raw = const {},
  });

  factory Attendance.fromJson(Map<String, dynamic> j) => Attendance(
        id: (j['id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        date: (j['date'] as String?) ?? '',
        status: AttendanceStatus.parse(j['status'] as String?) ?? AttendanceStatus.present,
        markedBy: j['marked_by'] as String?,
        notes: j['notes'] as String?,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'student_id': studentId,
        'batch_id': batchId,
        'date': date,
        'status': status.name,
        'marked_by': markedBy,
        'notes': notes,
        'created_at': createdAt,
      };

  /// `student:profiles!attendance_student_id_fkey(full_name)` embed.
  Map<String, dynamic>? get student => asMap(raw['student'] ?? raw['profiles']);

  /// `batch:batches(name)` embed.
  Map<String, dynamic>? get batch => asMap(raw['batch'] ?? raw['batches']);
}
