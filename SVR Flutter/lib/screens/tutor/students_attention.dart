/// Pure "needs attention" logic for the tutor My Students screen (tested in test/tutor_students_attention_test.dart).
/// Kept out of students_screen.dart so the test does not compile the whole router graph.
library;

import '../../lib/churn_risk.dart';

/// Attendance under this rate counts as low (web LOW_ATTENDANCE_PERCENT).
const lowAttendancePercent = 75;

/// Leading absences in a newest-first status list: ['absent', 'absent', 'present'] → 2.
int absentStreakOf(Iterable<String?> statusesNewestFirst) {
  var n = 0;
  for (final s in statusesNewestFirst) {
    if (s != 'absent') break;
    n++;
  }
  return n;
}

/// Average % of the latest marks minus the average of the ones before (up to 3 each), in points.
/// Null below 2 marks. [pctsNewestFirst] are per-test percentages, newest first.
int? marksTrendOf(List<double> pctsNewestFirst) {
  final k = (pctsNewestFirst.length ~/ 2).clamp(0, 3);
  if (k == 0) return null;
  double avg(Iterable<double> xs) => xs.reduce((a, b) => a + b) / xs.length;
  return (avg(pctsNewestFirst.take(k)) - avg(pctsNewestFirst.skip(k).take(k))).round();
}

/// Weighted score + chip copy for one student. churn_risk.dart flags (attendance drop, homework streak,
/// last test < 40%, fee overdue > 15 days) are reused verbatim; this adds the streak / 30-day rate / trend
/// / this-month-fee signals it does not compute.
({int score, List<String> reasons}) assessAttention({int? attendancePct, int absentStreak = 0, int? marksDelta, bool feeDue = false, Map<RiskFlag, String> churn = const {}}) {
  var score = 0;
  final reasons = <String>[];
  void add(int weight, String reason) {
    score += weight;
    reasons.add(reason);
  }

  if (absentStreak >= 2) add(absentStreak >= 3 ? 3 : 1, '$absentStreak absences in a row');
  if (churn[RiskFlag.attendance] case final r?) {
    add(3, r);
  } else if (attendancePct != null && attendancePct < lowAttendancePercent) {
    add(attendancePct < 50 ? 3 : 1, 'Attendance $attendancePct%');
  }
  if (marksDelta != null && marksDelta <= -10) add(marksDelta <= -20 ? 3 : 2, 'Marks ↓ ${-marksDelta}%');
  if (churn[RiskFlag.scores] case final r?) add(2, r);
  if (churn[RiskFlag.homework] case final r?) add(2, r);
  if (churn[RiskFlag.fees] case final r?) {
    add(2, r);
  } else if (feeDue) {
    add(1, 'Fee due');
  }
  return (score: score, reasons: reasons);
}

/// "Needs attention": only students with a signal, highest risk first, then by name.
List<AttentionStudent> rankNeedsAttention(Iterable<AttentionStudent> all) => all.where((s) => s.risk > 0).toList()
  ..sort((a, b) => a.risk != b.risk ? b.risk - a.risk : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

/// Name / email, or phone digits (3+) against the student's or parent's number; optional batch.
List<AttentionStudent> filterAttentionStudents(List<AttentionStudent> list, {String query = '', String? batchId}) {
  final q = query.trim().toLowerCase();
  final digits = q.replaceAll(RegExp(r'\D'), '');
  bool phoneHit(String? p) => digits.length >= 3 && p != null && p.replaceAll(RegExp(r'\D'), '').contains(digits);
  return list.where((s) {
    if (batchId != null && !s.batchIds.contains(batchId)) return false;
    if (q.isEmpty) return true;
    return s.name.toLowerCase().contains(q) || s.email.toLowerCase().contains(q) || phoneHit(s.phone) || phoneHit(s.parentPhone);
  }).toList();
}

class AttentionStudent {
  final String id;
  final String? fullName;
  final String email;
  final String? phone, parentPhone, avatarUrl;
  final List<String> batchIds;
  /// Last 30 days across this tutor's batches; null before the first marked class (or attendance unreadable).
  final int? attendancePct;
  /// This month: 'paid' | 'awaiting' | 'due'; null when payments could not be read.
  final String? fee;
  final int risk;
  final List<String> reasons;

  const AttentionStudent({required this.id, this.fullName, required this.email, this.phone, this.parentPhone, this.avatarUrl, this.batchIds = const [], this.attendancePct, this.fee, this.risk = 0, this.reasons = const []});

  String get name => (fullName ?? '').isNotEmpty ? fullName! : (email.isNotEmpty ? email : 'Student');

  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName, 'email': email, 'phone': phone, 'parent_phone': parentPhone, 'avatar_url': avatarUrl, 'batch_ids': batchIds, 'pct': attendancePct, 'fee': fee, 'risk': risk, 'reasons': reasons};
  factory AttentionStudent.fromJson(Map<String, dynamic> j) => AttentionStudent(
        id: (j['id'] ?? '').toString(),
        fullName: j['full_name'] as String?,
        email: (j['email'] ?? '').toString(),
        phone: j['phone'] as String?,
        parentPhone: j['parent_phone'] as String?,
        avatarUrl: j['avatar_url'] as String?,
        batchIds: ((j['batch_ids'] as List?) ?? const []).map((e) => e.toString()).toList(),
        attendancePct: (j['pct'] as num?)?.toInt(),
        fee: j['fee'] as String?,
        risk: (j['risk'] as num?)?.toInt() ?? 0,
        reasons: ((j['reasons'] as List?) ?? const []).map((e) => e.toString()).toList(),
      );
}
