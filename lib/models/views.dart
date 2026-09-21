/// Postgres views: `overdue_payments`, `student_payment_summary`, `batch_attendance_summary`.
library;

import 'enums.dart';
import 'json_helpers.dart';

class OverduePayment {
  final String id;
  final String studentId;
  /// Paise.
  final int amount;
  final PaymentStatus status;
  final String dueDate;
  final String? studentName;
  final String studentEmail;
  final String? studentPhone;
  final int daysOverdue;
  final Map<String, dynamic> raw;

  const OverduePayment({
    required this.id,
    required this.studentId,
    required this.amount,
    this.status = PaymentStatus.pending,
    required this.dueDate,
    this.studentName,
    required this.studentEmail,
    this.studentPhone,
    this.daysOverdue = 0,
    this.raw = const {},
  });

  factory OverduePayment.fromJson(Map<String, dynamic> j) => OverduePayment(
        id: (j['id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        amount: asInt(j['amount']) ?? 0,
        status: PaymentStatus.parse(j['status'] as String?) ?? PaymentStatus.pending,
        dueDate: (j['due_date'] as String?) ?? '',
        studentName: j['student_name'] as String?,
        studentEmail: (j['student_email'] as String?) ?? '',
        studentPhone: j['student_phone'] as String?,
        daysOverdue: asInt(j['days_overdue']) ?? 0,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'student_id': studentId,
        'amount': amount,
        'status': status.name,
        'due_date': dueDate,
        'student_name': studentName,
        'student_email': studentEmail,
        'student_phone': studentPhone,
        'days_overdue': daysOverdue,
      };
}

class StudentPaymentSummary {
  final String studentId;
  final String? fullName;
  final String email;
  final int pendingCount;
  final int completedCount;
  /// Paise.
  final int pendingAmount;
  /// Paise.
  final int paidAmount;
  final String? lastPaymentDate;
  final Map<String, dynamic> raw;

  const StudentPaymentSummary({
    required this.studentId,
    this.fullName,
    required this.email,
    this.pendingCount = 0,
    this.completedCount = 0,
    this.pendingAmount = 0,
    this.paidAmount = 0,
    this.lastPaymentDate,
    this.raw = const {},
  });

  factory StudentPaymentSummary.fromJson(Map<String, dynamic> j) => StudentPaymentSummary(
        studentId: (j['student_id'] as String?) ?? '',
        fullName: j['full_name'] as String?,
        email: (j['email'] as String?) ?? '',
        pendingCount: asInt(j['pending_count']) ?? 0,
        completedCount: asInt(j['completed_count']) ?? 0,
        pendingAmount: asInt(j['pending_amount']) ?? 0,
        paidAmount: asInt(j['paid_amount']) ?? 0,
        lastPaymentDate: j['last_payment_date'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'student_id': studentId,
        'full_name': fullName,
        'email': email,
        'pending_count': pendingCount,
        'completed_count': completedCount,
        'pending_amount': pendingAmount,
        'paid_amount': paidAmount,
        'last_payment_date': lastPaymentDate,
      };
}

class BatchAttendanceSummary {
  final String batchId;
  final String batchName;
  final String date;
  final int totalStudents;
  final int presentCount;
  final int absentCount;
  final int lateCount;
  final double attendanceRate;
  final Map<String, dynamic> raw;

  const BatchAttendanceSummary({
    required this.batchId,
    required this.batchName,
    required this.date,
    this.totalStudents = 0,
    this.presentCount = 0,
    this.absentCount = 0,
    this.lateCount = 0,
    this.attendanceRate = 0,
    this.raw = const {},
  });

  factory BatchAttendanceSummary.fromJson(Map<String, dynamic> j) => BatchAttendanceSummary(
        batchId: (j['batch_id'] as String?) ?? '',
        batchName: (j['batch_name'] as String?) ?? '',
        date: (j['date'] as String?) ?? '',
        totalStudents: asInt(j['total_students']) ?? 0,
        presentCount: asInt(j['present_count']) ?? 0,
        absentCount: asInt(j['absent_count']) ?? 0,
        lateCount: asInt(j['late_count']) ?? 0,
        attendanceRate: asDouble(j['attendance_rate']) ?? 0,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'batch_id': batchId,
        'batch_name': batchName,
        'date': date,
        'total_students': totalStudents,
        'present_count': presentCount,
        'absent_count': absentCount,
        'late_count': lateCount,
        'attendance_rate': attendanceRate,
      };
}
