/// Data layer + pure helpers of RN `screens/student/ResultsScreen.tsx` (loadResults, parseGradeValue,
/// category / subject metadata, section headers).
library;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/supabase.dart';
import '../../../lib/isolates.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../paging/paged_by_ids.dart';

enum ResultCategory { tuition, school, test, homework, quiz }

enum ResultSource { exam, test, homework }

class MarksheetPhoto {
  final String url;
  final String? name;
  const MarksheetPhoto({required this.url, this.name});
  Map<String, dynamic> toJson() => {'url': url, if (name != null) 'name': name};
  factory MarksheetPhoto.fromJson(Map<String, dynamic> j) => MarksheetPhoto(url: (j['url'] ?? '').toString(), name: j['name'] as String?);
}

class ResultItem {
  final String id;
  final ResultCategory category;
  final ResultSource source;
  final String title;
  final String? date;
  final String? batchName;
  /// `batches.subject` of the evaluation's batch (the "By subject" trend groups on it); null in caches written
  /// before it was read, and on rows without a batch.
  final String? subject;
  final String? remarks;
  final num? score;
  final num? totalMarks;
  final double? percentage;
  final String? rawGrade;
  final String? marksheetUrl;
  final String? marksheetFileName;
  final List<MarksheetPhoto>? marksheetPhotos;

  const ResultItem({
    required this.id,
    required this.category,
    required this.source,
    required this.title,
    required this.date,
    required this.batchName,
    this.subject,
    required this.remarks,
    required this.score,
    required this.totalMarks,
    required this.percentage,
    required this.rawGrade,
    this.marksheetUrl,
    this.marksheetFileName,
    this.marksheetPhotos,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category.name,
        'source': source.name,
        'title': title,
        'date': date,
        'batchName': batchName,
        'subject': subject,
        'remarks': remarks,
        'score': score,
        'totalMarks': totalMarks,
        'percentage': percentage,
        'rawGrade': rawGrade,
        'marksheetUrl': marksheetUrl,
        'marksheetFileName': marksheetFileName,
        'marksheetPhotos': marksheetPhotos?.map((p) => p.toJson()).toList(),
      };

  factory ResultItem.fromJson(Map<String, dynamic> j) => ResultItem(
        id: (j['id'] ?? '').toString(),
        category: ResultCategory.values.firstWhere((c) => c.name == j['category'], orElse: () => ResultCategory.tuition),
        source: ResultSource.values.firstWhere((s) => s.name == j['source'], orElse: () => ResultSource.exam),
        title: (j['title'] ?? '').toString(),
        date: j['date'] as String?,
        batchName: j['batchName'] as String?,
        subject: j['subject'] as String?,
        remarks: j['remarks'] as String?,
        score: j['score'] as num?,
        totalMarks: j['totalMarks'] as num?,
        percentage: (j['percentage'] as num?)?.toDouble(),
        rawGrade: j['rawGrade'] as String?,
        marksheetUrl: j['marksheetUrl'] as String?,
        marksheetFileName: j['marksheetFileName'] as String?,
        marksheetPhotos: (j['marksheetPhotos'] as List?)?.map((p) => MarksheetPhoto.fromJson((p as Map).cast<String, dynamic>())).toList(),
      );

  /// The `marks` row id behind an exam result (`exam-<id>`), null for test papers and homework.
  String? get markId => source == ResultSource.exam ? id.substring('exam-'.length) : null;

  ResultItem withMarksheet({String? url, String? fileName, List<MarksheetPhoto>? photos}) => ResultItem(
        id: id,
        category: category,
        source: source,
        title: title,
        date: date,
        batchName: batchName,
        subject: subject,
        remarks: remarks,
        score: score,
        totalMarks: totalMarks,
        percentage: percentage,
        rawGrade: rawGrade,
        marksheetUrl: url,
        marksheetFileName: fileName,
        marksheetPhotos: photos,
      );
}

class ExamStats {
  final int totalExams;
  final double averageScore;
  final double highestScore;
  final double lowestScore;
  final int passCount;
  final int failCount;
  final int numericResultCount;
  final double? recentTrend;
  const ExamStats({
    required this.totalExams,
    required this.averageScore,
    required this.highestScore,
    required this.lowestScore,
    required this.passCount,
    required this.failCount,
    required this.numericResultCount,
    required this.recentTrend,
  });

  Map<String, dynamic> toJson() => {
        'totalExams': totalExams,
        'averageScore': averageScore,
        'highestScore': highestScore,
        'lowestScore': lowestScore,
        'passCount': passCount,
        'failCount': failCount,
        'numericResultCount': numericResultCount,
        'recentTrend': recentTrend,
      };

  factory ExamStats.fromJson(Map<String, dynamic> j) => ExamStats(
        totalExams: (j['totalExams'] as num?)?.toInt() ?? 0,
        averageScore: (j['averageScore'] as num?)?.toDouble() ?? 0,
        highestScore: (j['highestScore'] as num?)?.toDouble() ?? 0,
        lowestScore: (j['lowestScore'] as num?)?.toDouble() ?? 0,
        passCount: (j['passCount'] as num?)?.toInt() ?? 0,
        failCount: (j['failCount'] as num?)?.toInt() ?? 0,
        numericResultCount: (j['numericResultCount'] as num?)?.toInt() ?? 0,
        recentTrend: (j['recentTrend'] as num?)?.toDouble(),
      );
}

class StudentResultsData {
  final List<ResultItem> results;
  final ExamStats stats;
  const StudentResultsData({required this.results, required this.stats});

  Map<String, dynamic> toJson() => {'results': results.map((r) => r.toJson()).toList(), 'stats': stats.toJson()};
  factory StudentResultsData.fromJson(Object? j) {
    final m = (j as Map).cast<String, dynamic>();
    return StudentResultsData(
      results: ((m['results'] as List?) ?? const []).map((r) => ResultItem.fromJson((r as Map).cast<String, dynamic>())).toList(),
      stats: ExamStats.fromJson(((m['stats'] as Map?) ?? const {}).cast<String, dynamic>()),
    );
  }
}

// Compiled once: every graded row of the history goes through these.
final _fraction = RegExp(r'^(\d{1,3})\s*/\s*(\d{1,3})$');
final _number = RegExp(r'^\d+(\.\d+)?$');

/// "46/60" → 76.67%, "82" → 82/100; anything else null.
({num score, num total, double percentage})? parseGradeValue(String? grade) {
  final t = (grade ?? '').trim();
  if (t.isEmpty) return null;
  final frac = _fraction.firstMatch(t);
  if (frac != null) {
    final s = num.parse(frac[1]!);
    final tot = num.parse(frac[2]!);
    return tot > 0 ? (score: s, total: tot, percentage: s / tot * 100) : null;
  }
  if (_number.hasMatch(t)) {
    final n = num.parse(t);
    return (score: n, total: 100, percentage: n.toDouble());
  }
  return null;
}

String? _s(Object? v) => v is String ? v : null;
num? _n(Object? v) => v is num ? v : (v is String ? num.tryParse(v) : null);

/// JS `Math.round(x * 10) / 10`.
double _r1(double x) => (x * 10).round() / 10;

Map<String, dynamic>? _m(Object? v) => v is Map ? v.cast<String, dynamic>() : null;

/// Every graded row of one kind, read to the end (1000 at a time) with its parent and batch name embedded:
/// one request where there used to be three in a row (rows, then parents by id, then batch names).
Future<List<Map<String, dynamic>>> _graded(String table, String cols, String uid, {bool gradedOnly = true}) => fetchAllRows((from, to) {
      final q = supabase.from(table).select(cols).eq('student_id', uid);
      return (gradedOnly ? q.not('grade', 'is', null) : q).order('id').range(from, to);
    });

/// The index of the Results screen: every evaluation with what the statistics, the filter pills, the search
/// and the card text need — and without the marksheet columns, which load with the visible page
/// ([loadMarksheets]). Three requests in one wave.
Future<StudentResultsData> loadStudentResults(String uid) async {
  final r = await Future.wait([
    _graded('marks', 'id, score, remarks, exam:exam_id(name, category, exam_date, total_marks, batch:batch_id(name, subject))', uid, gradedOnly: false),
    _graded('test_submissions', 'id, grade, feedback, graded_at, submitted_at, paper:test_paper_id(title, test_date, batch:batch_id(name, subject))', uid),
    _graded('homework_submissions', 'id, grade, feedback, graded_at, submitted_at, homework:homework_id(title, due_date, batch:batch_id(name, subject))', uid),
  ]);
  // Mapping, date parsing, sorting and the averages leave the UI thread once the history is long.
  return runHeavy(() => buildStudentResults(marks: r[0], testSubmissions: r[1], homeworkSubmissions: r[2]), size: (r[0].length + r[1].length + r[2].length) * 256);
}

/// Pure: rows (with their embedded parents) to the sorted result list and its statistics.
StudentResultsData buildStudentResults({required List<Map<String, dynamic>> marks, required List<Map<String, dynamic>> testSubmissions, required List<Map<String, dynamic>> homeworkSubmissions}) {
  final results = <ResultItem>[];
  String? batchName(Map<String, dynamic> parent) => _s(_m(parent['batch'])?['name']);
  String? subject(Map<String, dynamic> parent) => _s(_m(parent['batch'])?['subject']);

  for (final m in marks) {
    final exam = _m(m['exam']);
    if (exam == null) continue;
    final total = (_n(exam['total_marks']) ?? 0) != 0 ? _n(exam['total_marks'])! : 100;
    final score = _n(m['score']);
    results.add(ResultItem(
      id: 'exam-${m['id']}',
      category: m['remarks'] == 'Auto-graded online quiz'
          ? ResultCategory.quiz
          : exam['category'] == 'school'
              ? ResultCategory.school
              : ResultCategory.tuition,
      source: ResultSource.exam,
      title: (exam['name'] ?? '').toString(),
      date: _s(exam['exam_date']),
      batchName: batchName(exam),
      subject: subject(exam),
      remarks: _s(m['remarks']),
      score: score,
      totalMarks: total,
      percentage: score == null ? null : score / total * 100,
      rawGrade: null,
    ));
  }

  for (final s in testSubmissions) {
    final p = _m(s['paper']);
    if (p == null) continue;
    final g = parseGradeValue(_s(s['grade']));
    results.add(ResultItem(
      id: 'test-${s['id']}',
      category: ResultCategory.test,
      source: ResultSource.test,
      title: (p['title'] ?? '').toString(),
      date: _s(p['test_date']) ?? _s(s['graded_at']) ?? _s(s['submitted_at']),
      batchName: batchName(p),
      subject: subject(p),
      remarks: _s(s['feedback']),
      rawGrade: _s(s['grade']),
      score: g?.score,
      totalMarks: g?.total,
      percentage: g?.percentage,
    ));
  }

  for (final s in homeworkSubmissions) {
    final h = _m(s['homework']);
    if (h == null) continue;
    final g = parseGradeValue(_s(s['grade']));
    results.add(ResultItem(
      id: 'hw-${s['id']}',
      category: ResultCategory.homework,
      source: ResultSource.homework,
      title: (h['title'] ?? '').toString(),
      date: _s(h['due_date']) ?? _s(s['graded_at']) ?? _s(s['submitted_at']),
      batchName: batchName(h),
      subject: subject(h),
      remarks: _s(s['feedback']),
      rawGrade: _s(s['grade']),
      score: g?.score,
      totalMarks: g?.total,
      percentage: g?.percentage,
    ));
  }

  // Newest first; each date is parsed once, and the id settles ties so the order is the same on every load.
  final at = {for (final r in results) r.id: r.date == null ? 0 : (DateTime.tryParse(r.date!)?.millisecondsSinceEpoch ?? 0)};
  results.sort((a, b) {
    final d = at[b.id]! - at[a.id]!;
    return d != 0 ? d : a.id.compareTo(b.id);
  });
  return StudentResultsData(results: results, stats: computeExamStats(results));
}

/// [results] newest first (the recent trend compares the three latest against the rest).
ExamStats computeExamStats(List<ResultItem> results) {
  final pcts = results.map((r) => r.percentage).whereType<double>().toList();
  if (pcts.isEmpty) {
    return ExamStats(totalExams: results.length, averageScore: 0, highestScore: 0, lowestScore: 0, passCount: 0, failCount: 0, numericResultCount: 0, recentTrend: null);
  }
  double sum(List<double> xs) => xs.fold(0.0, (a, b) => a + b);
  final avg = sum(pcts) / pcts.length;
  final passCount = pcts.where((p) => p >= 40).length;
  double? recentTrend;
  if (pcts.length >= 2) {
    final cut = pcts.length < 3 ? pcts.length : 3;
    final recent = pcts.sublist(0, cut);
    final older = pcts.sublist(cut);
    final ra = sum(recent) / recent.length;
    recentTrend = older.isNotEmpty ? _r1(ra - sum(older) / older.length) : _r1(pcts[0] - avg);
  }
  return ExamStats(
    totalExams: results.length,
    averageScore: _r1(avg),
    highestScore: _r1(pcts.reduce((a, b) => a > b ? a : b)),
    lowestScore: _r1(pcts.reduce((a, b) => a < b ? a : b)),
    passCount: passCount,
    failCount: pcts.length - passCount,
    numericResultCount: pcts.length,
    recentTrend: recentTrend,
  );
}

/// The visible page: [page] as it sits in the index, exam results completed with their marksheet (the only
/// columns the index leaves out). A page without exam results needs no request at all.
Future<List<ResultItem>> loadResultRows(List<ResultItem> page) async {
  final markIds = [for (final r in page) ?r.markId];
  if (markIds.isEmpty) return page;
  final parts = await Future.wait([
    for (final ids in idChunks(markIds)) supabase.from('marks').select('id, marksheet_url, marksheet_file_name, marksheet_photos').inFilter('id', ids),
  ]);
  final sheets = {for (final p in parts) for (final m in p) (m['id'] ?? '').toString(): m};
  return [
    for (final r in page)
      () {
        final m = sheets[r.markId];
        if (m == null) return r;
        final photos = m['marksheet_photos'];
        return r.withMarksheet(
          url: _s(m['marksheet_url']),
          fileName: _s(m['marksheet_file_name']),
          photos: photos is List ? photos.whereType<Map>().map((p) => MarksheetPhoto.fromJson(p.cast<String, dynamic>())).toList() : null,
        );
      }(),
  ];
}

class CategoryMeta {
  final String label;
  final BadgeTone tone;
  final IconData icon;
  final String long;
  final Color color;
  final Color bg;
  final Color border;
  const CategoryMeta({required this.label, required this.tone, required this.icon, required this.long, required this.color, required this.bg, required this.border});
}

final categoryMeta = <ResultCategory, CategoryMeta>{
  ResultCategory.tuition: CategoryMeta(label: 'TUITION', tone: BadgeTone.warning, icon: LucideIcons.bookOpen, long: 'Tuition Exam', color: Palette.amber[600]!, bg: const Color.fromRGBO(245, 158, 11, 0.12), border: const Color.fromRGBO(245, 158, 11, 0.25)),
  ResultCategory.school: CategoryMeta(label: 'SCHOOL EXAM', tone: BadgeTone.success, icon: LucideIcons.school, long: 'School Exam', color: Palette.emerald[600]!, bg: const Color.fromRGBO(16, 185, 129, 0.12), border: const Color.fromRGBO(16, 185, 129, 0.25)),
  ResultCategory.test: CategoryMeta(label: 'TEST PAPER', tone: BadgeTone.violet, icon: LucideIcons.fileText, long: 'Test Paper', color: Palette.purple[600]!, bg: const Color.fromRGBO(168, 85, 247, 0.12), border: const Color.fromRGBO(168, 85, 247, 0.25)),
  ResultCategory.homework: CategoryMeta(label: 'HOMEWORK', tone: BadgeTone.primary, icon: LucideIcons.clipboardCheck, long: 'Homework', color: Palette.blue[600]!, bg: const Color.fromRGBO(59, 130, 246, 0.12), border: const Color.fromRGBO(59, 130, 246, 0.25)),
  ResultCategory.quiz: CategoryMeta(label: 'ONLINE QUIZ', tone: BadgeTone.indigo, icon: LucideIcons.listChecks, long: 'Online Quiz', color: Palette.indigo[600]!, bg: const Color.fromRGBO(99, 102, 241, 0.12), border: const Color.fromRGBO(99, 102, 241, 0.25)),
};

class SubjectMeta {
  final IconData icon;
  final String label;
  final Color color;
  final Color bg;
  final Color border;
  final Color tagColor;
  const SubjectMeta({required this.icon, required this.label, required this.color, required this.bg, required this.border, required this.tagColor});
}

SubjectMeta getSubjectMeta(String? subjectOrTitle, bool isDark) {
  final s = (subjectOrTitle ?? '').toLowerCase().trim();
  bool has(List<String> keys) => keys.any(s.contains);

  if (has(['sci', 'phys', 'chem', 'bio'])) {
    return SubjectMeta(
      icon: LucideIcons.atom,
      label: 'Science',
      color: isDark ? const Color(0xff34d399) : const Color(0xff059669),
      bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.16) : const Color(0xffecfdf5),
      border: isDark ? const Color.fromRGBO(16, 185, 129, 0.32) : const Color(0xffa7f3d0),
      tagColor: isDark ? const Color(0xff6ee7b7) : const Color(0xff047857),
    );
  }
  if (has(['math', 'alg', 'geom', 'calc', 'arith'])) {
    return SubjectMeta(
      icon: LucideIcons.calculator,
      label: 'Maths',
      color: isDark ? const Color(0xff818cf8) : const Color(0xff4f46e5),
      bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.16) : const Color(0xffeef2ff),
      border: isDark ? const Color.fromRGBO(99, 102, 241, 0.32) : const Color(0xffc7d2fe),
      tagColor: isDark ? const Color(0xffa5b4fc) : const Color(0xff4338ca),
    );
  }
  if (has(['eng', 'gramm', 'lit'])) {
    return SubjectMeta(
      icon: LucideIcons.bookOpen,
      label: 'English',
      color: isDark ? const Color(0xff38bdf8) : const Color(0xff0284c7),
      bg: isDark ? const Color.fromRGBO(14, 165, 233, 0.16) : const Color(0xfff0f9ff),
      border: isDark ? const Color.fromRGBO(14, 165, 233, 0.32) : const Color(0xffbae6fd),
      tagColor: isDark ? const Color(0xff7dd3fc) : const Color(0xff0369a1),
    );
  }
  if (has(['soc', 'hist', 'geog', 'civ', 'econ'])) {
    return SubjectMeta(
      icon: LucideIcons.globe,
      label: 'Social',
      color: isDark ? const Color(0xfffbbf24) : const Color(0xffd97706),
      bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.16) : const Color(0xfffffbeb),
      border: isDark ? const Color.fromRGBO(245, 158, 11, 0.32) : const Color(0xfffde68a),
      tagColor: isDark ? const Color(0xfffcd34d) : const Color(0xffb45309),
    );
  }
  if (has(['tam', 'hin', 'lang', 'fren', 'sans'])) {
    return SubjectMeta(
      icon: LucideIcons.languages,
      label: 'Language',
      color: isDark ? const Color(0xffc084fc) : const Color(0xff9333ea),
      bg: isDark ? const Color.fromRGBO(168, 85, 247, 0.16) : const Color(0xfffaf5ff),
      border: isDark ? const Color.fromRGBO(168, 85, 247, 0.32) : const Color(0xffe9d5ff),
      tagColor: isDark ? const Color(0xffd8b4fe) : const Color(0xff7e22ce),
    );
  }
  if (has(['comp', 'code', 'it', 'prog', 'cs'])) {
    return SubjectMeta(
      icon: LucideIcons.code,
      label: 'Computer',
      color: isDark ? const Color(0xff60a5fa) : const Color(0xff2563eb),
      bg: isDark ? const Color.fromRGBO(59, 130, 246, 0.16) : const Color(0xffeff6ff),
      border: isDark ? const Color.fromRGBO(59, 130, 246, 0.32) : const Color(0xffbfdbfe),
      tagColor: isDark ? const Color(0xff93c5fd) : const Color(0xff1d4ed8),
    );
  }
  return SubjectMeta(
    icon: LucideIcons.graduationCap,
    label: subjectOrTitle?.isNotEmpty == true ? subjectOrTitle! : 'Academic',
    color: isDark ? const Color(0xffa5b4fc) : const Color(0xff5b4df0),
    bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.14) : const Color(0xfff5f3ff),
    border: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : const Color(0xffddd6fe),
    tagColor: isDark ? const Color(0xffc7d2fe) : const Color(0xff4f46e5),
  );
}

const _monthShort = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
const _dayNames = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];

/// "TODAY • JAN 15, 2024" / "YESTERDAY • …" / "MONDAY • …" / "UNSCHEDULED".
String groupHeader(String key) {
  if (key == 'unscheduled') return 'UNSCHEDULED';
  final d = DateTime.tryParse(key)?.toLocal();
  if (d == null) return 'UNSCHEDULED';
  final now = DateTime.now();
  final y = now.subtract(const Duration(days: 1));
  bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  final f = '${_monthShort[d.month - 1]} ${d.day}, ${d.year}';
  if (same(d, now)) return 'TODAY • $f';
  if (same(d, y)) return 'YESTERDAY • $f';
  return '${_dayNames[d.weekday - 1]} • $f';
}

/// Brand accent used by the Results screen (RN literal `#5B4DF0`).
const resultsAccent = Color(0xff5b4df0);

/// JS number → string: 46 → "46", 46.5 → "46.5".
String numStr(num? v) => v == null ? '' : (v == v.truncate() ? v.toInt().toString() : v.toString());
