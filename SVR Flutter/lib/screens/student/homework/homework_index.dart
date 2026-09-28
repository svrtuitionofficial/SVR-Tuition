/// Data layer of the student Homework list.
///
/// The tab counts ("Pending (4)"), the completion bar and the section order need every assignment, so they
/// come from a narrow index — id, due date and batch of each homework plus the ids the student has submitted —
/// while the cards load a page of full rows at a time (`usePagedByIds`).
library;

import '../../../core/retry.dart';
import '../../../core/supabase.dart';
import '../../../lib/my_batches.dart';
import '../../../models/models.dart';
import '../../admin/components/admin_data.dart' show ilikeTerm;
import '../paging/paged_by_ids.dart';
import 'homework_item.dart';
import 'homework_shared.dart';

enum HomeworkTab { all, pending, overdue, submitted }

/// One assignment as the index knows it.
class HomeworkRef {
  final String id;
  final String? dueDate;
  final String batchId;
  const HomeworkRef({required this.id, required this.dueDate, required this.batchId});

  factory HomeworkRef.fromJson(Map<String, dynamic> j) =>
      HomeworkRef(id: (j['id'] ?? '').toString(), dueDate: j['due_date'] as String?, batchId: (j['batch_id'] ?? '').toString());
  Map<String, dynamic> toJson() => {'id': id, 'due_date': dueDate, 'batch_id': batchId};
}

class HomeworkIndex {
  /// The student's batches (names and subjects for the cards, chips and the batch filter).
  final List<BatchLite> batches;

  /// Every assignment of those batches, due date ascending (undated last) — the order the list always had.
  final List<HomeworkRef> refs;

  /// Homework ids the student has submitted.
  final Set<String> submitted;
  const HomeworkIndex({required this.batches, required this.refs, required this.submitted});

  factory HomeworkIndex.fromJson(Map<String, dynamic> j) => HomeworkIndex(
    batches: [for (final b in (j['batches'] as List?) ?? const []) BatchLite.fromJson(Map<String, dynamic>.from(b as Map))],
    refs: [for (final r in (j['refs'] as List?) ?? const []) HomeworkRef.fromJson(Map<String, dynamic>.from(r as Map))],
    submitted: {for (final s in (j['submitted'] as List?) ?? const []) s.toString()},
  );
  Map<String, dynamic> toJson() => {
    'batches': [for (final b in batches) b.toJson()],
    'refs': [for (final r in refs) r.toJson()],
    'submitted': submitted.toList(),
  };
}

/// Secondary reads keep the RN behaviour (a refused query is an empty list), but a dropped connection fails
/// the whole load so the screen falls back to its cached index instead of caching "nothing submitted".
List<Map<String, dynamic>> _emptyUnlessOffline(Object e) => isNetworkError(e) ? throw e : const [];

Future<HomeworkIndex> loadHomeworkIndex(String uid) async {
  final enr = await studentEnrollmentRows(uid);
  final batchIds = [for (final e in enr) e['batch_id'] as String];
  if (batchIds.isEmpty) return const HomeworkIndex(batches: [], refs: [], submitted: {});
  final r = await Future.wait<List<Map<String, dynamic>>>([
    supabase.from('batches').select('id, name, subject').inFilter('id', batchIds).then((r) => r, onError: _emptyUnlessOffline),
    fetchAllRows(
      (from, to) => supabase
          .from('homework')
          .select('id, due_date, batch_id')
          .inFilter('batch_id', batchIds)
          .order('due_date', ascending: true)
          .order('id')
          .range(from, to),
    ),
    // Scoped by student alone: `.inFilter('homework_id', every id)` builds a URL the gateway rejects.
    fetchAllRows(
      (from, to) => supabase.from('homework_submissions').select('homework_id').eq('student_id', uid).order('homework_id').range(from, to),
    ).then((r) => r, onError: _emptyUnlessOffline),
  ]);
  return HomeworkIndex(
    batches: [for (final b in r[0]) BatchLite.fromJson(b)],
    refs: [for (final h in r[1]) HomeworkRef.fromJson(h)],
    submitted: {for (final s in r[2]) s['homework_id'] as String},
  );
}

const _submissionCols = 'id, homework_id, file_url, submitted_at, grade, feedback';

/// Full rows for one page of ids, each with the student's own submission embedded (one request per page).
Future<List<HomeworkItem>> loadHomeworkRows(String uid, List<String> ids, Map<String, BatchLite> batches) async {
  final rows = await supabase
      .from('homework')
      .select('*, homework_submissions($_submissionCols)')
      .eq('homework_submissions.student_id', uid)
      .inFilter('id', ids);
  return [for (final h in rows) homeworkItemFromRow(h, batches)];
}

HomeworkItem homeworkItemFromRow(Map<String, dynamic> row, Map<String, BatchLite> batches) {
  final hw = Homework.fromJson(row);
  final embed = row['homework_submissions'];
  final sub = embed is List ? embed.firstOrNull : embed;
  return HomeworkItem(
    hw: hw,
    batch: batches[hw.batchId],
    submission: sub is Map ? Submission.fromJson({...Map<String, dynamic>.from(sub), 'homework_id': hw.id}) : null,
  );
}

/// Ids of the assignments whose title or description contains [query] (the batch name / subject part of the
/// search is matched on the index). [query] is what the student typed; empty after cleaning matches nothing.
Future<Set<String>> searchHomeworkIds(String uid, String query) async {
  final term = ilikeTerm(query);
  final batchIds = term.isEmpty ? const <String>[] : [for (final e in await studentEnrollmentRows(uid)) e['batch_id'] as String];
  if (batchIds.isEmpty) return const {};
  final rows = await fetchAllRows(
    (from, to) =>
        supabase.from('homework').select('id').inFilter('batch_id', batchIds).or('title.ilike.%$term%,description.ilike.%$term%').order('id').range(from, to),
  );
  return {for (final r in rows) r['id'] as String};
}

/// Section a card sits under. Same rule and wording as before paging.
String homeworkSection({required bool submitted, required String? dueDate, required String today}) {
  if (submitted) return 'SUBMITTED & GRADED';
  if (isHomeworkOverdue(false, dueDate, today)) return '⚠️ OVERDUE TASKS';
  if (dueDate == today) return '⏰ DUE TODAY';
  if (dueDate != null && dueDate.isNotEmpty) return 'DUE • ${fmtHomeworkDate(dueDate).toUpperCase()}';
  return 'ASSIGNMENTS';
}

/// Everything the list header shows plus the ids of the active tab, in display order.
class HomeworkView {
  final int total, pending, overdue, submitted;

  /// Active tab + batch + subject + search, grouped by section in order of first appearance — so a page
  /// appended at the end never inserts a card into a section already on screen.
  final List<String> ids;

  /// Batches that have homework (batch filter sheet) and their subjects (chips).
  final List<BatchLite> batches;
  final List<String> subjects;
  const HomeworkView({
    required this.total,
    required this.pending,
    required this.overdue,
    required this.submitted,
    required this.ids,
    required this.batches,
    required this.subjects,
  });

  int get completionRate => total > 0 ? ((submitted / total) * 100).round() : 0;

  static const empty = HomeworkView(total: 0, pending: 0, overdue: 0, submitted: 0, ids: [], batches: [], subjects: []);
}

/// [query] is the trimmed, lower-cased search text; [matchIds] the server's title/description matches for it.
/// [localSubmitted] are submissions still in the offline queue (they count as submitted, as on the cards).
HomeworkView buildHomeworkView(
  HomeworkIndex index, {
  required String today,
  HomeworkTab tab = HomeworkTab.all,
  String batchFilter = 'all',
  String subject = 'all',
  String query = '',
  Set<String> matchIds = const {},
  Set<String> localSubmitted = const {},
}) {
  final batchById = {for (final b in index.batches) b.id: b};
  final wanted = subject.toLowerCase().trim();

  var pending = 0, overdue = 0, submitted = 0;
  final withHomework = <String, BatchLite>{};
  final subjects = <String>{};
  final sections = <String, List<String>>{};
  for (final r in index.refs) {
    final isDone = index.submitted.contains(r.id) || localSubmitted.contains(r.id);
    final isOverdue = isHomeworkOverdue(isDone, r.dueDate, today);
    if (isDone) {
      submitted++;
    } else if (isOverdue) {
      overdue++;
    } else {
      pending++;
    }
    final b = batchById[r.batchId];
    if (b != null) {
      withHomework[b.id] = b;
      final s = b.subject;
      if (s != null && s.isNotEmpty) subjects.add(s.trim());
    }

    if (batchFilter != 'all' && r.batchId != batchFilter) continue;
    if (subject != 'all' && b?.subject?.toLowerCase().trim() != wanted) continue;
    if (query.isNotEmpty && !matchIds.contains(r.id) && ![b?.name, b?.subject].any((v) => (v ?? '').toLowerCase().contains(query))) continue;
    final inTab = switch (tab) {
      HomeworkTab.all => true,
      HomeworkTab.pending => !isDone && !isOverdue,
      HomeworkTab.overdue => isOverdue,
      HomeworkTab.submitted => isDone,
    };
    if (!inTab) continue;
    (sections[homeworkSection(submitted: isDone, dueDate: r.dueDate, today: today)] ??= []).add(r.id);
  }
  return HomeworkView(
    total: index.refs.length,
    pending: pending,
    overdue: overdue,
    submitted: submitted,
    ids: [for (final s in sections.values) ...s],
    batches: withHomework.values.toList(),
    subjects: subjects.toList()..sort(),
  );
}

// ---------------------------------------------------------------- urgency / "Due soon"

enum HomeworkUrgency { none, soon, overdue }

/// Days ahead that still count as "due soon" (today, tomorrow, the day after).
const dueSoonDays = 2;

/// Red = overdue, amber = due within [dueSoonDays] days; submitted and undated work is never urgent.
/// [dueDate] and [today] are IST `YYYY-MM-DD` (a timestamp's date part is used).
HomeworkUrgency homeworkUrgency({required bool submitted, required String? dueDate, required String today}) {
  if (submitted || dueDate == null || dueDate.length < 10) return HomeworkUrgency.none;
  final due = DateTime.tryParse(dueDate.substring(0, 10)), now = DateTime.tryParse(today);
  if (due == null || now == null) return HomeworkUrgency.none;
  final days = DateTime.utc(due.year, due.month, due.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  if (days < 0) return HomeworkUrgency.overdue;
  return days <= dueSoonDays ? HomeworkUrgency.soon : HomeworkUrgency.none;
}

/// Not-submitted homework that is overdue or due within [dueSoonDays] days, under the same batch / subject
/// filter as the list, in index order (due date ascending, so overdue first). [localSubmitted] as in
/// [buildHomeworkView].
List<String> dueSoonIds(HomeworkIndex index, {required String today, String batchFilter = 'all', String subject = 'all', Set<String> localSubmitted = const {}}) {
  final batchById = {for (final b in index.batches) b.id: b};
  final wanted = subject.toLowerCase().trim();
  return [
    for (final r in index.refs)
      if ((batchFilter == 'all' || r.batchId == batchFilter) &&
          (subject == 'all' || batchById[r.batchId]?.subject?.toLowerCase().trim() == wanted) &&
          homeworkUrgency(submitted: index.submitted.contains(r.id) || localSubmitted.contains(r.id), dueDate: r.dueDate, today: today) != HomeworkUrgency.none)
        r.id,
  ];
}
