// The v4.0 AI screens' main widgets at the smallest phone (1.6x text), landscape and tablet sizes.
// Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/ai/ai_logic.dart';
import 'package:svr_tuition/screens/ai/ai_widgets.dart';
import 'package:svr_tuition/screens/ai/paper_editor.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(780, 360), 1.0), (Size(800, 1280), 1.0)];
const _long = 'A considerably long piece of text written to make sure that wrapping works on the narrowest phones without any overflow';

Future<void> _loadRoboto() async {
  final dir = Directory('${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

final _feedback = AnswerFeedback(
  estimatedMarks: 2.5,
  maxMarks: 5,
  verdict: _long,
  whatWasGood: const ['Correct formula written with units', _long],
  missingSteps: const [_long],
  mistakes: const ['Sign error in step 3'],
  tips: const ['Underline the final answer', _long],
  modelAnswerOutline: '1. Write v = u + at\n2. Substitute values\n3. $_long',
  readable: false,
);

const _mcq = PaperQuestion(
  type: 'mcq',
  q: _long,
  qTa: 'ஒளியின் வேகம் என்ன? இது மிக நீண்ட தமிழ் கேள்வி வரி ஆகும்',
  marks: 1,
  options: ['Option one which is fairly long indeed', 'Two', 'Three', 'Four'],
  answerIndex: 2,
  answer: 'Three',
  difficulty: 'medium',
  topic: 'Reflection of light at curved surfaces',
);

const _grading = GradingResult(
  questions: [
    GradedQuestion(label: 'Q1(a)', awarded: 2, max: 3, reason: _long),
    GradedQuestion(label: 'Q12', awarded: 4.5, max: 5, reason: 'Good'),
  ],
  maxTotal: 100,
  confidence: 'low',
  summary: 'Good effort',
  unreadable: ['Q7 bottom half'],
);

void main() {
  setUpAll(_loadRoboto);

  final cases = <String, Widget Function()>{
    'answer feedback card': () => AnswerFeedbackCard(result: _feedback, question: _long, onAskTutor: () {}, onAgain: () {}),
    'paper question tile + mix row': () => Column(children: [
          PaperQuestionTile(number: 12, q: _mcq, onEdit: () {}, onRegenerate: () {}, onUp: () {}, onDown: () {}, onDelete: () {}),
          const SizedBox(height: 8),
          PaperQuestionTile(number: 13, q: const PaperQuestion(type: 'long', q: _long, marks: 5, answer: _long), busy: true, first: true, last: true),
          const SizedBox(height: 8),
          MixRowEditor(row: const MixRow('case', 12, 4.5), onChanged: (_) {}),
        ]),
    'grading result card': () => GradingResultCard(result: _grading, questions: _grading.questions, examTotal: 100, remark: TextEditingController(text: _long), onChanged: (_, _) {}, onApprove: () {}),
    'ask data bubble': () => AskDataBubble(
          message: AskMessage(
            question: 'Who has not paid fees this month and is also in the evening batch?',
            answer: _long,
            tool: 'unpaid_students',
            table: AskTable(const ['Student', 'Batches', 'Status'], [for (var i = 0; i < 25; i++) ['Subramanian Venkatakrishnan $i', 'Class 10 Maths, Class 10 Science', 'Awaiting approval']]),
            actions: const [(label: 'Open payments', route: '/admin/payments'), (label: 'Open students', route: '/admin/students')],
          ),
          onAction: (_) {},
          onExport: () {},
        ),
    'ask data error + pending': () => const Column(children: [
          AskDataBubble(message: AskMessage(question: 'x', error: 'AI is not set up yet. Ask the admin to add the AI key on the server.'), onAction: _noop, onExport: _noop0),
          AskDataBubble(message: AskMessage(question: 'y', pending: true), onAction: _noop, onExport: _noop0),
        ]),
    'remark tile': () => RemarkTile(
          stats: const RemarkStats(studentId: 's1', name: 'Subramanian Venkatakrishnan Ramaswamy Iyer', attendancePercent: 92, averagePercent: 67, previousAveragePercent: 55, trend: 'up', homeworkDone: 10, homeworkTotal: 12),
          controller: TextEditingController(text: _long),
          approved: false,
          aiDrafted: true,
          selected: true,
          onSelect: (_) {},
          onEdited: () {},
          onApprove: () {},
        ),
  };

  for (final entry in cases.entries) {
    for (final (size, scale) in _sizes) {
      testWidgets('${entry.key} fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
            home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(Spacing.lg), child: entry.value())),
          ),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final e = tester.takeException();
        final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
        expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
      });
    }
  }
}

void _noop(String _) {}
void _noop0() {}
