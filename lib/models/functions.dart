/// RPC return rows: `student_quizzes()` and `tutor_quiz_overview(p_quiz_ids)`.
/// (`student_quiz_open` / `student_quiz_submit` return untyped Json; `is_chat_allowed`,
/// `has_payment_dues` → bool, `get_overdue_amount` → num, `update_daily_analytics` → void.)
library;

import 'json_helpers.dart';

class StudentQuiz {
  final String id;
  final String batchId;
  final String batchName;
  final String title;
  final String? description;
  final int durationMinutes;
  final int maxScore;
  final int questionCount;
  final String? createdAt;
  final String? startedAt;
  final String? submittedAt;
  final double? score;
  final bool timedOut;
  final Map<String, dynamic> raw;

  const StudentQuiz({
    required this.id,
    required this.batchId,
    required this.batchName,
    required this.title,
    this.description,
    this.durationMinutes = 0,
    this.maxScore = 0,
    this.questionCount = 0,
    this.createdAt,
    this.startedAt,
    this.submittedAt,
    this.score,
    this.timedOut = false,
    this.raw = const {},
  });

  factory StudentQuiz.fromJson(Map<String, dynamic> j) => StudentQuiz(
        id: (j['id'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        batchName: (j['batch_name'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        description: j['description'] as String?,
        durationMinutes: asInt(j['duration_minutes']) ?? 0,
        maxScore: asInt(j['max_score']) ?? 0,
        questionCount: asInt(j['question_count']) ?? 0,
        createdAt: j['created_at'] as String?,
        startedAt: j['started_at'] as String?,
        submittedAt: j['submitted_at'] as String?,
        score: asDouble(j['score']),
        timedOut: (j['timed_out'] as bool?) ?? false,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'batch_name': batchName,
        'title': title,
        'description': description,
        'duration_minutes': durationMinutes,
        'max_score': maxScore,
        'question_count': questionCount,
        'created_at': createdAt,
        'started_at': startedAt,
        'submitted_at': submittedAt,
        'score': score,
        'timed_out': timedOut,
      };
}

class TutorQuizOverviewRow {
  final String quizId;
  final String studentId;
  final String studentName;
  final String? startedAt;
  final String? submittedAt;
  final double? score;
  final bool timedOut;
  final Map<String, dynamic> raw;

  const TutorQuizOverviewRow({
    required this.quizId,
    required this.studentId,
    required this.studentName,
    this.startedAt,
    this.submittedAt,
    this.score,
    this.timedOut = false,
    this.raw = const {},
  });

  factory TutorQuizOverviewRow.fromJson(Map<String, dynamic> j) => TutorQuizOverviewRow(
        quizId: (j['quiz_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        studentName: (j['student_name'] as String?) ?? '',
        startedAt: j['started_at'] as String?,
        submittedAt: j['submitted_at'] as String?,
        score: asDouble(j['score']),
        timedOut: (j['timed_out'] as bool?) ?? false,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'quiz_id': quizId,
        'student_id': studentId,
        'student_name': studentName,
        'started_at': startedAt,
        'submitted_at': submittedAt,
        'score': score,
        'timed_out': timedOut,
      };
}
