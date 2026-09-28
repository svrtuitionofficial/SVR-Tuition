/// Data layer of the student Test Papers list: a narrow index for the three tab counts and the order, full
/// rows (paper + own submission) a page of ids at a time. Same pattern as `homework/homework_index.dart`.
library;

import '../../../core/retry.dart';
import '../../../core/supabase.dart';
import '../../../lib/my_batches.dart';
import '../../../models/models.dart';
import '../../admin/components/admin_data.dart' show ilikeTerm;
import '../paging/paged_by_ids.dart';
import 'papers_data.dart';

enum PaperStatusTab { all, pending, submitted }

/// One test paper as the index knows it.
class PaperRef {
  final String id;
  final String testDate;
  final String? batchId;
  final bool isTuition;
  const PaperRef({required this.id, required this.testDate, required this.batchId, required this.isTuition});

  factory PaperRef.fromJson(Map<String, dynamic> j) => PaperRef(
    id: (j['id'] ?? '').toString(),
    testDate: (j['test_date'] as String?) ?? '',
    batchId: j['batch_id'] as String?,
    // Same default as `TestPaper.fromJson`.
    isTuition: (TestPaperType.parse(j['test_type'] as String?) ?? TestPaperType.tuition) == TestPaperType.tuition,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'test_date': testDate.isEmpty ? null : testDate,
    'batch_id': batchId,
    'test_type': isTuition ? TestPaperType.tuition.name : TestPaperType.hometest.name,
  };
}

class PapersIndex {
  final List<Batch> batches;

  /// Personal papers and the papers of every batch, newest test date first (unscheduled last).
  final List<PaperRef> refs;

  /// Test paper ids the student has submitted an answer sheet for.
  final Set<String> submitted;
  const PapersIndex({required this.batches, required this.refs, required this.submitted});

  factory PapersIndex.fromJson(Map<String, dynamic> j) => PapersIndex(
    batches: [for (final b in (j['batches'] as List?) ?? const []) Batch.fromJson(Map<String, dynamic>.from(b as Map))],
    refs: [for (final r in (j['refs'] as List?) ?? const []) PaperRef.fromJson(Map<String, dynamic>.from(r as Map))],
    submitted: {for (final s in (j['submitted'] as List?) ?? const []) s.toString()},
  );
  Map<String, dynamic> toJson() => {
    'batches': [for (final b in batches) b.toJson()],
    'refs': [for (final r in refs) r.toJson()],
    'submitted': submitted.toList(),
  };
}

/// RN reads `.data ?? []` on these reads; a dropped connection still fails the load (cache fallback).
List<Map<String, dynamic>> _emptyUnlessOffline(Object e) => isNetworkError(e) ? throw e : const [];

Future<List<String>> _batchIds(String uid) async => [for (final e in await studentEnrollmentRows(uid)) e['batch_id']].whereType<String>().toList();

/// `student_id = me OR batch_id IN (my batches)`: personal and batch papers in one request, no duplicates.
String _mine(String uid, List<String> batchIds) => 'student_id.eq.$uid${batchIds.isEmpty ? '' : ',batch_id.in.(${batchIds.join(',')})'}';

Future<PapersIndex> loadPapersIndex(String uid) async {
  final ids = await _batchIds(uid);
  final r = await Future.wait<List<Map<String, dynamic>>>([
    ids.isNotEmpty ? supabase.from('batches').select('*').inFilter('id', ids).then((r) => r, onError: _emptyUnlessOffline) : Future.value(const []),
    fetchAllRows(
      (from, to) => supabase
          .from('test_papers')
          .select('id, test_date, batch_id, test_type')
          .or(_mine(uid, ids))
          .order('test_date', ascending: false, nullsFirst: false)
          .order('id')
          .range(from, to),
    ).then((r) => r, onError: _emptyUnlessOffline),
    fetchAllRows(
      (from, to) => supabase.from('test_submissions').select('test_paper_id').eq('student_id', uid).order('test_paper_id').range(from, to),
    ).then((r) => r, onError: _emptyUnlessOffline),
  ]);
  return PapersIndex(
    batches: [for (final b in r[0]) Batch.fromJson(b)],
    refs: [for (final p in r[1]) PaperRef.fromJson(p)],
    submitted: {for (final s in r[2]) s['test_paper_id'] as String},
  );
}

/// Full rows for one page of ids, each with the student's own answer sheet embedded (one request per page).
Future<List<Paper>> loadPaperRows(String uid, List<String> ids, Map<String, Batch> batches) async {
  final rows = await supabase.from('test_papers').select('*, test_submissions(*)').eq('test_submissions.student_id', uid).inFilter('id', ids);
  return [for (final p in rows) paperFromRow(p, batches)];
}

Paper paperFromRow(Map<String, dynamic> row, Map<String, Batch> batches) {
  final paper = TestPaper.fromJson(row);
  final embed = row['test_submissions'];
  final sub = embed is List ? embed.firstOrNull : embed;
  return Paper(
    paper: paper,
    batch: paper.batchId != null ? batches[paper.batchId] : null,
    submission: sub is Map ? TestSubmission.fromJson(Map<String, dynamic>.from(sub)) : null,
  );
}

/// Ids of the papers whose title or description contains [query]; batch name and subject match on the index.
Future<Set<String>> searchPaperIds(String uid, String query) async {
  final term = ilikeTerm(query);
  if (term.isEmpty) return const {};
  final ids = await _batchIds(uid);
  // (mine) AND (title or description matches), as one nested filter.
  final filter = 'and(or(${_mine(uid, ids)}),or(title.ilike.%$term%,description.ilike.%$term%))';
  final rows = await fetchAllRows((from, to) => supabase.from('test_papers').select('id').or(filter).order('id').range(from, to));
  return {for (final r in rows) r['id'] as String};
}

/// The three metric tiles / tab counts plus the ids of the active tab, newest first.
class PapersView {
  final int total, pending, submitted;
  final bool hasPersonal;
  final List<String> ids;
  const PapersView({required this.total, required this.pending, required this.submitted, required this.hasPersonal, required this.ids});

  static const empty = PapersView(total: 0, pending: 0, submitted: 0, hasPersonal: false, ids: []);
}

/// [batchFilter] is `'all'`, `'personal'` or a batch id; [query] the trimmed, lower-cased search text and
/// [matchIds] the server's title/description matches for it.
PapersView buildPapersView(
  PapersIndex index, {
  PaperStatusTab tab = PaperStatusTab.all,
  String batchFilter = 'all',
  String query = '',
  Set<String> matchIds = const {},
}) {
  final batchById = {for (final b in index.batches) b.id: b};
  var pending = 0, submitted = 0, hasPersonal = false;
  final ids = <String>[];
  for (final r in index.refs) {
    final isDone = index.submitted.contains(r.id);
    final isPending = !r.isTuition && !isDone;
    if (isDone) submitted++;
    if (isPending) pending++;
    if (r.batchId == null) hasPersonal = true;

    if (batchFilter == 'personal' ? r.batchId != null : batchFilter != 'all' && r.batchId != batchFilter) continue;
    if (query.isNotEmpty && !matchIds.contains(r.id)) {
      final b = r.batchId == null ? null : batchById[r.batchId];
      if (![b?.name, b?.subject].any((v) => (v ?? '').toLowerCase().contains(query))) continue;
    }
    if (tab == PaperStatusTab.pending && !isPending) continue;
    if (tab == PaperStatusTab.submitted && !isDone) continue;
    ids.add(r.id);
  }
  return PapersView(total: index.refs.length, pending: pending, submitted: submitted, hasPersonal: hasPersonal, ids: ids);
}
