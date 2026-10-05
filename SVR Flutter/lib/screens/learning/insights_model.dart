// `learning_student_insights` payload → everything the Insights screen / dashboard card render. Pure.
import '../../models/json_helpers.dart';
import 'learning_logic.dart';

class BatchCoverage {
  final String batchId;
  final String name;
  final SyllabusSummary summary;
  /// Next uncovered chapters in syllabus order (max 3).
  final List<String> next;
  const BatchCoverage(this.batchId, this.name, this.summary, this.next);
}

class Insights {
  final List<InsightExam> exams; // oldest first
  final ScorePrediction? prediction;
  final double? recentAverage; // last 5
  final List<ChapterMastery> mastery; // weakest first
  final List<({String month, double pct, int total})> attendance; // oldest first
  final int hwDue, hwOnTime, hwLate;
  final List<BatchCoverage> coverage;
  final List<String> tips;
  const Insights({
    required this.exams,
    required this.prediction,
    required this.recentAverage,
    required this.mastery,
    required this.attendance,
    required this.hwDue,
    required this.hwOnTime,
    required this.hwLate,
    required this.coverage,
    required this.tips,
  });

  bool get isEmpty => exams.isEmpty && attendance.isEmpty && hwDue == 0 && coverage.every((c) => c.summary.total == 0) && mastery.isEmpty;
  InsightExam? get last => exams.isEmpty ? null : exams.last;
  int get hwMissed => hwDue - hwOnTime - hwLate;
  double? get hwOnTimeRate => hwDue == 0 ? null : hwOnTime * 100 / hwDue;
  List<ChapterMastery> get weak => [for (final m in mastery) if (m.pct < kWeakPct) m];
  List<ChapterMastery> get strong => [for (final m in mastery.reversed) if (m.pct >= kStrongPct) m];
}

Insights buildInsights(Map<String, dynamic> j, DateTime today) {
  final exams = [
    for (final e in asList(j['exams']) ?? const [])
      if (e is Map) InsightExam.fromJson(Map<String, dynamic>.from(e)),
  ]..removeWhere((e) => e.total <= 0);
  final pcts = [for (final e in exams) e.pct];
  final recent = pcts.length > 5 ? pcts.sublist(pcts.length - 5) : pcts;

  final chapters = [for (final c in asList(j['chapters']) ?? const []) if (c is Map) SyllabusChapter.fromJson(Map<String, dynamic>.from(c))];
  final titles = {for (final c in chapters) c.id: c.label};
  final mastery = [
    for (final m in asList(j['mastery']) ?? const [])
      if (m is Map && titles.containsKey('${m['c']}') && (asDouble(m['p']) ?? 0) > 0)
        ChapterMastery('${m['c']}', titles['${m['c']}']!, ((asDouble(m['e']) ?? 0) / asDouble(m['p'])! * 100).clamp(0, 100).toDouble(), asDouble(m['p'])!),
  ]..sort((a, b) => a.pct.compareTo(b.pct));

  final attendance = [
    for (final a in asList(j['attendance']) ?? const [])
      if (a is Map && (asInt(a['total']) ?? 0) > 0) (month: '${a['month']}', pct: (asInt(a['attended']) ?? 0) * 100 / asInt(a['total'])!, total: asInt(a['total'])!),
  ];
  final hw = asMap(j['homework']) ?? const {};

  final byBatch = <String, List<SyllabusChapter>>{};
  for (final c in chapters) {
    (byBatch[c.batchId] ??= []).add(c);
  }
  final coverage = [
    for (final b in asList(j['batches']) ?? const [])
      if (b is Map)
        () {
          final list = byBatch['${b['id']}'] ?? const <SyllabusChapter>[];
          return BatchCoverage('${b['id']}', '${b['name'] ?? 'Batch'}', summarizeSyllabus(list, today), [for (final c in list) if (!c.covered) c.title].take(3).toList());
        }(),
  ];

  final prediction = predictScore(pcts);
  final behind = coverage.fold<int>(0, (a, c) => a + c.summary.behind);
  final hwDue = asInt(hw['due']) ?? 0, hwOnTime = asInt(hw['on_time']) ?? 0, hwLate = asInt(hw['late']) ?? 0;
  final tips = insightTips(TipInput(
    weak: [for (final m in mastery) if (m.pct < kWeakPct) m],
    strongest: mastery.isEmpty ? null : mastery.last,
    attendanceLastMonth: attendance.isEmpty ? null : attendance.last.pct,
    homeworkOnTime: hwDue == 0 ? null : hwOnTime * 100 / hwDue,
    homeworkMissed: hwDue - hwOnTime - hwLate,
    prediction: prediction,
    lastExam: exams.isEmpty ? null : exams.last,
    syllabusBehind: behind,
  ));

  return Insights(
    exams: exams,
    prediction: prediction,
    recentAverage: recent.isEmpty ? null : recent.reduce((a, b) => a + b) / recent.length,
    mastery: mastery,
    attendance: attendance,
    hwDue: hwDue,
    hwOnTime: hwOnTime,
    hwLate: hwLate,
    coverage: coverage,
    tips: tips,
  );
}
