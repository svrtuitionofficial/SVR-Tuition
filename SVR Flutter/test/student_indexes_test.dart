// The narrow indexes behind the paged student lists: tab counts, filters, search and display order must be
// exactly what the full lists used to give.
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/models/models.dart';
import 'package:svr_tuition/screens/student/attendance/attendance_data.dart';
import 'package:svr_tuition/screens/student/homework/homework_index.dart';
import 'package:svr_tuition/screens/student/homework/homework_item.dart';
import 'package:svr_tuition/screens/student/results/results_data.dart';
import 'package:svr_tuition/screens/student/test_papers/papers_index.dart';

const _today = '2026-09-28';

HomeworkIndex _homework() => HomeworkIndex(
  batches: const [
    BatchLite(id: 'maths', name: 'Class 10 Maths', subject: 'Mathematics'),
    BatchLite(id: 'sci', name: 'Class 10 Science', subject: 'Science'),
    BatchLite(id: 'idle', name: 'No homework here', subject: 'History'),
  ],
  // Server order: due date ascending, undated last.
  refs: const [
    HomeworkRef(id: 'old-done', dueDate: '2026-09-01', batchId: 'maths'),
    HomeworkRef(id: 'old-missed', dueDate: '2026-09-10', batchId: 'sci'),
    HomeworkRef(id: 'late-done', dueDate: '2026-09-20', batchId: 'sci'),
    HomeworkRef(id: 'today', dueDate: _today, batchId: 'maths'),
    HomeworkRef(id: 'next-week', dueDate: '2026-10-05', batchId: 'maths'),
    HomeworkRef(id: 'next-week-2', dueDate: '2026-10-05', batchId: 'sci'),
    HomeworkRef(id: 'undated', dueDate: null, batchId: 'sci'),
  ],
  submitted: const {'old-done', 'late-done'},
);

void main() {
  group('homework index', () {
    test('counts cover every assignment, whatever the tab or filter', () {
      for (final tab in HomeworkTab.values) {
        final v = buildHomeworkView(_homework(), today: _today, tab: tab, batchFilter: 'maths', subject: 'Mathematics', query: 'zzz');
        expect((v.total, v.pending, v.overdue, v.submitted), (7, 4, 1, 2), reason: '$tab');
        expect(v.completionRate, 29);
      }
    });

    test('each tab holds exactly its rows', () {
      List<String> ids(HomeworkTab tab) => buildHomeworkView(_homework(), today: _today, tab: tab).ids;
      expect(ids(HomeworkTab.pending), ['today', 'next-week', 'next-week-2', 'undated']);
      expect(ids(HomeworkTab.overdue), ['old-missed']);
      expect(ids(HomeworkTab.submitted), ['old-done', 'late-done']);
      expect(ids(HomeworkTab.all).toSet(), _homework().refs.map((r) => r.id).toSet(), reason: 'every row is reachable');
    });

    test('display order groups by section in order of first appearance, as the unpaged list did', () {
      final v = buildHomeworkView(_homework(), today: _today);
      // Oldest assignment is submitted, so the submitted section leads and holds every submitted row.
      expect(v.ids, ['old-done', 'late-done', 'old-missed', 'today', 'next-week', 'next-week-2', 'undated']);
    });

    test('section names', () {
      expect(homeworkSection(submitted: true, dueDate: '2026-09-01', today: _today), 'SUBMITTED & GRADED');
      expect(homeworkSection(submitted: false, dueDate: '2026-09-10', today: _today), '⚠️ OVERDUE TASKS');
      expect(homeworkSection(submitted: false, dueDate: _today, today: _today), '⏰ DUE TODAY');
      expect(homeworkSection(submitted: false, dueDate: '2026-10-05', today: _today), 'DUE • OCT 5, 2026');
      expect(homeworkSection(submitted: false, dueDate: null, today: _today), 'ASSIGNMENTS');
    });

    test('batch and subject filters; only batches with homework are offered', () {
      expect(buildHomeworkView(_homework(), today: _today, batchFilter: 'maths').ids, ['old-done', 'today', 'next-week']);
      expect(buildHomeworkView(_homework(), today: _today, subject: ' science ').ids, ['old-missed', 'late-done', 'next-week-2', 'undated']);
      final v = buildHomeworkView(_homework(), today: _today);
      expect(v.batches.map((b) => b.id), ['maths', 'sci']);
      expect(v.subjects, ['Mathematics', 'Science']);
    });

    test('search: server matches on title / description plus batch name and subject from the index', () {
      final byTitle = buildHomeworkView(_homework(), today: _today, query: 'trigonometry', matchIds: const {'today', 'old-missed'});
      expect(byTitle.ids, ['old-missed', 'today']);
      final byBatch = buildHomeworkView(_homework(), today: _today, query: 'science');
      expect(byBatch.ids, ['old-missed', 'late-done', 'next-week-2', 'undated']);
      expect(buildHomeworkView(_homework(), today: _today, query: 'nothing').ids, isEmpty);
    });

    test('a submission waiting in the offline queue counts as submitted', () {
      final v = buildHomeworkView(_homework(), today: _today, tab: HomeworkTab.submitted, localSubmitted: const {'today'});
      expect(v.ids, ['old-done', 'late-done', 'today']);
      expect((v.pending, v.overdue, v.submitted), (3, 1, 3));
    });

    test('survives the offline cache', () {
      final back = HomeworkIndex.fromJson(Map<String, dynamic>.from(_homework().toJson()));
      expect(buildHomeworkView(back, today: _today).ids, buildHomeworkView(_homework(), today: _today).ids);
      expect(back.submitted, _homework().submitted);
      expect(back.batches.map((b) => b.subject), _homework().batches.map((b) => b.subject));
    });

    test('a page row carries the embedded submission of the student', () {
      final batches = {'maths': const BatchLite(id: 'maths', name: 'Class 10 Maths', subject: 'Mathematics')};
      final done = homeworkItemFromRow({
        'id': 'h1',
        'title': 'Ex 9.1',
        'batch_id': 'maths',
        'due_date': '2026-09-01',
        'homework_type': 'write',
        'homework_submissions': [
          {'id': 's1', 'homework_id': 'h1', 'file_url': 'https://example.com/a.pdf', 'submitted_at': '2026-09-01T10:00:00Z', 'grade': 'A', 'feedback': null},
        ],
      }, batches);
      expect(done.submission?.id, 's1');
      expect(done.submission?.grade, 'A');
      expect(done.batch?.name, 'Class 10 Maths');
      expect(homeworkItemFromRow({'id': 'h2', 'title': 'Ex 9.2', 'batch_id': 'maths', 'homework_submissions': []}, batches).submission, isNull);
      expect(homeworkItemFromRow({'id': 'h3', 'title': 'Ex 9.3', 'batch_id': 'gone'}, batches).batch, isNull);
    });
  });

  group('test papers index', () {
    PapersIndex index() => PapersIndex(
      batches: [
        Batch.fromJson({'id': 'maths', 'name': 'Class 10 Maths', 'subject': 'Mathematics'}),
      ],
      refs: [
        PaperRef.fromJson({'id': 'p-new', 'test_date': '2026-09-27', 'batch_id': 'maths', 'test_type': 'hometest'}),
        PaperRef.fromJson({'id': 'p-class', 'test_date': '2026-09-20', 'batch_id': 'maths', 'test_type': 'tuition'}),
        PaperRef.fromJson({'id': 'p-own', 'test_date': '2026-09-15', 'batch_id': null, 'test_type': 'hometest'}),
        PaperRef.fromJson({'id': 'p-done', 'test_date': '2026-09-01', 'batch_id': 'maths', 'test_type': 'hometest'}),
        PaperRef.fromJson({'id': 'p-undated', 'test_date': null, 'batch_id': 'maths', 'test_type': null}),
      ],
      submitted: const {'p-done'},
    );

    test('metrics: an in-class (tuition) test is never pending; an unknown type counts as in-class', () {
      final v = buildPapersView(index());
      expect((v.total, v.pending, v.submitted, v.hasPersonal), (5, 2, 1, true));
      expect(v.ids, ['p-new', 'p-class', 'p-own', 'p-done', 'p-undated']);
    });

    test('tabs and the batch / personal filter', () {
      expect(buildPapersView(index(), tab: PaperStatusTab.pending).ids, ['p-new', 'p-own']);
      expect(buildPapersView(index(), tab: PaperStatusTab.submitted).ids, ['p-done']);
      expect(buildPapersView(index(), batchFilter: 'personal').ids, ['p-own']);
      expect(buildPapersView(index(), batchFilter: 'maths').ids, ['p-new', 'p-class', 'p-done', 'p-undated']);
      expect(
        buildPapersView(index(), batchFilter: 'maths', tab: PaperStatusTab.pending).total,
        5,
        reason: 'counts ignore the filter',
      );
    });

    test('search', () {
      expect(buildPapersView(index(), query: 'mock', matchIds: const {'p-own'}).ids, ['p-own']);
      expect(buildPapersView(index(), query: 'mathematics').ids, ['p-new', 'p-class', 'p-done', 'p-undated']);
    });

    test('survives the offline cache; a page row carries the embedded answer sheet', () {
      final back = PapersIndex.fromJson(Map<String, dynamic>.from(index().toJson()));
      final a = buildPapersView(back), b = buildPapersView(index());
      expect((a.total, a.pending, a.submitted), (b.total, b.pending, b.submitted));
      expect(a.ids, b.ids);

      final paper = paperFromRow(
        {
          'id': 'p-done',
          'title': 'Unit test 3',
          'batch_id': 'maths',
          'file_url': 'https://example.com/p.pdf',
          'test_date': '2026-09-01',
          'test_type': 'hometest',
          'test_submissions': [
            {'id': 'ts1', 'test_paper_id': 'p-done', 'student_id': 's1', 'file_url': 'https://example.com/a.pdf', 'grade': '46/60'},
          ],
        },
        {for (final x in index().batches) x.id: x},
      );
      expect(paper.submission?.id, 'ts1');
      expect(paper.isPending, isFalse);
      expect(paper.batch?.name, 'Class 10 Maths');
    });
  });

  group('results index', () {
    StudentResultsData build() => buildStudentResults(
      marks: [
        {
          'id': 'm1',
          'score': 45,
          'remarks': 'Good',
          'exam': {
            'name': 'Unit Test 1',
            'category': 'tuition',
            'exam_date': '2026-09-10',
            'total_marks': 50,
            'batch': {'name': 'Class 10 Maths'},
          },
        },
        {
          'id': 'm2',
          'score': 30,
          'remarks': null,
          'exam': {'name': 'Half Yearly', 'category': 'school', 'exam_date': '2026-09-20', 'total_marks': 0, 'batch': null},
        },
        {
          'id': 'm3',
          'score': 8,
          'remarks': 'Auto-graded online quiz',
          'exam': {'name': 'Quiz 4', 'category': 'tuition', 'exam_date': '2026-09-25', 'total_marks': 10},
        },
        {'id': 'm4', 'score': 10, 'remarks': null, 'exam': null}, // exam hidden or deleted
      ],
      testSubmissions: [
        {
          'id': 't1',
          'grade': '46/60',
          'feedback': 'Neat',
          'graded_at': '2026-09-16T10:00:00Z',
          'submitted_at': '2026-09-15T10:00:00Z',
          'paper': {
            'title': 'Mock 1',
            'test_date': '2026-09-15',
            'batch': {'name': 'Class 10 Maths'},
          },
        },
      ],
      homeworkSubmissions: [
        {
          'id': 'h1',
          'grade': 'A+',
          'feedback': null,
          'graded_at': '2026-09-05T10:00:00Z',
          'submitted_at': '2026-09-04T10:00:00Z',
          'homework': {
            'title': 'Ex 9.1',
            'due_date': null,
            'batch': {'name': 'Class 10 Science'},
          },
        },
      ],
    );

    test('rows: category, percentage, batch name, newest first', () {
      final r = build().results;
      expect(r.map((x) => x.id), ['exam-m3', 'exam-m2', 'test-t1', 'exam-m1', 'hw-h1']);
      expect(r.map((x) => x.category), [ResultCategory.quiz, ResultCategory.school, ResultCategory.test, ResultCategory.tuition, ResultCategory.homework]);
      expect(r[1].totalMarks, 100, reason: 'an exam without a total is out of 100');
      expect(r[1].percentage, 30);
      expect(r[2].percentage, closeTo(76.67, 0.01));
      expect(r[3].batchName, 'Class 10 Maths');
      expect(r[4].percentage, isNull, reason: 'a letter grade has no percentage');
      expect(r[4].date, '2026-09-05T10:00:00Z', reason: 'undated homework falls back to the graded date');
    });

    test('statistics are those of the whole history', () {
      final s = build().stats;
      expect(s.totalExams, 5);
      expect(s.numericResultCount, 4);
      expect(s.averageScore, 69.2);
      expect(s.highestScore, 90);
      expect(s.lowestScore, 30);
      expect((s.passCount, s.failCount), (3, 1));
      // Three latest (80, 30, 76.67) against the rest (90).
      expect(s.recentTrend, -27.8);
      expect(computeExamStats(const []).recentTrend, isNull);
      expect(computeExamStats(const []).totalExams, 0);
    });

    test('only exam results have a marks row to complete with a marksheet', () {
      final r = build().results;
      expect(r.firstWhere((x) => x.id == 'exam-m1').markId, 'm1');
      expect(r.firstWhere((x) => x.id == 'test-t1').markId, isNull);
      final withSheet = r.first.withMarksheet(
        url: 'https://example.com/m.jpg',
        fileName: 'm.jpg',
        photos: const [MarksheetPhoto(url: 'https://example.com/1.jpg')],
      );
      expect(withSheet.marksheetUrl, 'https://example.com/m.jpg');
      expect(withSheet.marksheetPhotos?.length, 1);
      expect((withSheet.id, withSheet.title, withSheet.percentage, withSheet.category), (r.first.id, r.first.title, r.first.percentage, r.first.category));
      final back = ResultItem.fromJson(Map<String, dynamic>.from(withSheet.toJson()));
      expect((back.id, back.marksheetUrl, back.marksheetPhotos?.first.url), ('exam-m3', 'https://example.com/m.jpg', 'https://example.com/1.jpg'));
    });
  });

  test('attendance counts from the total and the sessions that were not present', () {
    expect(attendanceCounts(40, ['absent', 'late', 'late', 'absent', 'absent']), (total: 40, present: 35, absent: 3, late: 2));
    expect(attendanceCounts(0, const []), (total: 0, present: 0, absent: 0, late: 0));
    expect(attendanceCounts(3, [null, 'excused']), (total: 3, present: 3, absent: 0, late: 0));
  });
}
