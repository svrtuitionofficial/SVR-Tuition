import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/ai/ai_logic.dart';

Paper _paper() => Paper.fromJson({
      'title': 'Light',
      'instructions': ['All questions are compulsory'],
      'sections': [
        {
          'title': 'MCQ',
          'type': 'mcq',
          'questions': [
            {'type': 'mcq', 'q': 'Speed of light?', 'marks': 1, 'options': ['3e8 m/s', '', '340 m/s', '1 m/s'], 'answerIndex': 0, 'answer': '3e8 m/s'},
            {'type': 'mcq', 'q': 'Broken', 'marks': 1, 'options': ['a', 'b'], 'answerIndex': 5},
            {'type': 'mcq', 'q': 'Mirror type?', 'marks': 2, 'options': ['Plane', 'Concave', 'Convex', 'None'], 'answerIndex': 2, 'answer': 'Convex mirrors diverge light', 'scheme': ['1 for type', '1 for reason']},
          ],
        },
        {
          'title': 'Short',
          'type': 'short',
          'questions': [
            {'type': 'short', 'q': 'Define refraction', 'marks': 2.5, 'answer': 'Bending of light', 'scheme': ['definition']},
          ],
        },
      ],
    });

void main() {
  group('marks formatting', () {
    test('fmtMarks drops trailing .0', () {
      expect(fmtMarks(4), '4');
      expect(fmtMarks(4.5), '4.5');
      expect(fmtMarks(4.0), '4');
    });
  });

  group('paper totals and editing', () {
    test('totals, question count and warnings', () {
      final p = _paper();
      expect(p.total, 6.5);
      expect(p.questionCount, 4);
      expect(totalsWarning(p, 6.5), isNull);
      expect(totalsWarning(p, 10), contains('3.5 less'));
      expect(totalsWarning(p, 5), contains('1.5 more'));
    });

    test('mix total and count', () {
      expect(mixTotal(defaultMix), 10 * 1 + 5 * 2 + 3 * 5 + 1 * 4);
      expect(mixCount(defaultMix), 19);
      expect(mixTotal(const [MixRow('mcq', 3, 0.5)]), 1.5);
    });

    test('move, remove and replace keep the other questions', () {
      final p = _paper();
      final moved = moveQuestion(p, 0, 0, 2);
      expect(moved.sections[0].questions.map((q) => q.q), ['Broken', 'Mirror type?', 'Speed of light?']);
      expect(moveQuestion(p, 0, 2, -5).sections[0].questions.first.q, 'Mirror type?');
      expect(moveQuestion(p, 0, 9, 0), same(p));
      final removed = removeQuestion(p, 0, 1);
      expect(removed.questionCount, 3);
      expect(removed.total, 5.5);
      final replaced = replaceQuestion(p, 1, 0, p.sections[1].questions[0].copyWith(marks: 3));
      expect(replaced.total, 7);
      expect(p.total, 6.5, reason: 'original untouched');
    });

    test('JSON round trip keeps Tamil text and answer index', () {
      final q = PaperQuestion.fromJson({'type': 'mcq', 'q': 'x', 'qTa': 'எக்ஸ்', 'marks': 1, 'options': ['a', 'b'], 'answerIndex': 1});
      final back = PaperQuestion.fromJson(q.toJson());
      expect(back.qTa, 'எக்ஸ்');
      expect(back.answerIndex, 1);
      expect(PaperQuestion.fromJson({'q': 'y', 'marks': '2'}).toJson().containsKey('qTa'), isFalse);
    });
  });

  group('online quiz payload', () {
    test('only complete MCQs, blank options dropped and the answer remapped', () {
      final payload = quizPayload(_paper());
      expect(payload, hasLength(2));
      expect(payload[0], {'prompt': 'Speed of light?', 'options': ['3e8 m/s', '340 m/s', '1 m/s'], 'correctIndex': 0, 'points': 1});
      expect(payload[1]['correctIndex'], 2);
      expect(payload[1]['points'], 2);
      expect(payload[1]['explanation'], 'Convex mirrors diverge light');
    });

    test('scheme text numbers questions across sections', () {
      final s = paperSchemeText(_paper());
      expect(s, contains('Q1 [1]: (a) 3e8 m/s'));
      expect(s, contains('Q3 [2]: (c) Convex'));
      expect(s, contains('  - 1 for reason'));
      expect(s, contains('Q4 [2.5]: Bending of light'));
    });
  });

  group('grading', () {
    test('total, whole-number score and half-mark steps', () {
      const qs = [GradedQuestion(label: 'Q1', awarded: 2.5, max: 3), GradedQuestion(label: 'Q2', awarded: 4, max: 5)];
      expect(gradingTotal(qs), 6.5);
      expect(toMarkScore(6.5, 50), 7);
      expect(toMarkScore(6.4, 50), 6);
      expect(toMarkScore(60, 50), 50);
      expect(toMarkScore(-1, 50), 0);
      expect(stepMark(2.5, 0.5, 3), 3);
      expect(stepMark(3, 0.5, 3), 3);
      expect(stepMark(0, -0.5, 3), 0);
      expect(qs[0].withAwarded(9).awarded, 3);
    });

    test('linked test paper id from the exam description or legacy name', () {
      expect(linkedTestPaperId('[TP:abc-123] Unit test'), 'abc-123');
      expect(linkedTestPaperId(null, 'Mid term [linked_test_paper:xyz]'), 'xyz');
      expect(linkedTestPaperId('plain'), isNull);
    });

    test('result JSON is tolerant', () {
      final r = GradingResult.fromJson({'questions': [{'label': 'Q1', 'awarded': '2', 'max': 3}, 'junk'], 'maxTotal': 20});
      expect(r.questions.single.awarded, 2);
      expect(r.confidence, 'medium');
    });
  });

  group('answer feedback', () {
    test('percent and doubt text', () {
      final f = AnswerFeedback.fromJson({'estimatedMarks': 2, 'maxMarks': 4, 'verdict': 'Half right', 'missingSteps': ['units'], 'mistakes': []});
      expect(f.percent, 50);
      final t = f.doubtText('Find v');
      expect(t, contains('Question: Find v'));
      expect(t, contains('2/4: Half right'));
      expect(t, contains('Missing: units'));
      expect(t, isNot(contains('Mistakes')));
      expect(const AnswerFeedback(estimatedMarks: 1, maxMarks: 0, verdict: '').percent, 0);
    });
  });

  group('remarks', () {
    test('default month is last month during the first week', () {
      expect(defaultRemarksMonth(DateTime(2026, 10, 3)), (month: 9, year: 2026));
      expect(defaultRemarksMonth(DateTime(2026, 1, 2)), (month: 12, year: 2025));
      expect(defaultRemarksMonth(DateTime(2026, 10, 20)), (month: 10, year: 2026));
    });

    test('draft targets skip approved students and cap at 30', () {
      final students = [for (var i = 0; i < 40; i++) RemarkStats(studentId: 's$i', name: 'S$i')];
      final t = draftTargets(students, {'s0', 's1'});
      expect(t.length, 30);
      expect(t.first, 's2');
    });
  });

  group('ask your data table', () {
    test('pads short rows and exports CSV', () {
      final t = AskTable.fromJson({'columns': ['Student', 'Amount (₹)'], 'rows': [['=cmd', 1500], ['Ravi']]})!;
      expect(t.rows[1], ['Ravi', null]);
      final csv = t.toCsvText();
      expect(csv.split('\n').first, 'Student,Amount (₹)');
      expect(csv, contains("'=cmd,1500"));
      expect(AskTable.fromJson({'columns': []}), isNull);
      expect(cellText(12.0), '12');
      expect(cellText(null), '—');
    });
  });
}
