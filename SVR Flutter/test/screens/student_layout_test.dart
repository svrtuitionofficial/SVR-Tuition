// Layout robustness for the student subtrees at the three sizes that break real phones — a 320×568
// iPhone SE at 1.6× text, a 360×780 budget Android, an 800×1280 tablet. Any RenderFlex overflow
// surfaces as a FlutterError and fails the test. Same helper style as admin_parent_layout_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/tuition_dues.dart';
import 'package:svr_tuition/models/models.dart';
import 'package:svr_tuition/screens/student/homework/homework_card.dart';
import 'package:svr_tuition/screens/student/homework/homework_item.dart';
import 'package:svr_tuition/screens/student/payments/fee_tracker_card.dart';
import 'package:svr_tuition/screens/student/quiz_attempt_screen.dart';
import 'package:svr_tuition/screens/student/results/result_card.dart';
import 'package:svr_tuition/screens/student/results/results_data.dart';
import 'package:svr_tuition/screens/student/test_papers/paper_card.dart';
import 'package:svr_tuition/screens/student/test_papers/papers_data.dart';

// + 1280×800: tablets and unfolded foldables now rotate to landscape.
const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

final _year = DateTime.now().year;
String _iso(int daysFromNow) => DateTime.now().add(Duration(days: daysFromNow)).toIso8601String().substring(0, 10);

/// Long, unbroken strings are the point: a short title fits anywhere.
const _longTitle = 'Trigonometric Identities & Heights and Distances — Chapter 9 Revision Worksheet';
const _longBatch = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';

// ---------------------------------------------------------------- fixtures

HomeworkItem _homework({String? dueDate, HomeworkType type = HomeworkType.write, Submission? submission}) => HomeworkItem(
      hw: Homework(id: 'hw1', title: _longTitle, description: 'Solve every sum in exercise 9.1 and 9.2, then upload a single scanned PDF.', batchId: 'b1', dueDate: dueDate, homeworkType: type),
      batch: const BatchLite(id: 'b1', name: _longBatch, subject: 'Mathematics'),
      submission: submission,
    );

const _submission = Submission(id: 'sub1', homeworkId: 'hw1', fileUrl: 'https://example.com/answer-sheet.pdf', submittedAt: '2026-03-01T10:00:00Z', grade: 'A+', feedback: 'Excellent working, but show the substitution step in Q7 next time.');

ResultItem _result({double? percentage, String? grade}) => ResultItem(
      id: 'r1',
      category: ResultCategory.tuition,
      source: ResultSource.exam,
      title: _longTitle,
      date: _iso(-3),
      batchName: _longBatch,
      remarks: 'Strong on identities, needs practice on heights and distances word problems.',
      score: percentage == null ? null : 87,
      totalMarks: percentage == null ? null : 100,
      percentage: percentage,
      rawGrade: grade,
    );

Paper _paper({bool submitted = false, String testType = 'assignment'}) => Paper(
      paper: TestPaper.fromJson({
        'id': 'tp1',
        'title': _longTitle,
        'description': 'Full syllabus mock paper. Download, solve on ruled sheets and upload the scan.',
        'batch_id': 'b1',
        'file_url': 'https://example.com/paper.pdf',
        'test_date': _iso(-1),
        'test_type': testType,
        'total_marks': 100,
      }),
      batch: Batch.fromJson({'id': 'b1', 'name': _longBatch, 'subject': 'Mathematics'}),
      submission: submitted ? TestSubmission.fromJson({'id': 'ts1', 'test_paper_id': 'tp1', 'student_id': 's1', 'file_url': 'https://example.com/answer.pdf', 'marks_obtained': 92, 'submitted_at': '2026-03-02T09:00:00Z'}) : null,
    );

/// Every month state at once: paid, verifying, overdue, current, advance and not-enrolled all render.
StudentDuesSummary get _dues => computeStudentDues('$_year-01-05T00:00:00Z', [
      {'id': 'p1', 'student_id': 's1', 'amount': 150000, 'status': 'paid', 'month': 2, 'year': _year, 'created_at': '$_year-02-01T10:00:00Z', 'paid_at': '$_year-02-02T10:00:00Z'},
      {'id': 'p2', 'student_id': 's1', 'amount': 150000, 'status': 'pending', 'month': 3, 'year': _year, 'created_at': '$_year-03-01T10:00:00Z'},
    ], _year);

const _question = QuizQuestion(
  prompt: 'A projectile is launched at 45° with an initial speed of 30 m/s. Ignoring air resistance, what is its horizontal range to the nearest metre?',
  options: [
    'About 92 metres, because the range formula gives v² sin(2θ) / g',
    'About 46 metres, half of the maximum range at this speed',
    'About 30 metres, equal to the launch speed in metres',
    'It cannot be determined without knowing the projectile mass',
  ],
  points: 4,
  correctIndex: 0,
  explanation: 'Range = v² sin(2θ)/g = 900 × 1 / 9.8 ≈ 92 m.',
);

// ---------------------------------------------------------------- harness

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child, {bool scroll = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: scroll ? SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child)) : child),
      ),
    ),
  );
  await tester.pump();
  _expectNoOverflow(tester, size, scale);
}

/// Fails with the overflowing widget's creator chain, not just "overflowed by N pixels".
void _expectNoOverflow(WidgetTester tester, Size size, double scale) {
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build, {bool scroll = true}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build(), scroll: scroll);
    });
  }
}

/// The test font renders every glyph 1 em wide (about twice Roboto), which reports overflows no phone
/// shows. Load the SDK's bundled Roboto so widths match the device.
Future<void> _loadRoboto() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
  final dir = Directory('$flutterRoot/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

// ---------------------------------------------------------------- tests

void main() {
  setUpAll(_loadRoboto);

  Widget homeworkCard(HomeworkItem hw) => HomeworkCard(hw: hw, index: 0, onOpen: () {}, onSubmit: () {}, onRetry: () {}, onDiscard: () {});

  _forEachSize('homework card (overdue, unsubmitted)', () => homeworkCard(_homework(dueDate: _iso(-4))));
  _forEachSize('homework card (study topic, due today)', () => homeworkCard(_homework(dueDate: _iso(0), type: HomeworkType.study)));
  _forEachSize('homework card (submitted & graded)', () => homeworkCard(_homework(dueDate: _iso(-10), submission: _submission)));

  _forEachSize('fee tracker card', () => FeeTrackerCard(dues: _dues, yearFilter: '$_year', onYearChanged: (_) {}, onShowReceipt: (_) {}, onPayMonth: (_) {}));

  _forEachSize('result card (scored)', () => ResultCard(r: _result(percentage: 87), onOpen: () {}));
  _forEachSize('result card (letter grade only)', () => ResultCard(r: _result(grade: 'A+'), onOpen: () {}));

  Widget paperCard(Paper p, {bool busy = false}) => PaperCard(paper: p, busy: busy, onInfo: () {}, onDownload: () {}, onViewSubmission: () {}, onUpload: () {});

  _forEachSize('paper card (pending)', () => paperCard(_paper()));
  _forEachSize('paper card (submitted)', () => paperCard(_paper(submitted: true)));
  _forEachSize('paper card (uploading)', () => paperCard(_paper(), busy: true));

  _forEachSize(
    'quiz question body',
    () => QuizQuestionCard(question: _question, index: 7, total: 25, selected: 1, flagged: true, onChoose: (_) {}, onToggleFlag: () {}, onClear: () {}),
  );
}
