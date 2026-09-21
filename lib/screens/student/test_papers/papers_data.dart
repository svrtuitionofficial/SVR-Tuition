import 'package:intl/intl.dart';

import '../../../core/supabase.dart';
import '../../../models/models.dart';

/// RN `Paper = TestPaper & { batch?: Batch; submission?: TestSubmission | null }`.
class Paper {
  final TestPaper paper;
  final Batch? batch;
  final TestSubmission? submission;
  const Paper({required this.paper, this.batch, this.submission});

  String get id => paper.id;
  String get title => paper.title;
  String? get description => paper.description;
  String? get batchId => paper.batchId;
  String get fileUrl => paper.fileUrl;
  String get testDate => paper.testDate;
  bool get isTuition => paper.testType == TestPaperType.tuition;
  bool get isPending => !isTuition && submission == null;

  Map<String, dynamic> toJson() => {'paper': paper.toJson(), 'batch': batch?.toJson(), 'submission': submission?.toJson()};
  factory Paper.fromJson(Map<String, dynamic> j) => Paper(
        paper: TestPaper.fromJson(Map<String, dynamic>.from(j['paper'] as Map)),
        batch: j['batch'] == null ? null : Batch.fromJson(Map<String, dynamic>.from(j['batch'] as Map)),
        submission: j['submission'] == null ? null : TestSubmission.fromJson(Map<String, dynamic>.from(j['submission'] as Map)),
      );
}

class PapersData {
  final List<Paper> testPapers;
  final List<Batch> batches;
  const PapersData({required this.testPapers, required this.batches});

  Map<String, dynamic> toJson() => {'testPapers': [for (final p in testPapers) p.toJson()], 'batches': [for (final b in batches) b.toJson()]};
  factory PapersData.fromJson(Map<String, dynamic> j) => PapersData(
        testPapers: [for (final p in j['testPapers'] as List) Paper.fromJson(Map<String, dynamic>.from(p as Map))],
        batches: [for (final b in j['batches'] as List) Batch.fromJson(Map<String, dynamic>.from(b as Map))],
      );
}

Future<PapersData> loadPapers(String uid) async {
  final List<Map<String, dynamic>> enr;
  try {
    enr = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true);
  } catch (_) {
    throw Exception('Unable to load test papers right now.');
  }
  final ids = [for (final e in enr) e['batch_id']].whereType<String>().toList();
  // RN reads `.data ?? []` and ignores per-query errors on these three.
  Future<List<Map<String, dynamic>>> safe(Future<List<Map<String, dynamic>>> f) => f.catchError((_) => <Map<String, dynamic>>[]);
  final results = await Future.wait<List<Map<String, dynamic>>>([
    ids.isNotEmpty ? safe(supabase.from('batches').select('*').inFilter('id', ids)) : Future.value(const []),
    safe(supabase.from('test_papers').select('*').eq('student_id', uid)),
    ids.isNotEmpty ? safe(supabase.from('test_papers').select('*').inFilter('batch_id', ids)) : Future.value(const []),
  ]);
  final batches = [for (final b in results[0]) Batch.fromJson(b)];
  final bm = {for (final b in batches) b.id: b};
  final seen = <String, TestPaper>{};
  for (final p in [...results[1], ...results[2]]) {
    final tp = TestPaper.fromJson(p);
    seen[tp.id] = tp;
  }
  List<Map<String, dynamic>> subs = const [];
  try {
    subs = await supabase.from('test_submissions').select('*').eq('student_id', uid);
  } catch (_) {}
  final sm = {for (final s in subs) s['test_paper_id'] as String: TestSubmission.fromJson(s)};
  final testPapers = seen.values.toList()
    ..sort((a, c) => c.testDate.compareTo(a.testDate));
  return PapersData(
    testPapers: [for (final p in testPapers) Paper(paper: p, batch: p.batchId != null ? bm[p.batchId] : null, submission: sm[p.id])],
    batches: batches,
  );
}

/// Section header label for a `test_date` group key.
String dateHeader(String key) {
  if (key == 'unscheduled') return 'Unscheduled Tests';
  final d = DateTime.tryParse(key);
  if (d == null) return key;
  final now = DateTime.now();
  final y = now.subtract(const Duration(days: 1));
  bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  final f = DateFormat('MMM d, y').format(d);
  if (same(d, now)) return 'Today • $f';
  if (same(d, y)) return 'Yesterday • $f';
  return '${DateFormat('EEE').format(d)} • $f';
}
