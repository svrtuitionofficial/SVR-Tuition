import '../../models/json_helpers.dart';
import 'learning_logic.dart';

DateTime? _ts(Object? v) => v is String ? DateTime.tryParse(v) : null;

class MockQuestion {
  final String prompt;
  final List<String> options;
  final double points;
  final int? correctIndex;
  final String? explanation;
  final String? chapterId;
  const MockQuestion({required this.prompt, required this.options, this.points = 1, this.correctIndex, this.explanation, this.chapterId});

  factory MockQuestion.fromJson(Map<String, dynamic> j) => MockQuestion(
        prompt: '${j['prompt'] ?? j['question'] ?? ''}',
        options: asStringList(j['options']) ?? const [],
        points: asDouble(j['points']) ?? 1,
        correctIndex: asInt(j['correctIndex']),
        explanation: j['explanation'] is String ? j['explanation'] as String : null,
        chapterId: j['chapter_id'] is String ? j['chapter_id'] as String : null,
      );

  Map<String, dynamic> toJson() => {
        'prompt': prompt,
        'options': options,
        'correctIndex': correctIndex,
        'points': points == points.roundToDouble() ? points.round() : points,
        if (explanation != null && explanation!.trim().isNotEmpty) 'explanation': explanation,
        if (chapterId != null) 'chapter_id': chapterId,
      };
}

List<MockQuestion> parseMockQuestions(Object? raw) => [for (final q in asList(raw) ?? const []) if (q is Map) MockQuestion.fromJson(Map<String, dynamic>.from(q))];

List<int> parseOrder(Object? raw, int n) {
  final o = [for (final v in asList(raw) ?? const []) ?asInt(v)];
  // A valid permutation or the natural order — never index out of range.
  final ok = o.length == n && o.toSet().length == n && o.every((i) => i >= 0 && i < n);
  return ok ? o : List<int>.generate(n, (i) => i);
}

enum StudentMockStatus { upcoming, live, inProgress, timeUp, submitted, missed }

class StudentMock {
  final String id, batchName, title;
  final String? description;
  final int durationMinutes, questionCount;
  final double maxScore, negative;
  final DateTime? opensAt, closesAt, startedAt, deadlineAt, submittedAt, serverNow;
  final double? score;
  const StudentMock({
    required this.id,
    required this.batchName,
    required this.title,
    this.description,
    required this.durationMinutes,
    required this.questionCount,
    required this.maxScore,
    required this.negative,
    this.opensAt,
    this.closesAt,
    this.startedAt,
    this.deadlineAt,
    this.submittedAt,
    this.serverNow,
    this.score,
  });

  factory StudentMock.fromJson(Map<String, dynamic> j) => StudentMock(
        id: '${j['id']}',
        batchName: '${j['batch_name'] ?? ''}',
        title: '${j['title'] ?? 'Mock test'}',
        description: j['description'] as String?,
        durationMinutes: asInt(j['duration_minutes']) ?? 0,
        questionCount: asInt(j['question_count']) ?? 0,
        maxScore: asDouble(j['max_score']) ?? 0,
        negative: asDouble(j['negative_marking']) ?? 0,
        opensAt: _ts(j['opens_at']),
        closesAt: _ts(j['closes_at']),
        startedAt: _ts(j['started_at']),
        deadlineAt: _ts(j['deadline_at']),
        submittedAt: _ts(j['submitted_at']),
        serverNow: _ts(j['server_now']),
        score: asDouble(j['score']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_name': batchName,
        'title': title,
        'description': description,
        'duration_minutes': durationMinutes,
        'question_count': questionCount,
        'max_score': maxScore,
        'negative_marking': negative,
        'opens_at': opensAt?.toIso8601String(),
        'closes_at': closesAt?.toIso8601String(),
        'started_at': startedAt?.toIso8601String(),
        'deadline_at': deadlineAt?.toIso8601String(),
        'submitted_at': submittedAt?.toIso8601String(),
        'server_now': serverNow?.toIso8601String(),
        'score': score,
      };

  StudentMockStatus statusAt(DateTime now) {
    if (submittedAt != null) return StudentMockStatus.submitted;
    if (startedAt != null) return deadlineAt != null && now.isAfter(deadlineAt!) ? StudentMockStatus.timeUp : StudentMockStatus.inProgress;
    return switch (mockWindow(now, opensAt, closesAt)) {
      MockWindow.upcoming => StudentMockStatus.upcoming,
      MockWindow.live => StudentMockStatus.live,
      MockWindow.closed => StudentMockStatus.missed,
    };
  }
}

class OpenMock {
  final String id, title;
  final String? description;
  final int durationMinutes;
  final double negative, maxScore;
  final List<MockSection> sections;
  final DateTime deadlineAt, serverNow;
  final DateTime? submittedAt;
  final Map<int, MockAnswer> answers;
  final List<int> order;
  final List<MockQuestion> questions;
  const OpenMock({
    required this.id,
    required this.title,
    this.description,
    required this.durationMinutes,
    required this.negative,
    required this.maxScore,
    required this.sections,
    required this.deadlineAt,
    required this.serverNow,
    this.submittedAt,
    required this.answers,
    required this.order,
    required this.questions,
  });

  factory OpenMock.fromJson(Map<String, dynamic> j) {
    final qs = parseMockQuestions(j['questions']);
    final now = _ts(j['server_now']) ?? DateTime.now();
    return OpenMock(
      id: '${j['id']}',
      title: '${j['title'] ?? 'Mock test'}',
      description: j['description'] as String?,
      durationMinutes: asInt(j['duration_minutes']) ?? 0,
      negative: asDouble(j['negative_marking']) ?? 0,
      maxScore: asDouble(j['max_score']) ?? 0,
      sections: parseSections(j['sections'], qs.length),
      deadlineAt: _ts(j['deadline_at']) ?? now,
      serverNow: now,
      submittedAt: _ts(j['submitted_at']),
      answers: parseMockAnswers(j['answers']),
      order: parseOrder(j['order'], qs.length),
      questions: qs,
    );
  }
}

class MockResult {
  final String quizId, title, studentName;
  final int durationMinutes;
  final double negative;
  final List<MockSection> sections;
  final DateTime? startedAt, submittedAt, closesAt;
  final bool autoSubmitted, keyVisible;
  final double score, maxScore;
  final int correct, wrong, unattempted;
  final Map<int, MockAnswer> answers;
  final List<int> order;
  final List<MockQuestion> questions;
  final List<double> scores;
  const MockResult({
    required this.quizId,
    required this.title,
    required this.studentName,
    required this.durationMinutes,
    required this.negative,
    required this.sections,
    this.startedAt,
    this.submittedAt,
    this.closesAt,
    required this.autoSubmitted,
    required this.keyVisible,
    required this.score,
    required this.maxScore,
    required this.correct,
    required this.wrong,
    required this.unattempted,
    required this.answers,
    required this.order,
    required this.questions,
    required this.scores,
  });

  factory MockResult.fromJson(Map<String, dynamic> j) {
    final qs = parseMockQuestions(j['questions']);
    return MockResult(
      quizId: '${j['quiz_id']}',
      title: '${j['title'] ?? 'Mock test'}',
      studentName: '${j['student_name'] ?? ''}',
      durationMinutes: asInt(j['duration_minutes']) ?? 0,
      negative: asDouble(j['negative_marking']) ?? 0,
      sections: parseSections(j['sections'], qs.length),
      startedAt: _ts(j['started_at']),
      submittedAt: _ts(j['submitted_at']),
      closesAt: _ts(j['closes_at']),
      autoSubmitted: j['auto_submitted'] == true,
      keyVisible: j['key_visible'] == true,
      score: asDouble(j['score']) ?? 0,
      maxScore: asDouble(j['max_score']) ?? 0,
      correct: asInt(j['correct']) ?? 0,
      wrong: asInt(j['wrong']) ?? 0,
      unattempted: asInt(j['unattempted']) ?? 0,
      answers: parseMockAnswers(j['answers']),
      order: parseOrder(j['order'], qs.length),
      questions: qs,
      scores: [for (final s in asList(j['scores']) ?? const []) ?asDouble(s)],
    );
  }

  int get timeTakenSeconds => startedAt == null || submittedAt == null ? 0 : submittedAt!.difference(startedAt!).inSeconds.clamp(0, 86400);
}

class TutorMock {
  final String id, batchId, batchName, title;
  final String? description, createdBy;
  final int durationMinutes, questionCount, assigned, started, submitted;
  final double maxScore, negative;
  final bool shuffle;
  final DateTime? opensAt, closesAt, createdAt;
  final double? avgScore, topScore;
  const TutorMock({
    required this.id,
    required this.batchId,
    required this.batchName,
    required this.title,
    this.description,
    this.createdBy,
    required this.durationMinutes,
    required this.questionCount,
    required this.assigned,
    required this.started,
    required this.submitted,
    required this.maxScore,
    required this.negative,
    required this.shuffle,
    this.opensAt,
    this.closesAt,
    this.createdAt,
    this.avgScore,
    this.topScore,
  });

  factory TutorMock.fromJson(Map<String, dynamic> j) => TutorMock(
        id: '${j['id']}',
        batchId: '${j['batch_id']}',
        batchName: '${j['batch_name'] ?? ''}',
        title: '${j['title'] ?? 'Mock test'}',
        description: j['description'] as String?,
        createdBy: j['created_by'] as String?,
        durationMinutes: asInt(j['duration_minutes']) ?? 0,
        questionCount: asInt(j['question_count']) ?? 0,
        assigned: asInt(j['assigned']) ?? 0,
        started: asInt(j['started']) ?? 0,
        submitted: asInt(j['submitted']) ?? 0,
        maxScore: asDouble(j['max_score']) ?? 0,
        negative: asDouble(j['negative_marking']) ?? 0,
        shuffle: j['shuffle'] == true,
        opensAt: _ts(j['opens_at']),
        closesAt: _ts(j['closes_at']),
        createdAt: _ts(j['created_at']),
        avgScore: asDouble(j['avg_score']),
        topScore: asDouble(j['top_score']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'batch_name': batchName,
        'title': title,
        'description': description,
        'created_by': createdBy,
        'duration_minutes': durationMinutes,
        'question_count': questionCount,
        'assigned': assigned,
        'started': started,
        'submitted': submitted,
        'max_score': maxScore,
        'negative_marking': negative,
        'shuffle': shuffle,
        'opens_at': opensAt?.toIso8601String(),
        'closes_at': closesAt?.toIso8601String(),
        'created_at': createdAt?.toIso8601String(),
        'avg_score': avgScore,
        'top_score': topScore,
      };
}

class TutorMockRow {
  final String studentId, name;
  final DateTime? startedAt, deadlineAt, submittedAt;
  final bool auto;
  final double? score, max;
  final int? correct, wrong, unattempted;
  const TutorMockRow({required this.studentId, required this.name, this.startedAt, this.deadlineAt, this.submittedAt, this.auto = false, this.score, this.max, this.correct, this.wrong, this.unattempted});

  factory TutorMockRow.fromJson(Map<String, dynamic> j) => TutorMockRow(
        studentId: '${j['student_id']}',
        name: '${j['student_name'] ?? 'Student'}',
        startedAt: _ts(j['started_at']),
        deadlineAt: _ts(j['deadline_at']),
        submittedAt: _ts(j['submitted_at']),
        auto: j['auto_submitted'] == true,
        score: asDouble(j['score']),
        max: asDouble(j['max_score']),
        correct: asInt(j['correct']),
        wrong: asInt(j['wrong']),
        unattempted: asInt(j['unattempted']),
      );
}

/// IST display of a timestamp: "6 Oct, 4:30 pm".
String mockWhen(DateTime? t) {
  if (t == null) return '';
  final ist = t.toUtc().add(const Duration(hours: 5, minutes: 30));
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h = ist.hour % 12 == 0 ? 12 : ist.hour % 12;
  return '${ist.day} ${m[ist.month - 1]}, $h:${ist.minute.toString().padLeft(2, '0')} ${ist.hour < 12 ? 'am' : 'pm'}';
}
