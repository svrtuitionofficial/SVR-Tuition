/// Mistake notebook: every question the student got wrong (or skipped) in a submitted quiz.
///
/// Students never read `quizzes` directly (the answer key lives there); `student_quiz_open` returns the
/// questions with `correctIndex`/`explanation` only once the attempt is submitted — the same rule the quiz
/// result screen follows — so only submitted quizzes are ever opened here (opening an unsubmitted one would
/// start its timer). A submitted attempt never changes, so each quiz's mistakes are kept on disk and a refresh
/// only opens quizzes submitted since. Practice is local: nothing here writes to the server.
library;

import 'dart:math';

import '../core/storage.dart';
import '../core/supabase.dart';
import 'device_profile.dart';
import 'isolates.dart';
import 'pool.dart';

/// Newest submitted quizzes read into the notebook.
const mistakesQuizLimit = 50;

/// A practice item counts as mastered after this many correct answers.
const masteredAfter = 2;

class MistakeItem {
  final String quizId, quizTitle, batchName, submittedAt;

  /// Question position in the quiz (0-based).
  final int index;
  final String prompt;
  final List<String> options;

  /// The student's pick; null = not answered.
  final int? chosen;
  final int correctIndex;
  final String? explanation;
  const MistakeItem({
    required this.quizId,
    required this.quizTitle,
    required this.batchName,
    required this.submittedAt,
    required this.index,
    required this.prompt,
    required this.options,
    required this.chosen,
    required this.correctIndex,
    this.explanation,
  });

  /// Stable per quiz question: the mastered map is keyed by it.
  String get key => '$quizId#$index';

  Map<String, dynamic> toJson() => {
    'q': quizId,
    't': quizTitle,
    'b': batchName,
    's': submittedAt,
    'i': index,
    'p': prompt,
    'o': options,
    'c': chosen,
    'k': correctIndex,
    'e': explanation,
  };

  factory MistakeItem.fromJson(Map<String, dynamic> j) => MistakeItem(
    quizId: '${j['q'] ?? ''}',
    quizTitle: '${j['t'] ?? ''}',
    batchName: '${j['b'] ?? ''}',
    submittedAt: '${j['s'] ?? ''}',
    index: (j['i'] as num?)?.toInt() ?? 0,
    prompt: '${j['p'] ?? ''}',
    options: [for (final o in (j['o'] as List?) ?? const []) '$o'],
    chosen: (j['c'] as num?)?.toInt(),
    correctIndex: (j['k'] as num?)?.toInt() ?? 0,
    explanation: j['e'] as String?,
  );
}

int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

/// Wrong or skipped questions of one `student_quiz_open` payload, graded like the server (text compare of
/// `answers[i]` and `correctIndex`). Nothing for an unsubmitted attempt or a question without a revealed key.
List<MistakeItem> mistakesFromOpenQuiz(Map<String, dynamic> quiz, {String batchName = ''}) {
  final submittedAt = quiz['submitted_at'];
  if (submittedAt == null) return const [];
  final questions = quiz['questions'] is List ? quiz['questions'] as List : const [];
  final answers = quiz['answers'] is List ? quiz['answers'] as List : const [];
  final out = <MistakeItem>[];
  for (var i = 0; i < questions.length; i++) {
    final q = questions[i];
    if (q is! Map) continue;
    final options = [for (final o in (q['options'] is List ? q['options'] as List : const [])) '$o'];
    final key = _int(q['correctIndex']);
    if (key == null || key < 0 || key >= options.length) continue;
    final a = i < answers.length ? answers[i] : null;
    if (a != null && '$a' == '$key') continue;
    final expl = q['explanation'];
    out.add(
      MistakeItem(
        quizId: '${quiz['id'] ?? ''}',
        quizTitle: '${quiz['title'] ?? ''}',
        batchName: batchName,
        submittedAt: '$submittedAt',
        index: i,
        prompt: '${q['prompt'] ?? ''}',
        options: options,
        chosen: _int(a),
        correctIndex: key,
        explanation: expl is String && expl.trim().isNotEmpty ? expl : null,
      ),
    );
  }
  return out;
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Newest first; a question missed again later (e.g. in a weekly revision quiz, which re-asks missed ones)
/// is listed once, under its newest quiz.
List<MistakeItem> dedupeMistakes(Iterable<MistakeItem> items) {
  final sorted = items.toList()
    ..sort((a, b) => b.submittedAt.compareTo(a.submittedAt) != 0 ? b.submittedAt.compareTo(a.submittedAt) : a.index.compareTo(b.index));
  final seen = <String>{};
  return [
    for (final m in sorted)
      if (seen.add([m.prompt, ...m.options].map(_norm).join('\u0001'))) m,
  ];
}

class MistakeGroup {
  final String quizId, title, batchName, submittedAt;
  final List<MistakeItem> items;
  const MistakeGroup({required this.quizId, required this.title, required this.batchName, required this.submittedAt, required this.items});
}

/// One group per quiz, in the (newest-first) order of [items].
List<MistakeGroup> groupMistakes(List<MistakeItem> items) {
  final by = <String, List<MistakeItem>>{};
  for (final m in items) {
    (by[m.quizId] ??= []).add(m);
  }
  return [
    for (final e in by.entries)
      MistakeGroup(quizId: e.key, title: e.value.first.quizTitle, batchName: e.value.first.batchName, submittedAt: e.value.first.submittedAt, items: e.value),
  ];
}

/// Items still to practise: not yet answered right [masteredAfter] times.
List<MistakeItem> unmastered(List<MistakeItem> items, Map<String, int> mastered) => [
  for (final m in items)
    if ((mastered[m.key] ?? 0) < masteredAfter) m,
];

/// Shuffled practice deck (a copy; [items] is untouched).
List<MistakeItem> practiceDeck(List<MistakeItem> items, [Random? rand]) => [...items]..shuffle(rand ?? Random());

// ---------------------------------------------------------------- I/O

String _srcKey(String uid) => 'svr:mistakes-src:$uid';
String masteredKey(String uid) => 'svr:mistakes-mastered:$uid';

/// Every mistake from the newest [limit] submitted quizzes, deduped, newest first. Quizzes already read are
/// served from disk; the rest open [requestConcurrency]-wide. A quiz that fails to open is skipped this time.
Future<List<MistakeItem>> loadMistakes(String uid, {int limit = mistakesQuizLimit}) async {
  final rows = await supabase
      .rpc('student_quizzes')
      .not('submitted_at', 'is', null)
      .select('id, batch_name, submitted_at')
      .order('submitted_at', ascending: false)
      .limit(limit);
  final quizzes = [for (final r in rows) (id: '${r['id']}', batch: '${r['batch_name'] ?? ''}')];
  final raw = await Storage.getJSON<Object?>(_srcKey(uid), null);
  final cached = <String, List<Object?>>{
    if (raw is Map)
      for (final e in raw.entries)
        if (e.value is List) '${e.key}': e.value as List<Object?>,
  };
  final missing = [
    for (final q in quizzes)
      if (!cached.containsKey(q.id)) q,
  ];
  final opened = await runPool(
    missing,
    perfBudget.requestConcurrency,
    (q, _) async => Map<String, dynamic>.from(await supabase.rpc('student_quiz_open', params: {'p_quiz_id': q.id}) as Map),
  );
  final fresh = [
    for (var i = 0; i < missing.length; i++)
      if (opened[i] case Fulfilled(:final value)) (id: missing[i].id, batch: missing[i].batch, quiz: value),
  ];
  // Grading a few thousand questions and sorting them moves off the UI isolate on a big notebook.
  final size = fresh.fold<int>(0, (n, f) => n + ((f.quiz['questions'] as List?)?.length ?? 0) * 256) + cached.values.fold<int>(0, (n, l) => n + l.length * 256);
  final result = await runHeavy(() {
    final src = <String, List<Object?>>{
      for (final q in quizzes)
        if (cached[q.id] != null) q.id: cached[q.id]!,
      for (final f in fresh) f.id: [for (final m in mistakesFromOpenQuiz(f.quiz, batchName: f.batch)) m.toJson()],
    };
    final all = [
      for (final l in src.values)
        for (final j in l)
          if (j is Map) MistakeItem.fromJson(Map<String, dynamic>.from(j)),
    ];
    return (src: src, items: [for (final m in dedupeMistakes(all)) m.toJson()]);
  }, size: size);
  // Only quizzes still in the window are kept on disk.
  if (fresh.isNotEmpty || result.src.length != cached.length) await Storage.setJSON(_srcKey(uid), result.src);
  return [for (final j in result.items) MistakeItem.fromJson(j)];
}

Future<Map<String, int>> loadMastered(String uid) async {
  final raw = await Storage.getJSON<Object?>(masteredKey(uid), null);
  return {
    if (raw is Map)
      for (final e in raw.entries)
        if (e.value is num) '${e.key}': (e.value as num).toInt(),
  };
}

Future<void> saveMastered(String uid, Map<String, int> mastered) => Storage.setJSON(masteredKey(uid), mastered);
