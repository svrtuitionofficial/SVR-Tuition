import 'json_helpers.dart';

class QuizSubmission {
  final String id;
  final String quizId;
  final String studentId;
  final Object? answers;
  final double? score;
  final int? maxScore;
  final String? startedAt;
  final String? submittedAt;
  final bool timedOut;
  final Map<String, dynamic> raw;

  const QuizSubmission({
    required this.id,
    required this.quizId,
    required this.studentId,
    this.answers,
    this.score,
    this.maxScore,
    this.startedAt,
    this.submittedAt,
    this.timedOut = false,
    this.raw = const {},
  });

  factory QuizSubmission.fromJson(Map<String, dynamic> j) => QuizSubmission(
        id: (j['id'] as String?) ?? '',
        quizId: (j['quiz_id'] as String?) ?? '',
        studentId: (j['student_id'] as String?) ?? '',
        answers: j['answers'],
        score: asDouble(j['score']),
        maxScore: asInt(j['max_score']),
        startedAt: j['started_at'] as String?,
        submittedAt: j['submitted_at'] as String?,
        timedOut: (j['timed_out'] as bool?) ?? false,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'quiz_id': quizId,
        'student_id': studentId,
        'answers': answers,
        'score': score,
        'max_score': maxScore,
        'started_at': startedAt,
        'submitted_at': submittedAt,
        'timed_out': timedOut,
      };
}
