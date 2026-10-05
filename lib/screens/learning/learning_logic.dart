// Pure logic for v4.0 Learning (syllabus, mastery, insights, mock tests). No Flutter widgets, no I/O — unit-tested in
// test/learning/learning_logic_test.dart.
import 'dart:math' as math;
import 'dart:ui' show Color;

import '../../models/json_helpers.dart';
import '../../theme/theme.dart';

// =====================================================================================================================
// Dates
// =====================================================================================================================

/// 'YYYY-MM-DD' (or ISO timestamp) → UTC midnight of that calendar day, null when blank/invalid.
DateTime? parseDay(Object? v) {
  if (v is! String || v.length < 10) return null;
  final d = DateTime.tryParse(v.substring(0, 10));
  return d == null ? null : DateTime.utc(d.year, d.month, d.day);
}

String dayString(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// =====================================================================================================================
// Syllabus (T3)
// =====================================================================================================================

class SyllabusChapter {
  final String id;
  final String batchId;
  final String? subject;
  final int? chapterNo;
  final String title;
  final String? plannedStart;
  final String? plannedEnd;
  final String? coveredAt;
  final String? notes;
  final int sort;
  const SyllabusChapter({
    required this.id,
    required this.batchId,
    required this.title,
    this.subject,
    this.chapterNo,
    this.plannedStart,
    this.plannedEnd,
    this.coveredAt,
    this.notes,
    this.sort = 0,
  });

  factory SyllabusChapter.fromJson(Map<String, dynamic> j) => SyllabusChapter(
        id: '${j['id'] ?? ''}',
        batchId: '${j['batch_id'] ?? ''}',
        subject: j['subject'] as String?,
        chapterNo: asInt(j['chapter_no']),
        title: '${j['title'] ?? ''}',
        plannedStart: j['planned_start'] as String?,
        plannedEnd: j['planned_end'] as String?,
        coveredAt: j['covered_at'] as String?,
        notes: j['notes'] as String?,
        sort: asInt(j['sort']) ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batch_id': batchId,
        'subject': subject,
        'chapter_no': chapterNo,
        'title': title,
        'planned_start': plannedStart,
        'planned_end': plannedEnd,
        'covered_at': coveredAt,
        'notes': notes,
        'sort': sort,
      };

  bool get covered => coveredAt != null && coveredAt!.isNotEmpty;

  /// "Ch 3 · Kinematics" when numbered.
  String get label => chapterNo != null ? 'Ch $chapterNo · $title' : title;
}

enum ChapterState { covered, coveredLate, overdue, behind, inProgress, upcoming, unplanned }

/// Planned end passed by more than this many days without coverage → red "Overdue" instead of amber "Behind".
const kOverdueAfterDays = 7;

ChapterState chapterState(SyllabusChapter c, DateTime today) {
  final end = parseDay(c.plannedEnd);
  final start = parseDay(c.plannedStart);
  final covered = parseDay(c.coveredAt);
  final t = DateTime.utc(today.year, today.month, today.day);
  if (covered != null) return end != null && covered.isAfter(end) ? ChapterState.coveredLate : ChapterState.covered;
  if (end != null && t.isAfter(end)) return t.difference(end).inDays > kOverdueAfterDays ? ChapterState.overdue : ChapterState.behind;
  if (start != null && !t.isBefore(start)) return ChapterState.inProgress;
  if (start != null || end != null) return ChapterState.upcoming;
  return ChapterState.unplanned;
}

/// Days past the planned end (0 when not late / covered / unplanned).
int daysLate(SyllabusChapter c, DateTime today) {
  final end = parseDay(c.plannedEnd);
  if (end == null || c.covered) return 0;
  final d = DateTime.utc(today.year, today.month, today.day).difference(end).inDays;
  return d > 0 ? d : 0;
}

class SyllabusSummary {
  final int total;
  final int covered;
  /// Planned end passed, not covered (amber + red).
  final int behind;
  /// Of [behind], more than [kOverdueAfterDays] late (red).
  final int overdue;
  /// Chapters whose planned end is on/before today — what "on schedule" means today.
  final int expectedByToday;
  const SyllabusSummary({required this.total, required this.covered, required this.behind, required this.overdue, required this.expectedByToday});

  int get percent => total == 0 ? 0 : (covered * 100 / total).round();
  bool get isBehind => behind > 0;
  static const empty = SyllabusSummary(total: 0, covered: 0, behind: 0, overdue: 0, expectedByToday: 0);
}

SyllabusSummary summarizeSyllabus(Iterable<SyllabusChapter> chapters, DateTime today) {
  var total = 0, covered = 0, behind = 0, overdue = 0, expected = 0;
  final t = DateTime.utc(today.year, today.month, today.day);
  for (final c in chapters) {
    total++;
    if (c.covered) covered++;
    final end = parseDay(c.plannedEnd);
    if (end != null && !end.isAfter(t)) expected++;
    final s = chapterState(c, today);
    if (s == ChapterState.behind || s == ChapterState.overdue) behind++;
    if (s == ChapterState.overdue) overdue++;
  }
  return SyllabusSummary(total: total, covered: covered, behind: behind, overdue: overdue, expectedByToday: expected);
}

// "Ch 3: x" / "Chapter 3 x" / "Unit 2 - x" (word + number), "3. x" / "3) x" (number + separator), "• x" (bullet).
final _chapterPrefixes = [
  RegExp(r'^(?:[-*•▪◦]\s*)?(?:ch(?:apter)?|unit|lesson)\.?\s*(\d{1,4})\s*[).:\-–]?\s*', caseSensitive: false),
  RegExp(r'^(?:[-*•▪◦]\s*)?(\d{1,4})\s*[).:\-–]\s*'),
  RegExp(r'^[-*•▪◦]\s*()'),
];

/// Pasted list → chapters. One per line; "1. Title", "Ch 3: Title", "Chapter 4 - Title", "• Title" all work.
/// A leading number becomes chapter_no. Blank lines and duplicates (case-insensitive) are dropped; max 100 lines.
List<({int? no, String title})> parseChapterLines(String text) {
  final out = <({int? no, String title})>[];
  final seen = <String>{};
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    var title = line;
    int? no;
    for (final re in _chapterPrefixes) {
      final m = re.firstMatch(line);
      if (m == null) continue;
      final rest = line.substring(m.end).trim();
      if (rest.isNotEmpty) {
        title = rest;
        no = int.tryParse(m.group(1) ?? '');
      }
      break;
    }
    if (title.length > 200) title = title.substring(0, 200).trim();
    if (title.isEmpty || !seen.add(title.toLowerCase())) continue;
    out.add((no: no, title: title));
    if (out.length >= 100) break;
  }
  return out;
}

/// Back-to-back planned windows: chapter i runs [start + i*days, start + (i+1)*days - 1].
List<({String start, String end})> planWindows(int count, DateTime start, int daysPerChapter) {
  final d = daysPerChapter < 1 ? 1 : daysPerChapter;
  final s0 = DateTime.utc(start.year, start.month, start.day);
  return [
    for (var i = 0; i < count; i++) (start: dayString(s0.add(Duration(days: i * d))), end: dayString(s0.add(Duration(days: (i + 1) * d - 1)))),
  ];
}

// =====================================================================================================================
// Mastery (T4)
// =====================================================================================================================

class MasteryChapter {
  final String id;
  final String title;
  final int? chapterNo;
  final bool covered;
  const MasteryChapter(this.id, this.title, this.chapterNo, this.covered);
  String get label => chapterNo != null ? 'Ch $chapterNo · $title' : title;
}

class MasteryStudent {
  final String id;
  final String name;
  const MasteryStudent(this.id, this.name);
}

class MasteryCell {
  final double earned;
  final double possible;
  const MasteryCell(this.earned, this.possible);
  double get pct => possible <= 0 ? 0 : (earned / possible * 100).clamp(0, 100).toDouble();
}

class MasteryGrid {
  final List<MasteryChapter> chapters;
  final List<MasteryStudent> students;
  final Map<String, MasteryCell> _cells; // '$studentId|$chapterId'
  MasteryGrid(this.chapters, this.students, this._cells);

  MasteryCell? cell(String studentId, String chapterId) => _cells['$studentId|$chapterId'];

  /// Mean of the students' chapter % (students with data only); null when nobody has data.
  double? chapterAverage(String chapterId) {
    var sum = 0.0, n = 0;
    for (final s in students) {
      final c = cell(s.id, chapterId);
      if (c != null) {
        sum += c.pct;
        n++;
      }
    }
    return n == 0 ? null : sum / n;
  }

  /// Weighted overall % for one student across chapters (marks-weighted).
  double? studentOverall(String studentId) {
    var e = 0.0, p = 0.0;
    for (final ch in chapters) {
      final c = cell(studentId, ch.id);
      if (c != null) {
        e += c.earned;
        p += c.possible;
      }
    }
    return p <= 0 ? null : (e / p * 100).clamp(0, 100).toDouble();
  }

  bool get hasData => _cells.isNotEmpty;

  /// Weakest first: students by overall %, chapters by class average (no-data last, then by syllabus order).
  MasteryGrid sortedWeakestFirst() {
    final st = [...students]..sort((a, b) => _cmpNullLast(studentOverall(a.id), studentOverall(b.id), a.name.compareTo(b.name)));
    final order = {for (var i = 0; i < chapters.length; i++) chapters[i].id: i};
    final ch = [...chapters]..sort((a, b) => _cmpNullLast(chapterAverage(a.id), chapterAverage(b.id), order[a.id]!.compareTo(order[b.id]!)));
    return MasteryGrid(ch, st, _cells);
  }
}

int _cmpNullLast(double? a, double? b, int tie) {
  if (a == null && b == null) return tie;
  if (a == null) return 1;
  if (b == null) return -1;
  final c = a.compareTo(b);
  return c != 0 ? c : tie;
}

/// `learning_batch_mastery` payload → grid.
MasteryGrid parseMasteryGrid(Map<String, dynamic> j) {
  final chapters = [
    for (final c in asList(j['chapters']) ?? const [])
      if (c is Map) MasteryChapter('${c['id']}', '${c['title'] ?? ''}', asInt(c['chapter_no']), c['covered_at'] != null),
  ];
  final students = [
    for (final s in asList(j['students']) ?? const [])
      if (s is Map) MasteryStudent('${s['id']}', '${s['name'] ?? 'Student'}'),
  ];
  final cells = <String, MasteryCell>{};
  for (final c in asList(j['cells']) ?? const []) {
    if (c is! Map) continue;
    final p = asDouble(c['p']) ?? 0;
    if (p <= 0) continue;
    cells['${c['s']}|${c['c']}'] = MasteryCell(asDouble(c['e']) ?? 0, p);
  }
  return MasteryGrid(chapters, students, cells);
}

/// Weak threshold for "select weak students" and tips.
const kWeakPct = 50.0;
const kStrongPct = 75.0;

/// Heatmap colour: red < 40 ≤ amber < 60 ≤ lime < 75 ≤ green; null = no data.
Color? masteryColor(double? pct) {
  if (pct == null) return null;
  if (pct < 40) return Palette.rose[500];
  if (pct < 60) return Palette.amber[400];
  if (pct < 75) return Palette.green[300];
  return Palette.emerald[500];
}

// =====================================================================================================================
// Insights (S5)
// =====================================================================================================================

class ScoreRange {
  final double low;
  final double mid;
  final double high;
  const ScoreRange(this.low, this.mid, this.high);
}

class ScorePrediction {
  /// Next exam, from the weighted trend.
  final ScoreRange next;
  /// Steady level (recency-weighted mean) — the honest "board readiness" estimate.
  final ScoreRange level;
  /// % points per exam (recency-weighted least squares).
  final double slope;
  final int samples;
  final String confidence;
  const ScorePrediction({required this.next, required this.level, required this.slope, required this.samples, required this.confidence});
}

double _clampPct(double v) => v.isNaN ? 0 : v.clamp(0, 100).toDouble();

/// Weighted linear trend over the last [window] exam percentages (oldest first). Recent exams weigh more (w = i + 1).
/// Slope is capped at ±15 points/exam so one outlier can't project 0 or 100. The range widens with scatter and with
/// few samples. Null when there are no scores.
ScorePrediction? predictScore(List<double> pcts, {int window = 8}) {
  if (pcts.isEmpty) return null;
  final ys = pcts.length > window ? pcts.sublist(pcts.length - window) : pcts;
  final n = ys.length;
  var sw = 0.0, sx = 0.0, sy = 0.0;
  for (var i = 0; i < n; i++) {
    final w = i + 1.0;
    sw += w;
    sx += w * i;
    sy += w * ys[i];
  }
  final xm = sx / sw, ym = sy / sw;
  var num_ = 0.0, den = 0.0;
  for (var i = 0; i < n; i++) {
    final w = i + 1.0;
    num_ += w * (i - xm) * (ys[i] - ym);
    den += w * (i - xm) * (i - xm);
  }
  final slope = den == 0 ? 0.0 : (num_ / den).clamp(-15.0, 15.0).toDouble();
  final intercept = ym - slope * xm;
  var ss = 0.0;
  for (var i = 0; i < n; i++) {
    final r = ys[i] - (intercept + slope * i);
    ss += (i + 1) * r * r;
  }
  final sd = math.sqrt(ss / sw);
  final spread = math.max(4.0, sd * 1.5) + (n < 3 ? 10 : n < 5 ? 4 : 0);
  final mid = _clampPct(intercept + slope * n);
  final lvl = _clampPct(ym);
  final confidence = n < 3
      ? 'Low confidence · only $n exam${n == 1 ? '' : 's'}'
      : sd <= 6 && n >= 5
          ? 'High confidence'
          : sd <= 12
              ? 'Moderate confidence'
              : 'Low confidence · scores vary a lot';
  return ScorePrediction(
    next: ScoreRange(_clampPct(mid - spread), mid, _clampPct(mid + spread)),
    level: ScoreRange(_clampPct(lvl - spread), lvl, _clampPct(lvl + spread)),
    slope: slope,
    samples: n,
    confidence: confidence,
  );
}

class InsightExam {
  final String id;
  final String name;
  final String date;
  final double score;
  final double total;
  final int rank;
  final int classSize;
  final double classAvg;
  final double topScore;
  final String? chapterId;
  const InsightExam({required this.id, required this.name, required this.date, required this.score, required this.total, required this.rank, required this.classSize, required this.classAvg, required this.topScore, this.chapterId});

  factory InsightExam.fromJson(Map<String, dynamic> j) => InsightExam(
        id: '${j['id']}',
        name: '${j['name'] ?? 'Exam'}',
        date: '${j['exam_date'] ?? ''}',
        score: asDouble(j['score']) ?? 0,
        total: asDouble(j['total_marks']) ?? 100,
        rank: asInt(j['rank']) ?? 1,
        classSize: asInt(j['class_size']) ?? 1,
        classAvg: asDouble(j['class_avg']) ?? 0,
        topScore: asDouble(j['top_score']) ?? 0,
        chapterId: j['chapter_id'] as String?,
      );

  double get pct => total <= 0 ? 0 : _clampPct(score / total * 100);
  double get avgPct => total <= 0 ? 0 : _clampPct(classAvg / total * 100);
  double get topPct => total <= 0 ? 0 : _clampPct(topScore / total * 100);
}

class ChapterMastery {
  final String chapterId;
  final String title;
  final double pct;
  final double possible;
  const ChapterMastery(this.chapterId, this.title, this.pct, this.possible);
}

class TipInput {
  final List<ChapterMastery> weak; // weakest first
  final ChapterMastery? strongest;
  final double? attendanceLastMonth;
  final double? homeworkOnTime; // 0-100
  final int homeworkMissed;
  final ScorePrediction? prediction;
  final InsightExam? lastExam;
  final int syllabusBehind;
  const TipInput({this.weak = const [], this.strongest, this.attendanceLastMonth, this.homeworkOnTime, this.homeworkMissed = 0, this.prediction, this.lastExam, this.syllabusBehind = 0});
}

/// Up to 3 rule-based next steps, most urgent first. Always returns at least one line.
List<String> insightTips(TipInput d) {
  final tips = <(int, String)>[];
  if (d.weak.isNotEmpty) {
    final w = d.weak.first;
    tips.add((w.pct < 40 ? 0 : 2, 'Revise "${w.title}" first — mastery is ${w.pct.round()}%. Re-do its quiz questions and ask your tutor for a practice set.'));
    if (d.weak.length > 1) tips.add((5, 'Next, strengthen "${d.weak[1].title}" (${d.weak[1].pct.round()}%).'));
  }
  final att = d.attendanceLastMonth;
  if (att != null && att < 75) tips.add((1, 'Attendance last month was ${att.round()}%. Missing classes is the fastest way to fall behind — aim for 90%+.'));
  final hw = d.homeworkOnTime;
  if (hw != null && hw < 70) {
    tips.add((3, 'Only ${hw.round()}% of homework was on time${d.homeworkMissed > 0 ? ' and ${d.homeworkMissed} not submitted' : ''}. Set a fixed daily homework slot.'));
  }
  final p = d.prediction;
  if (p != null && p.samples >= 3 && p.slope <= -3) {
    tips.add((1, 'Scores are slipping about ${p.slope.abs().round()} points per exam. Review the last two papers\' mistakes before the next test.'));
  }
  final last = d.lastExam;
  if (last != null && last.classSize > 1 && last.topPct - last.pct >= 20) {
    tips.add((4, 'You were ${(last.topPct - last.pct).round()} points behind the topper in ${last.name}. Compare answers with the model solutions.'));
  }
  if (d.syllabusBehind > 0) {
    tips.add((4, 'Your batch is behind on ${d.syllabusBehind} chapter${d.syllabusBehind == 1 ? '' : 's'}. Read ahead at home so the catch-up classes feel easy.'));
  }
  if (p != null && p.samples >= 3 && p.slope >= 3) tips.add((6, 'Great momentum — up about ${p.slope.round()} points per exam. Keep the same routine.'));
  if (d.strongest != null && d.strongest!.pct >= kStrongPct) {
    tips.add((7, '"${d.strongest!.title}" is a strength (${d.strongest!.pct.round()}%). Use timed mock tests to keep it sharp.'));
  }
  tips.sort((a, b) => a.$1.compareTo(b.$1));
  final out = [for (final t in tips) t.$2].take(3).toList();
  if (out.isEmpty) out.add('Take a mock test this week — it gives a clear picture of strengths and weak chapters.');
  return out;
}

// =====================================================================================================================
// Mock tests (S7)
// =====================================================================================================================

class MockSection {
  final String name;
  final int count;
  const MockSection(this.name, this.count);
  Map<String, dynamic> toJson() => {'name': name, 'count': count};
}

List<MockSection> parseSections(Object? raw, int questionCount) {
  final out = <MockSection>[];
  var used = 0;
  for (final s in asList(raw) ?? const []) {
    if (s is! Map) continue;
    final n = (asInt(s['count']) ?? 0).clamp(0, questionCount - used);
    if (n <= 0) continue;
    final name = '${s['name'] ?? ''}'.trim();
    out.add(MockSection(name.isEmpty ? 'Section ${out.length + 1}' : name, n));
    used += n;
  }
  if (used < questionCount) out.add(MockSection(out.isEmpty ? 'All questions' : 'Other', questionCount - used));
  return out;
}

/// Section index of original question [index] (sections are contiguous over the original order).
int sectionOf(int index, List<MockSection> sections) {
  var end = 0;
  for (var i = 0; i < sections.length; i++) {
    end += sections[i].count;
    if (index < end) return i;
  }
  return sections.isEmpty ? 0 : sections.length - 1;
}

class MockAnswer {
  final int? choice;
  final int time; // seconds spent
  final bool review;
  const MockAnswer({this.choice, this.time = 0, this.review = false});
  MockAnswer copyWith({int? choice, bool clearChoice = false, int? time, bool? review}) =>
      MockAnswer(choice: clearChoice ? null : (choice ?? this.choice), time: time ?? this.time, review: review ?? this.review);
  Map<String, dynamic> toJson() => {'choice': choice, 'time': time, 'review': review};
  factory MockAnswer.fromJson(Object? j) {
    if (j is! Map) return const MockAnswer();
    return MockAnswer(choice: asInt(j['choice']), time: (asInt(j['time']) ?? 0).clamp(0, 86400), review: j['review'] == true);
  }
}

Map<int, MockAnswer> parseMockAnswers(Object? raw) {
  final out = <int, MockAnswer>{};
  if (raw is Map) {
    raw.forEach((k, v) {
      final i = int.tryParse('$k');
      if (i != null && i >= 0) out[i] = MockAnswer.fromJson(v);
    });
  }
  return out;
}

Map<String, dynamic> encodeMockAnswers(Map<int, MockAnswer> a) => {for (final e in a.entries) '${e.key}': e.value.toJson()};

/// OMR palette state of one question.
enum PaletteState { notVisited, notAnswered, answered, review, answeredReview }

PaletteState paletteState(MockAnswer? a, bool visited) {
  final answered = a?.choice != null;
  if (a?.review == true) return answered ? PaletteState.answeredReview : PaletteState.review;
  if (answered) return PaletteState.answered;
  return visited ? PaletteState.notAnswered : PaletteState.notVisited;
}

enum Verdict { correct, wrong, skipped }

class MockQ {
  final int? correctIndex;
  final double points;
  const MockQ(this.correctIndex, this.points);
}

class SectionScore {
  final String name;
  final double score;
  final double max;
  final int correct, wrong, skipped, time;
  const SectionScore(this.name, this.score, this.max, this.correct, this.wrong, this.skipped, this.time);
  double? get accuracy => correct + wrong == 0 ? null : correct * 100 / (correct + wrong);
}

class MockScore {
  final double score;
  final double max;
  final int correct, wrong, skipped;
  final List<Verdict> verdicts;
  final List<SectionScore> sections;
  const MockScore(this.score, this.max, this.correct, this.wrong, this.skipped, this.verdicts, this.sections);
  /// Correct out of attempted, null when nothing was attempted.
  double? get accuracy => correct + wrong == 0 ? null : correct * 100 / (correct + wrong);
}

/// Same rule as the server (`mock_finalize`): + points for correct, − [negative] per wrong, 0 for skipped.
MockScore scoreMock(List<MockQ> questions, Map<int, MockAnswer> answers, double negative, List<MockSection> sections) {
  var score = 0.0, max = 0.0;
  var correct = 0, wrong = 0, skipped = 0;
  final verdicts = <Verdict>[];
  final secs = sections.isEmpty ? [MockSection('All questions', questions.length)] : sections;
  final sScore = List<double>.filled(secs.length, 0), sMax = List<double>.filled(secs.length, 0);
  final sC = List<int>.filled(secs.length, 0), sW = List<int>.filled(secs.length, 0), sS = List<int>.filled(secs.length, 0), sT = List<int>.filled(secs.length, 0);
  for (var i = 0; i < questions.length; i++) {
    final q = questions[i];
    final pts = q.points < 1 ? 1.0 : q.points;
    final a = answers[i];
    final si = sectionOf(i, secs);
    max += pts;
    sMax[si] += pts;
    sT[si] += a?.time ?? 0;
    final Verdict v;
    if (a?.choice == null) {
      v = Verdict.skipped;
      skipped++;
      sS[si]++;
    } else if (q.correctIndex != null && a!.choice == q.correctIndex) {
      v = Verdict.correct;
      correct++;
      sC[si]++;
      score += pts;
      sScore[si] += pts;
    } else {
      v = Verdict.wrong;
      wrong++;
      sW[si]++;
      score -= negative;
      sScore[si] -= negative;
    }
    verdicts.add(v);
  }
  return MockScore(score, max, correct, wrong, skipped, verdicts, [
    for (var i = 0; i < secs.length; i++) SectionScore(secs[i].name, sScore[i], sMax[i], sC[i], sW[i], sS[i], sT[i]),
  ]);
}

class Standing {
  final int rank;
  final int total;
  /// % of submitted attempts scoring at or below this score (topper = 100).
  final double percentile;
  final double top;
  final double average;
  const Standing(this.rank, this.total, this.percentile, this.top, this.average);
}

/// Rank (1 + higher scores), percentile and class stats among submitted attempts. [scores] may or may not include
/// [mine]; null when there are no scores at all.
Standing? standingOf(double mine, List<double> scores) {
  final all = scores.isEmpty ? [mine] : scores;
  final higher = all.where((s) => s > mine + 1e-9).length;
  final atOrBelow = all.where((s) => s <= mine + 1e-9).length;
  final top = all.reduce(math.max);
  final avg = all.fold<double>(0, (a, b) => a + b) / all.length;
  return Standing(higher + 1, all.length, atOrBelow * 100 / all.length, top, avg);
}

/// Countdown text: h:mm:ss over an hour, else m:ss. Negative → 0:00.
String formatCountdown(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final ss = sec.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// "1m 05s" / "45s" for per-question time.
String formatSpent(int seconds) => seconds >= 60 ? '${seconds ~/ 60}m ${(seconds % 60).toString().padLeft(2, '0')}s' : '${seconds}s';

/// 2 → "2", 2.5 → "2.5", 2.25 → "2.25".
String fmtNum(num v) {
  if (v == v.roundToDouble()) return v.round().toString();
  final s = v.toStringAsFixed(2);
  return s.endsWith('0') ? s.substring(0, s.length - 1) : s;
}

enum MockWindow { upcoming, live, closed }

MockWindow mockWindow(DateTime now, DateTime? opensAt, DateTime? closesAt) {
  if (opensAt != null && now.isBefore(opensAt)) return MockWindow.upcoming;
  if (closesAt != null && !now.isBefore(closesAt)) return MockWindow.closed;
  return MockWindow.live;
}
