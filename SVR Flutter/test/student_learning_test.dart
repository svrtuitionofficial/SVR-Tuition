// Student learning features: mistake notebook grading/grouping, "Ask a doubt" prefill links, homework urgency /
// "Due soon", and bulk "Save all for offline" (skip saved, bounded, cancel, out-of-space).
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/components/files/save_all_offline_button.dart';
import 'package:svr_tuition/lib/doubt_prefill.dart';
import 'package:svr_tuition/lib/mistakes.dart';
import 'package:svr_tuition/lib/offline_files.dart';
import 'package:svr_tuition/lib/pool.dart';
import 'package:svr_tuition/screens/student/homework/homework_index.dart';
import 'package:svr_tuition/screens/student/homework/homework_item.dart';

Map<String, dynamic> _quiz(String id, String submittedAt, List<int?> answers, {String title = 'Algebra 1'}) => {
  'id': id,
  'title': title,
  'submitted_at': submittedAt,
  'answers': answers,
  'questions': [
    {
      'prompt': '2 + 2 = ?',
      'options': ['3', '4', '5'],
      'correctIndex': 1,
      'explanation': 'Basic addition.',
    },
    {
      'prompt': 'x in 2x = 6',
      'options': ['2', '3'],
      'correctIndex': 1,
    },
    {
      'prompt': 'Capital of India',
      'options': ['Delhi', 'Mumbai'],
      'correctIndex': '0',
    },
    {
      'prompt': 'No key revealed',
      'options': ['a', 'b'],
    },
  ],
};

void main() {
  group('mistakes', () {
    test('wrong and skipped answers only, graded like the server (text compare)', () {
      final m = mistakesFromOpenQuiz(_quiz('q1', '2026-09-20T10:00:00Z', [1, null, 1]), batchName: 'Maths A');
      expect([for (final x in m) x.index], [1, 2]); // Q1 right; Q2 skipped; Q3 wrong ('0' key vs 1); Q4 has no key
      expect(m.first.chosen, isNull);
      expect(m.last.chosen, 1);
      expect(m.last.correctIndex, 0);
      expect(m.first.batchName, 'Maths A');
      expect(m.first.key, 'q1#1');
    });

    test('an unsubmitted attempt reveals nothing', () {
      expect(
        mistakesFromOpenQuiz({
          ..._quiz('q1', '', [0]),
          'submitted_at': null,
        }),
        isEmpty,
      );
    });

    test('json round trip', () {
      final m = mistakesFromOpenQuiz(_quiz('q1', '2026-09-20T10:00:00Z', [0]));
      final back = [for (final x in m) MistakeItem.fromJson(jsonDecode(jsonEncode(x.toJson())) as Map<String, dynamic>)];
      expect(jsonEncode([for (final x in back) x.toJson()]), jsonEncode([for (final x in m) x.toJson()]));
      expect(back.last.options, ['Delhi', 'Mumbai']);
    });

    test('a question missed again (revision quiz) is listed once, under the newest quiz; groups newest first', () {
      final old = mistakesFromOpenQuiz(_quiz('q1', '2026-09-01T10:00:00Z', [0, 0, 1]));
      final revision = mistakesFromOpenQuiz(_quiz('rev', '2026-09-08T10:00:00Z', [1, 0, 0], title: 'Weekly Revision · 8 Sep'));
      final items = dedupeMistakes([...old, ...revision]);
      // old: Q1, Q2, Q3 wrong; revision: only Q2 wrong again -> Q2 under revision, Q1/Q3 stay under q1.
      expect([for (final x in items) x.key], ['rev#1', 'q1#0', 'q1#2']);
      final groups = groupMistakes(items);
      expect([for (final g in groups) (g.quizId, g.items.length)], [('rev', 1), ('q1', 2)]);
      expect(groups.first.title, 'Weekly Revision · 8 Sep');
    });

    test('mastered after two right answers; practice deck is a shuffled copy', () {
      final items = mistakesFromOpenQuiz(_quiz('q1', '2026-09-01T10:00:00Z', [0, 0, 1]));
      expect(unmastered(items, {'q1#0': 2, 'q1#1': 1}).map((x) => x.key), ['q1#1', 'q1#2']);
      final deck = practiceDeck(items, Random(1));
      expect(deck.map((x) => x.key).toSet(), items.map((x) => x.key).toSet());
      expect(items.map((x) => x.key), ['q1#0', 'q1#1', 'q1#2']);
    });
  });

  group('doubt prefill', () {
    test('link round trip, encoded safely', () {
      final url = doubtComposeUrl(subject: 'Maths', chapter: 'Algebra & Sets', question: 'Why is x = 3?', ref: "Homework 'Algebra worksheet 3' (due 30 Sep)");
      final uri = Uri.parse(url);
      expect(uri.path, '/student/doubts');
      final p = DoubtPrefill.fromQuery(uri.queryParameters)!;
      expect((p.subject, p.chapter, p.question, p.ref), ('Maths', 'Algebra & Sets', 'Why is x = 3?', "Homework 'Algebra worksheet 3' (due 30 Sep)"));
      expect(p.questionText, "Why is x = 3?\n\nAbout: Homework 'Algebra worksheet 3' (due 30 Sep)");
      expect(url, isNot(contains(' ')));
    });

    test('no compose flag = no prefill; blanks dropped; lengths capped; control chars stripped', () {
      expect(DoubtPrefill.fromQuery({'subject': 'Maths'}), isNull);
      final p = DoubtPrefill.fromQuery({'compose': '1', 'subject': '  ', 'question': 'a\u0000b${'x' * 5000}', 'ref': 'r' * 500})!;
      expect(p.subject, isNull);
      expect(p.question!.length, doubtQuestionMax);
      expect(p.question!.startsWith('ab'), isTrue);
      expect(p.question!.endsWith('…'), isTrue);
      expect(p.ref!.length, doubtRefMax);
      expect(DoubtPrefill.fromQuery({'compose': '1', 'ref': 'Quiz X'})!.questionText, 'About: Quiz X');
      expect(Uri.parse(doubtComposeUrl()).queryParameters, {'compose': '1'});
    });
  });

  group('homework urgency', () {
    const today = '2026-09-28';
    test('overdue / due within two days / later / submitted / undated', () {
      HomeworkUrgency u(String? d, {bool sub = false}) => homeworkUrgency(submitted: sub, dueDate: d, today: today);
      expect(u('2026-09-27'), HomeworkUrgency.overdue);
      expect(u('2026-09-28'), HomeworkUrgency.soon);
      expect(u('2026-09-30'), HomeworkUrgency.soon);
      expect(u('2026-10-01'), HomeworkUrgency.none);
      expect(u('2026-09-20', sub: true), HomeworkUrgency.none);
      expect(u(null), HomeworkUrgency.none);
      expect(u('2026-09-29T18:30:00Z'), HomeworkUrgency.soon);
    });

    test('dueSoonIds: unsubmitted, index order, same batch/subject filter, local submissions excluded', () {
      final index = HomeworkIndex(
        batches: const [
          BatchLite(id: 'b1', name: 'Maths A', subject: 'Maths'),
          BatchLite(id: 'b2', name: 'Sci', subject: 'Science'),
        ],
        refs: const [
          HomeworkRef(id: 'late', dueDate: '2026-09-20', batchId: 'b1'),
          HomeworkRef(id: 'done', dueDate: '2026-09-27', batchId: 'b1'),
          HomeworkRef(id: 'today', dueDate: '2026-09-28', batchId: 'b2'),
          HomeworkRef(id: 'queued', dueDate: '2026-09-29', batchId: 'b1'),
          HomeworkRef(id: 'later', dueDate: '2026-10-05', batchId: 'b1'),
          HomeworkRef(id: 'undated', dueDate: null, batchId: 'b1'),
        ],
        submitted: const {'done'},
      );
      expect(dueSoonIds(index, today: today), ['late', 'today', 'queued']);
      expect(dueSoonIds(index, today: today, localSubmitted: {'queued'}), ['late', 'today']);
      expect(dueSoonIds(index, today: today, batchFilter: 'b2'), ['today']);
      expect(dueSoonIds(index, today: today, subject: 'maths'), ['late', 'queued']);
      // The tab counts are untouched by the pinned block.
      final v = buildHomeworkView(index, today: today);
      expect((v.total, v.pending, v.overdue, v.submitted), (6, 4, 1, 1));
    });
  });

  group('save all for offline', () {
    OfflineItem item(String n) => OfflineItem(url: 'https://files.example.com/$n.pdf', name: '$n.pdf', title: n, kind: OfflineKind.material);

    setUp(() {
      SharedPreferences.setMockInitialValues({
        kOfflineFilesKey: jsonEncode([item('saved').toJson()]),
      });
    });

    test('skips saved and duplicate files, bounded concurrency, progress, failures counted', () async {
      var inFlight = 0, peak = 0;
      final progress = <(int, int)>[];
      final r = await saveAllOffline(
        [item('saved'), item('a'), item('b'), item('a'), item('bad'), item('c')],
        concurrency: 2,
        onProgress: (d, t) => progress.add((d, t)),
        save: (i) async {
          inFlight++;
          peak = max(peak, inFlight);
          await Future<void>.delayed(const Duration(milliseconds: 5));
          inFlight--;
          if (i.title == 'bad') throw Exception('This file can only be opened online.');
          return i;
        },
      );
      expect((r.total, r.saved, r.skipped, r.failed, r.cancelled, r.outOfSpace), (5, 3, 1, 1, false, false));
      expect(peak, 2);
      expect(progress.first, (0, 4));
      expect(progress.last, (4, 4));
      final s = bulkSaveSummary(r);
      expect(s.error, isTrue);
      expect(s.title, '1 of 4 could not be saved');
    });

    test('cancel stops new downloads', () async {
      final ctl = AbortController();
      final r = await saveAllOffline(
        [item('a'), item('b'), item('c'), item('d')],
        concurrency: 1,
        signal: ctl,
        save: (i) async {
          ctl.abort();
          return i;
        },
      );
      expect((r.saved, r.cancelled), (1, true));
      expect(bulkSaveSummary(r).title, 'Stopped saving');
    });

    test('running out of space stops the batch with a friendly message', () async {
      final r = await saveAllOffline(
        [item('a'), item('b'), item('c')],
        concurrency: 1,
        save: (i) async {
          if (i.title == 'b') throw const FileSystemException('write failed', '/x', OSError('No space left on device', 28));
          return i;
        },
      );
      expect((r.saved, r.failed, r.outOfSpace, r.cancelled), (1, 1, true, false));
      expect(bulkSaveSummary(r).title, 'Not enough storage space');
      expect(isOutOfSpace(Exception('nope')), isFalse);
    });

    test('everything already saved', () async {
      final r = await saveAllOffline([item('saved')], save: (i) async => throw StateError('must not download'));
      expect((r.total, r.skipped, r.saved), (1, 1, 0));
      expect(bulkSaveSummary(r).title, 'Everything here is already saved for offline');
    });
  });
}
