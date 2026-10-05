/// Pure models and helpers for the v4.0 AI screens (answer check, paper generator, grading, remarks, ask data).
/// No Flutter imports: unit-tested in test/ai_logic_test.dart.
library;

import '../../lib/share.dart' show toCsv;

double _d(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _s(Object? v) => v is String ? v : (v == null ? '' : '$v');
List<String> _strings(Object? v) => v is List ? [for (final x in v) if (_s(x).trim().isNotEmpty) _s(x).trim()] : const [];

/// 4 -> "4", 4.5 -> "4.5".
String fmtMarks(num v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

// ---------------------------------------------------------------------------
// S6 answer check
// ---------------------------------------------------------------------------

class AnswerFeedback {
  final double estimatedMarks, maxMarks;
  final String verdict, modelAnswerOutline;
  final List<String> whatWasGood, missingSteps, mistakes, tips;
  final bool readable;
  const AnswerFeedback({
    required this.estimatedMarks,
    required this.maxMarks,
    required this.verdict,
    this.whatWasGood = const [],
    this.missingSteps = const [],
    this.mistakes = const [],
    this.tips = const [],
    this.modelAnswerOutline = '',
    this.readable = true,
  });

  factory AnswerFeedback.fromJson(Map<String, dynamic> j) => AnswerFeedback(
        estimatedMarks: _d(j['estimatedMarks']),
        maxMarks: _d(j['maxMarks']),
        verdict: _s(j['verdict']),
        whatWasGood: _strings(j['whatWasGood']),
        missingSteps: _strings(j['missingSteps']),
        mistakes: _strings(j['mistakes']),
        tips: _strings(j['tips']),
        modelAnswerOutline: _s(j['modelAnswerOutline']),
        readable: j['readable'] != false,
      );

  double get percent => maxMarks > 0 ? (estimatedMarks / maxMarks * 100).clamp(0, 100).toDouble() : 0;

  /// Prefilled doubt text for "Ask my tutor".
  String doubtText(String question) => [
        if (question.trim().isNotEmpty) 'Question: ${question.trim()}',
        'AI answer check estimated ${fmtMarks(estimatedMarks)}/${fmtMarks(maxMarks)}: $verdict',
        if (missingSteps.isNotEmpty) 'Missing: ${missingSteps.join('; ')}',
        if (mistakes.isNotEmpty) 'Mistakes: ${mistakes.join('; ')}',
        'Can you check my answer and tell me how to get full marks?',
      ].join('\n');
}

// ---------------------------------------------------------------------------
// T1 paper generator
// ---------------------------------------------------------------------------

const paperTypes = ['mcq', 'short', 'long', 'case'];
const paperTypeLabels = {'mcq': 'MCQ', 'short': 'Short answer', 'long': 'Long answer', 'case': 'Case-based'};

class MixRow {
  final String type;
  final int count;
  final double marks;
  const MixRow(this.type, this.count, this.marks);
  MixRow copyWith({int? count, double? marks}) => MixRow(type, count ?? this.count, marks ?? this.marks);
  Map<String, dynamic> toJson() => {'type': type, 'count': count, 'marks': marks};
  factory MixRow.fromJson(Map<String, dynamic> j) => MixRow(_s(j['type']), _d(j['count']).round(), _d(j['marks']));
}

const defaultMix = [MixRow('mcq', 10, 1), MixRow('short', 5, 2), MixRow('long', 3, 5), MixRow('case', 1, 4)];

double mixTotal(Iterable<MixRow> mix) => mix.fold(0, (s, m) => s + m.count * m.marks);
int mixCount(Iterable<MixRow> mix) => mix.fold(0, (s, m) => s + m.count);

class PaperQuestion {
  final String type, q, answer, difficulty, topic;
  final String? qTa;
  final double marks;
  final List<String> options, scheme;
  final int? answerIndex;
  const PaperQuestion({
    required this.type,
    required this.q,
    required this.marks,
    this.qTa,
    this.options = const [],
    this.answerIndex,
    this.answer = '',
    this.scheme = const [],
    this.difficulty = 'medium',
    this.topic = '',
  });

  factory PaperQuestion.fromJson(Map<String, dynamic> j) {
    final idx = j['answerIndex'];
    final ta = _s(j['qTa']).trim();
    return PaperQuestion(
      type: _s(j['type']).isEmpty ? 'short' : _s(j['type']),
      q: _s(j['q']),
      qTa: ta.isEmpty ? null : ta,
      marks: _d(j['marks']),
      options: _strings(j['options']),
      answerIndex: idx is num ? idx.toInt() : null,
      answer: _s(j['answer']),
      scheme: _strings(j['scheme']),
      difficulty: _s(j['difficulty']).isEmpty ? 'medium' : _s(j['difficulty']),
      topic: _s(j['topic']),
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'q': q,
        'qTa': ?qTa,
        'marks': marks,
        if (options.isNotEmpty) 'options': options,
        'answerIndex': ?answerIndex,
        'answer': answer,
        'scheme': scheme,
        'difficulty': difficulty,
        'topic': topic,
      };

  PaperQuestion copyWith({String? q, double? marks, List<String>? options, int? answerIndex, String? answer}) => PaperQuestion(
        type: type,
        q: q ?? this.q,
        qTa: qTa,
        marks: marks ?? this.marks,
        options: options ?? this.options,
        answerIndex: answerIndex ?? this.answerIndex,
        answer: answer ?? this.answer,
        scheme: scheme,
        difficulty: difficulty,
        topic: topic,
      );

  /// Usable as an online-quiz question: 2+ options and a valid answer.
  bool get quizReady => type == 'mcq' && options.where((o) => o.trim().isNotEmpty).length >= 2 && answerIndex != null && answerIndex! >= 0 && answerIndex! < options.length && options[answerIndex!].trim().isNotEmpty;
}

class PaperSection {
  final String title, type;
  final List<PaperQuestion> questions;
  const PaperSection({required this.title, required this.type, required this.questions});
  factory PaperSection.fromJson(Map<String, dynamic> j) => PaperSection(
        title: _s(j['title']),
        type: _s(j['type']),
        questions: [for (final q in (j['questions'] is List ? j['questions'] as List : const [])) if (q is Map) PaperQuestion.fromJson(Map<String, dynamic>.from(q))],
      );
  Map<String, dynamic> toJson() => {'title': title, 'type': type, 'questions': [for (final q in questions) q.toJson()]};
  PaperSection withQuestions(List<PaperQuestion> qs) => PaperSection(title: title, type: type, questions: qs);
}

class Paper {
  final String title;
  final List<String> instructions;
  final List<PaperSection> sections;
  const Paper({required this.title, this.instructions = const [], required this.sections});
  factory Paper.fromJson(Map<String, dynamic> j) => Paper(
        title: _s(j['title']),
        instructions: _strings(j['instructions']),
        sections: [for (final s in (j['sections'] is List ? j['sections'] as List : const [])) if (s is Map) PaperSection.fromJson(Map<String, dynamic>.from(s))],
      );
  Map<String, dynamic> toJson() => {'title': title, 'instructions': instructions, 'sections': [for (final s in sections) s.toJson()]};

  Paper withSection(int i, PaperSection s) => Paper(title: title, instructions: instructions, sections: [for (var k = 0; k < sections.length; k++) k == i ? s : sections[k]]);
  Paper withTitle(String t) => Paper(title: t, instructions: instructions, sections: sections);

  double get total => sections.fold(0, (s, sec) => s + sec.questions.fold<double>(0, (a, q) => a + q.marks));
  int get questionCount => sections.fold(0, (s, sec) => s + sec.questions.length);
  List<PaperQuestion> get mcqs => [for (final s in sections) for (final q in s.questions) if (q.quizReady) q];
}

/// null when the paper adds up to [target]; otherwise what is off.
String? totalsWarning(Paper p, double target) {
  final diff = p.total - target;
  if (diff.abs() < 0.01) return null;
  return 'Questions add up to ${fmtMarks(p.total)} marks, ${fmtMarks(diff.abs())} ${diff > 0 ? 'more' : 'less'} than the ${fmtMarks(target)} planned.';
}

/// Moves question [from] -> [to] inside section [si] (clamped).
Paper moveQuestion(Paper p, int si, int from, int to) {
  final qs = [...p.sections[si].questions];
  if (from < 0 || from >= qs.length) return p;
  final q = qs.removeAt(from);
  qs.insert(to.clamp(0, qs.length), q);
  return p.withSection(si, p.sections[si].withQuestions(qs));
}

Paper removeQuestion(Paper p, int si, int qi) => p.withSection(si, p.sections[si].withQuestions([...p.sections[si].questions]..removeAt(qi)));

Paper replaceQuestion(Paper p, int si, int qi, PaperQuestion q) => p.withSection(si, p.sections[si].withQuestions([for (var k = 0; k < p.sections[si].questions.length; k++) k == qi ? q : p.sections[si].questions[k]]));

/// Online-quiz `questions` payload in the quiz builder's shape (blank options dropped, answer index remapped).
List<Map<String, dynamic>> quizPayload(Paper p) => [
      for (final q in p.mcqs)
        () {
          final kept = [for (var i = 0; i < q.options.length; i++) (o: q.options[i].trim(), i: i)].where((x) => x.o.isNotEmpty).toList();
          return {
            'prompt': q.q.trim(),
            'options': [for (final x in kept) x.o],
            'correctIndex': kept.indexWhere((x) => x.i == q.answerIndex),
            'points': q.marks < 1 ? 1 : q.marks.round(),
            if (q.answer.trim().isNotEmpty && q.answer.trim() != q.options[q.answerIndex!].trim()) 'explanation': q.answer.trim(),
          };
        }(),
    ];

/// "Section A", "Section B", ...
String sectionLetter(int i) => String.fromCharCode(65 + (i % 26));

// ---------------------------------------------------------------------------
// T2 grading
// ---------------------------------------------------------------------------

class GradedQuestion {
  final String label, reason;
  final double awarded, max;
  const GradedQuestion({required this.label, required this.awarded, required this.max, this.reason = ''});
  factory GradedQuestion.fromJson(Map<String, dynamic> j) => GradedQuestion(label: _s(j['label']), awarded: _d(j['awarded']), max: _d(j['max']), reason: _s(j['reason']));
  GradedQuestion withAwarded(double v) => GradedQuestion(label: label, awarded: v.clamp(0, max).toDouble(), max: max, reason: reason);
}

class GradingResult {
  final List<GradedQuestion> questions;
  final double maxTotal;
  final String confidence, summary;
  final List<String> unreadable;
  const GradingResult({required this.questions, required this.maxTotal, this.confidence = 'medium', this.summary = '', this.unreadable = const []});
  factory GradingResult.fromJson(Map<String, dynamic> j) => GradingResult(
        questions: [for (final q in (j['questions'] is List ? j['questions'] as List : const [])) if (q is Map) GradedQuestion.fromJson(Map<String, dynamic>.from(q))],
        maxTotal: _d(j['maxTotal']),
        confidence: _s(j['confidence']).isEmpty ? 'medium' : _s(j['confidence']),
        summary: _s(j['summary']),
        unreadable: _strings(j['unreadable']),
      );
}

double gradingTotal(Iterable<GradedQuestion> qs) => qs.fold(0, (s, q) => s + q.awarded);

/// marks.score is a whole number: round half up and keep it within 0..[examMax].
int toMarkScore(double total, int examMax) => total.round().clamp(0, examMax < 0 ? 0 : examMax);

/// Step a mark by [delta] (0.5 steps) within 0..max.
double stepMark(double v, double delta, double max) => ((v + delta) * 2).round().clamp(0, (max * 2).round()) / 2;

/// The linked test paper id from an exam description (`[TP:<id>]` or legacy `[linked_test_paper:<id>]`).
String? linkedTestPaperId(String? description, [String? name]) {
  final re = RegExp(r'\[(?:TP|linked_test_paper):([^\]]+)\]');
  return re.firstMatch(description ?? '')?.group(1) ?? re.firstMatch(name ?? '')?.group(1);
}

// ---------------------------------------------------------------------------
// T5 remarks
// ---------------------------------------------------------------------------

/// Report cards cover the month just ended during the first week of a month, else the current one.
({int month, int year}) defaultRemarksMonth(DateTime istNow) {
  if (istNow.day > 7) return (month: istNow.month, year: istNow.year);
  return istNow.month == 1 ? (month: 12, year: istNow.year - 1) : (month: istNow.month - 1, year: istNow.year);
}

const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

// ---------------------------------------------------------------------------
// A4 ask your data
// ---------------------------------------------------------------------------

class AskTable {
  final List<String> columns;
  final List<List<Object?>> rows;
  const AskTable(this.columns, this.rows);
  static AskTable? fromJson(Object? j) {
    if (j is! Map) return null;
    final cols = _strings(j['columns']);
    if (cols.isEmpty) return null;
    return AskTable(cols, [for (final r in (j['rows'] is List ? j['rows'] as List : const [])) if (r is List) [for (var i = 0; i < cols.length; i++) i < r.length ? r[i] : null]]);
  }

  String toCsvText() => toCsv(columns, rows);
}

/// A table cell as text (12.0 -> "12").
String cellText(Object? v) => v == null ? '—' : v is num ? fmtMarks(v) : '$v';

/// A saved AI paper as a marking scheme for grading: "Q1 [2]: answer / scheme steps", numbered like the PDF.
String paperSchemeText(Paper p) {
  final out = StringBuffer();
  var n = 0;
  for (final s in p.sections) {
    for (final q in s.questions) {
      n++;
      final ans = q.options.isNotEmpty && q.answerIndex != null && q.answerIndex! < q.options.length ? '(${String.fromCharCode(97 + q.answerIndex!)}) ${q.options[q.answerIndex!]}' : q.answer;
      out.writeln('Q$n [${fmtMarks(q.marks)}]: $ans');
      for (final step in q.scheme) {
        out.writeln('  - $step');
      }
    }
  }
  return out.toString().trim();
}

/// One student's month numbers from GET /api/ai/draft-remarks.
class RemarkStats {
  final String studentId, name;
  final int? attendancePercent, averagePercent, previousAveragePercent;
  final String? trend;
  final int classes, tests, homeworkDone, homeworkTotal;
  const RemarkStats({
    required this.studentId,
    required this.name,
    this.attendancePercent,
    this.averagePercent,
    this.previousAveragePercent,
    this.trend,
    this.classes = 0,
    this.tests = 0,
    this.homeworkDone = 0,
    this.homeworkTotal = 0,
  });
  factory RemarkStats.fromJson(Map<String, dynamic> j) => RemarkStats(
        studentId: _s(j['studentId']),
        name: _s(j['name']),
        attendancePercent: (j['attendancePercent'] as num?)?.round(),
        averagePercent: (j['averagePercent'] as num?)?.round(),
        previousAveragePercent: (j['previousAveragePercent'] as num?)?.round(),
        trend: j['trend'] is String ? j['trend'] as String : null,
        classes: _d(j['classes']).round(),
        tests: _d(j['tests']).round(),
        homeworkDone: _d(j['homeworkDone']).round(),
        homeworkTotal: _d(j['homeworkTotal']).round(),
      );
}

/// Which students "Draft with AI" covers by default: no approved remark yet, at most [max].
List<String> draftTargets(List<RemarkStats> students, Set<String> approved, {int max = 30}) =>
    [for (final s in students) if (!approved.contains(s.studentId)) s.studentId].take(max).toList();
