import 'json_helpers.dart';

class AnalyticsDaily {
  final String id;
  final String date;
  final int totalStudents;
  final int activeStudents;
  final int totalTutors;
  final int activeTutors;
  final int totalBatches;
  final int activeBatches;
  final double? attendanceRate;
  /// Paise.
  final int paymentsCollected;
  /// Paise.
  final int paymentsPending;
  final int newEnrollments;
  final int homeworkSubmitted;
  final int testsTaken;
  final int messagesSent;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const AnalyticsDaily({
    required this.id,
    required this.date,
    this.totalStudents = 0,
    this.activeStudents = 0,
    this.totalTutors = 0,
    this.activeTutors = 0,
    this.totalBatches = 0,
    this.activeBatches = 0,
    this.attendanceRate,
    this.paymentsCollected = 0,
    this.paymentsPending = 0,
    this.newEnrollments = 0,
    this.homeworkSubmitted = 0,
    this.testsTaken = 0,
    this.messagesSent = 0,
    this.createdAt,
    this.raw = const {},
  });

  factory AnalyticsDaily.fromJson(Map<String, dynamic> j) => AnalyticsDaily(
        id: (j['id'] as String?) ?? '',
        date: (j['date'] as String?) ?? '',
        totalStudents: asInt(j['total_students']) ?? 0,
        activeStudents: asInt(j['active_students']) ?? 0,
        totalTutors: asInt(j['total_tutors']) ?? 0,
        activeTutors: asInt(j['active_tutors']) ?? 0,
        totalBatches: asInt(j['total_batches']) ?? 0,
        activeBatches: asInt(j['active_batches']) ?? 0,
        attendanceRate: asDouble(j['attendance_rate']),
        paymentsCollected: asInt(j['payments_collected']) ?? 0,
        paymentsPending: asInt(j['payments_pending']) ?? 0,
        newEnrollments: asInt(j['new_enrollments']) ?? 0,
        homeworkSubmitted: asInt(j['homework_submitted']) ?? 0,
        testsTaken: asInt(j['tests_taken']) ?? 0,
        messagesSent: asInt(j['messages_sent']) ?? 0,
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'total_students': totalStudents,
        'active_students': activeStudents,
        'total_tutors': totalTutors,
        'active_tutors': activeTutors,
        'total_batches': totalBatches,
        'active_batches': activeBatches,
        'attendance_rate': attendanceRate,
        'payments_collected': paymentsCollected,
        'payments_pending': paymentsPending,
        'new_enrollments': newEnrollments,
        'homework_submitted': homeworkSubmitted,
        'tests_taken': testsTaken,
        'messages_sent': messagesSent,
        'created_at': createdAt,
      };
}
