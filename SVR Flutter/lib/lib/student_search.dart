/// Student search: one box over the student's own content — homework, class materials, test papers, question
/// paper folders, doubts and quizzes — each scoped exactly as its own screen scopes it. Pure grouping and term
/// cleaning are separate from the requests so they can be tested without a backend.
library;

import '../core/storage.dart';
import '../core/supabase.dart';
import 'my_batches.dart';

enum StudentSearchKind { homework, materials, testPapers, questionPapers, doubts, quizzes }

extension StudentSearchKindInfo on StudentSearchKind {
  String get label => switch (this) {
    StudentSearchKind.homework => 'Homework',
    StudentSearchKind.materials => 'Class materials',
    StudentSearchKind.testPapers => 'Test papers',
    StudentSearchKind.questionPapers => 'Question papers',
    StudentSearchKind.doubts => 'Doubts',
    StudentSearchKind.quizzes => 'Quizzes',
  };

  /// The section's own screen ("See all").
  String get listPath => switch (this) {
    StudentSearchKind.homework => '/student/homework',
    StudentSearchKind.materials => '/student/materials',
    StudentSearchKind.testPapers => '/student/test-papers',
    StudentSearchKind.questionPapers => '/student/question-papers',
    StudentSearchKind.doubts => '/student/doubts',
    StudentSearchKind.quizzes => '/student/quizzes',
  };

  /// Homework is a bottom tab (`go`); the rest are stacked screens (`push`).
  bool get isTab => this == StudentSearchKind.homework;
}

class StudentSearchHit {
  final StudentSearchKind kind;
  final String id;
  final String title;
  final String subtitle;
  const StudentSearchHit({required this.kind, required this.id, required this.title, this.subtitle = ''});

  /// Where a tap goes: the item itself when it has a screen, otherwise its section.
  String get path => switch (kind) {
    StudentSearchKind.homework => '/student/homework/$id/view',
    StudentSearchKind.doubts => '/student/doubts/$id',
    StudentSearchKind.quizzes => '/student/quizzes/$id',
    _ => kind.listPath,
  };
}

class StudentSearchGroup {
  final StudentSearchKind kind;
  final List<StudentSearchHit> hits;

  /// The server had more than the group shows.
  final bool hasMore;
  const StudentSearchGroup({required this.kind, required this.hits, required this.hasMore});
}

/// Rows per group; one more is requested to know whether there are more.
const studentSearchGroupLimit = 6;
const studentSearchMinChars = 2;

/// Under the cache prefix so sign-out wipes it with the rest of the account's data.
const studentRecentSearchesKey = '${StorageKeys.cachePrefix}student-search-recents';

/// What the student typed → a term safe inside a PostgREST `or=(…ilike.%term%…)` filter: `%` `_` (ilike
/// wildcards), `,` `(` `)` (filter syntax), `*`, `\` and `"` become spaces, runs of spaces collapse.
String studentSearchTerm(String input) => input.replaceAll(RegExp(r'[%_,()*\\"]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

typedef SearchRow = Map<String, dynamic>;

String _s(Object? v) => v is String ? v.trim() : '';

String _date(Object? v) {
  final d = _s(v);
  return d.length >= 10 ? d.substring(0, 10) : d;
}

/// Raw rows (each fetched with `limit + 1`) → the groups to show, empty ones dropped, in a fixed order. Pure.
/// [questionPapers] are root folders (`{id, name, drive_folder_id}`) already matched on the device.
List<StudentSearchGroup> buildStudentSearchGroups({
  List<SearchRow> homework = const [],
  List<SearchRow> materials = const [],
  List<SearchRow> testPapers = const [],
  List<SearchRow> questionPapers = const [],
  List<SearchRow> doubts = const [],
  List<SearchRow> quizzes = const [],
  int limit = studentSearchGroupLimit,
}) {
  StudentSearchGroup group(StudentSearchKind kind, List<SearchRow> rows, String Function(SearchRow) title, String Function(SearchRow) subtitle) =>
      StudentSearchGroup(
        kind: kind,
        hasMore: rows.length > limit,
        hits: [
          for (final r in rows.take(limit))
            StudentSearchHit(
              kind: kind,
              id: _s(r['id']).isEmpty ? _s(r['drive_folder_id']) : _s(r['id']),
              title: title(r).isEmpty ? 'Untitled' : title(r),
              subtitle: subtitle(r),
            ),
        ],
      );
  String due(SearchRow r) => _date(r['due_date']).isEmpty ? '' : 'Due ${_date(r['due_date'])}';
  return [
    group(StudentSearchKind.homework, homework, (r) => _s(r['title']), due),
    group(StudentSearchKind.materials, materials, (r) => _s(r['title']).isNotEmpty ? _s(r['title']) : _s(r['file_name']), (r) => _s(r['file_name'])),
    group(StudentSearchKind.testPapers, testPapers, (r) => _s(r['title']), (r) => _date(r['test_date'])),
    group(StudentSearchKind.questionPapers, questionPapers, (r) => _s(r['name']), (r) => _s(r['description'])),
    group(StudentSearchKind.doubts, doubts, (r) => _s(r['question']), (r) => [_s(r['subject']), _s(r['status'])].where((x) => x.isNotEmpty).join(' · ')),
    group(
      StudentSearchKind.quizzes,
      quizzes,
      (r) => _s(r['title']),
      (r) => [_s(r['batch_name']), r['submitted_at'] != null ? 'Completed' : 'To attempt'].where((x) => x.isNotEmpty).join(' · '),
    ),
  ].where((g) => g.hits.isNotEmpty).toList();
}

/// Question paper folders come from the API as one small list; they are matched here (name / description,
/// case-insensitive), capped like the server groups.
List<SearchRow> matchRootFolders(List<SearchRow> roots, String term, {int limit = studentSearchGroupLimit}) {
  final t = term.toLowerCase();
  if (t.isEmpty) return const [];
  return roots.where((r) => _s(r['name']).toLowerCase().contains(t) || _s(r['description']).toLowerCase().contains(t)).take(limit + 1).toList();
}

/// One parallel round, each group capped at [studentSearchGroupLimit] + 1, scoped as the screens scope them:
/// homework / materials by the student's active batches, test papers by "mine or my batches", doubts by
/// `student_id`, quizzes through the `student_quizzes` RPC. [term] must come from [studentSearchTerm]. A group
/// that fails alone (table not deployed, RLS) is left out; when every group fails the first error surfaces.
Future<List<StudentSearchGroup>> searchStudentContent(String uid, String term, {List<SearchRow> questionPaperRoots = const []}) async {
  const n = studentSearchGroupLimit + 1;
  final like = '%$term%';
  final batchIds = [for (final e in await studentEnrollmentRows(uid)) e['batch_id']].whereType<String>().toList();
  Object? firstError;
  Future<List<SearchRow>?> guard(Future<List<SearchRow>> Function() f) => f().then<List<SearchRow>?>(
    (v) => v,
    onError: (Object e) {
      firstError ??= e;
      return null;
    },
  );
  final none = Future.value(const <SearchRow>[]);
  // `student_id = me OR batch_id IN (my batches)`, the Test Papers screen's filter, AND the title match.
  final mine = 'student_id.eq.$uid${batchIds.isEmpty ? '' : ',batch_id.in.(${batchIds.join(',')})'}';
  final r = await Future.wait([
    guard(
      () => batchIds.isEmpty
          ? none
          : supabase
                .from('homework')
                .select('id, title, due_date')
                .inFilter('batch_id', batchIds)
                .ilike('title', like)
                .order('due_date', ascending: false, nullsFirst: false)
                .order('id')
                .limit(n),
    ),
    guard(
      () => batchIds.isEmpty
          ? none
          : supabase
                .from('batch_materials')
                .select('id, title, file_name, created_at')
                .inFilter('batch_id', batchIds)
                .or('title.ilike.$like,file_name.ilike.$like')
                .order('created_at', ascending: false)
                .order('id')
                .limit(n),
    ),
    guard(
      () => supabase
          .from('test_papers')
          .select('id, title, test_date')
          .or('and(or($mine),title.ilike.$like)')
          .order('test_date', ascending: false, nullsFirst: false)
          .order('id')
          .limit(n),
    ),
    guard(
      () => supabase
          .from('doubts')
          .select('id, question, subject, status, created_at')
          .eq('student_id', uid)
          .ilike('question', like)
          .order('created_at', ascending: false)
          .limit(n),
    ),
    guard(() async {
      final rows = await supabase
          .rpc('student_quizzes')
          .ilike('title', like)
          .select('id, title, batch_name, submitted_at, created_at')
          .order('created_at', ascending: false)
          .order('id')
          .limit(n);
      return [for (final m in (rows as List? ?? const []).whereType<Map>()) Map<String, dynamic>.from(m)];
    }),
  ]);
  if (r.every((x) => x == null) && firstError != null) throw firstError!;
  return buildStudentSearchGroups(
    homework: r[0] ?? const [],
    materials: r[1] ?? const [],
    testPapers: r[2] ?? const [],
    doubts: r[3] ?? const [],
    quizzes: r[4] ?? const [],
    questionPapers: matchRootFolders(questionPaperRoots, term),
  );
}
