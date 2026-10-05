import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/tutor/components/question_bank_sheet.dart';

Map<String, dynamic> _q(String prompt, {List<Object?> options = const ['a', 'b', 'c'], Object? correct = 0, Object? points = 1}) =>
    {'prompt': prompt, 'options': options, 'correctIndex': correct, 'points': points};

void main() {
  test('normalizeQuestion lowercases and collapses whitespace', () {
    expect(normalizeQuestion('  What IS\n2 +   2? '), 'what is 2 + 2?');
  });

  test('parseBankQuestion skips malformed and remaps blank options', () {
    expect(parseBankQuestion('nope'), isNull);
    expect(parseBankQuestion(_q('')), isNull);
    expect(parseBankQuestion(_q('x', options: ['only'])), isNull);
    expect(parseBankQuestion(_q('x', correct: -1)), isNull);
    expect(parseBankQuestion(_q('x', correct: 1, options: ['a', '  ', 'c'])), isNull); // answer was the blank one
    expect(parseBankQuestion(_q('x', options: List.filled(7, 'o'))), isNull);
    final p = parseBankQuestion(_q(' Q ', options: ['', 'a', null, 'b'], correct: 3, points: 0))!;
    expect(p.prompt, 'Q');
    expect(p.options, ['a', 'b']);
    expect(p.correctIndex, 1);
    expect(p.points, 1);
  });

  test('flattenQuizBank tags source, dedupes newest-first, survives bad rows', () {
    final bank = flattenQuizBank([
      {'id': 'n', 'title': 'Newest', 'batch': {'subject': 'Maths'}, 'questions': [_q('Same  question'), _q('Only new'), 42]},
      {'id': 'o', 'title': 'Old', 'questions': [_q('same question'), _q('Only old')]},
      {'id': 'bad', 'title': 'Bad', 'questions': 'not json'},
      {'id': 'enc', 'title': 'Encoded', 'questions': '[{"prompt":"From string","options":["x","y"],"correctIndex":1}]'},
    ]);
    expect(bank.map((b) => b.question.prompt), ['Same  question', 'Only new', 'Only old', 'From string']);
    expect(bank.first.subject, 'Maths');
    expect(bank.first.quizTitle, 'Newest');
    expect(bank[2].quizId, 'o');
    expect(bank.map((b) => b.key).toSet().length, bank.length);
  });

  test('filterBank searches, filters by source and excludes the draft', () {
    final bank = flattenQuizBank([
      {'id': 'a', 'title': 'Algebra quiz', 'batch': {'subject': 'Maths'}, 'questions': [_q('Solve x', options: ['photosynthesis', 'b']), _q('Factorise')]},
      {'id': 'b', 'title': 'Cells', 'batch': {'subject': 'Biology'}, 'questions': [_q('What is a cell?')]},
    ]);
    expect(filterBank(bank, query: 'PHOTO').single.question.prompt, 'Solve x');
    expect(filterBank(bank, query: 'algebra').length, 2);
    expect(filterBank(bank, subject: 'Biology').single.quizId, 'b');
    expect(filterBank(bank, quizId: 'a').length, 2);
    expect(filterBank(bank, exclude: {normalizeQuestion('  factorise ')}).map((b) => b.question.prompt), ['Solve x', 'What is a cell?']);
  });

  test('pickRandom is deterministic with a seed, distinct, and capped at the pool', () {
    final bank = flattenQuizBank([
      {'id': 'a', 'title': 'T', 'questions': [for (var i = 0; i < 20; i++) _q('Q$i')]},
    ]);
    final a = pickRandom(bank, 5, Random(7)).map((b) => b.key).toList();
    final b = pickRandom(bank, 5, Random(7)).map((b) => b.key).toList();
    expect(a, b);
    expect(a.toSet().length, 5);
    expect(pickRandom(bank, 50, Random(1)).length, 20);
    expect(bank.length, 20); // input untouched
  });
}
