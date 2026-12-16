import 'package:flutter/foundation.dart';

/// Immutable domain models for the portal workflows features.

@immutable
class QuizReviewQuestion {
  final String prompt;
  final List<String> options;
  final int? correctIndex;
  final int? selectedIndex;
  final int points;
  final String? explanation;

  const QuizReviewQuestion({
    required this.prompt,
    required this.options,
    required this.correctIndex,
    required this.selectedIndex,
    required this.points,
    this.explanation,
  });

  bool get isAnswered => selectedIndex != null && selectedIndex! >= 0 && selectedIndex! < options.length;
  bool get hasValidKey => correctIndex != null && correctIndex! >= 0 && correctIndex! < options.length;
  bool get isCorrect => hasValidKey && isAnswered && selectedIndex == correctIndex;
  String get selectedLabel => isAnswered ? options[selectedIndex!] : 'Unanswered';
  String? get correctLabel => hasValidKey ? options[correctIndex!] : null;
  int get earnedPoints => isCorrect ? points : 0;
}

@immutable
class QuizReview {
  final List<QuizReviewQuestion> questions;
  final num? score;
  final num? maxScore;
  final String? submittedAt;

  const QuizReview({
    required this.questions,
    this.score,
    this.maxScore,
    this.submittedAt,
  });

  factory QuizReview.fromRpcJson(Map<String, dynamic> data) {
    final rawQuestions = data['questions'] is List ? data['questions'] as List : const [];
    final rawAnswers = data['answers'] is List ? data['answers'] as List : const [];
    final parsed = <QuizReviewQuestion>[];
    for (var i = 0; i < rawQuestions.length; i++) {
      final q = rawQuestions[i] is Map ? Map<String, dynamic>.from(rawQuestions[i] as Map) : const <String, dynamic>{};
      final rawOpts = q['options'] is List ? q['options'] as List : const [];
      final options = [for (final o in rawOpts) '${o ?? ''}'];
      final rawCorrect = q['correctIndex'];
      final correctIdx = rawCorrect is num ? rawCorrect.toInt() : null;
      final rawAns = i < rawAnswers.length ? rawAnswers[i] : null;
      final selectedIdx = rawAns is num ? rawAns.toInt() : null;
      final rawPts = q['points'];
      final pts = rawPts is num && rawPts.toInt() > 0 ? rawPts.toInt() : 1;
      final expl = q['explanation']?.toString().trim();
      parsed.add(
        QuizReviewQuestion(
          prompt: (q['prompt'] ?? 'Question').toString(),
          options: options,
          correctIndex: correctIdx,
          selectedIndex: selectedIdx,
          points: pts,
          explanation: expl == null || expl.isEmpty ? null : expl,
        ),
      );
    }
    return QuizReview(
      questions: List.unmodifiable(parsed),
      score: data['score'] as num?,
      maxScore: data['max_score'] as num?,
      submittedAt: data['submitted_at']?.toString(),
    );
  }
}

@immutable
class DailyBatchPlan {
  final String id;
  final String batchId;
  final String batchName;
  final bool isHoliday;
  final String? holidayReason;
  final bool morningActive;
  final String? morningStartTime;
  final String? morningEndTime;
  final String? morningSubject;
  final String? morningNotes;
  final bool eveningActive;
  final String? eveningStartTime;
  final String? eveningEndTime;
  final String? eveningSubject;
  final String? eveningNotes;

  const DailyBatchPlan({
    required this.id,
    required this.batchId,
    required this.batchName,
    required this.isHoliday,
    this.holidayReason,
    required this.morningActive,
    this.morningStartTime,
    this.morningEndTime,
    this.morningSubject,
    this.morningNotes,
    required this.eveningActive,
    this.eveningStartTime,
    this.eveningEndTime,
    this.eveningSubject,
    this.eveningNotes,
  });

  factory DailyBatchPlan.fromRow(Map<String, dynamic> row) {
    final batchRaw = row['batches'];
    final batchMap = batchRaw is Map ? batchRaw : (batchRaw is List && batchRaw.isNotEmpty && batchRaw.first is Map ? batchRaw.first as Map : null);
    return DailyBatchPlan(
      id: (row['id'] ?? '').toString(),
      batchId: (row['batch_id'] ?? '').toString(),
      batchName: batchMap?['name']?.toString().trim().isNotEmpty == true ? batchMap!['name'].toString() : 'Your batch',
      isHoliday: row['is_holiday'] == true,
      holidayReason: row['holiday_reason']?.toString(),
      morningActive: row['morning_active'] == true,
      morningStartTime: row['morning_start_time']?.toString(),
      morningEndTime: row['morning_end_time']?.toString(),
      morningSubject: row['morning_subject']?.toString(),
      morningNotes: row['morning_notes']?.toString(),
      eveningActive: row['evening_active'] == true,
      eveningStartTime: row['evening_start_time']?.toString(),
      eveningEndTime: row['evening_end_time']?.toString(),
      eveningSubject: row['evening_subject']?.toString(),
      eveningNotes: row['evening_notes']?.toString(),
    );
  }
}

enum SubmissionEvaluationKind { homework, testPaper }

@immutable
class CorrectedAttachment {
  final String? url;
  final String? name;

  const CorrectedAttachment({this.url, this.name});

  bool get hasFile => url != null && url!.trim().isNotEmpty;
}

@immutable
class SubmissionEvaluationPayload {
  final String? grade;
  final String? feedback;
  final String? correctedFileUrl;
  final String? correctedFileName;
  final String gradedBy;
  final String gradedAt;

  const SubmissionEvaluationPayload({
    required this.grade,
    required this.feedback,
    required this.correctedFileUrl,
    required this.correctedFileName,
    required this.gradedBy,
    required this.gradedAt,
  });

  Map<String, dynamic> toSqlPatch() => {
        'grade': grade,
        'feedback': feedback,
        'corrected_file_url': correctedFileUrl,
        'corrected_file_name': correctedFileName,
        'graded_by': gradedBy,
        'graded_at': gradedAt,
      };
}
