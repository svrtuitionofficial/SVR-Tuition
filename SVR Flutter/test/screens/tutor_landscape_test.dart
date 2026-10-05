// Tutor + shared subtrees at the windows the app gets now that orientation is unlocked: phone landscape (780×360,
// 640×360, also @1.3× text), split-screen 400×700, tablet portrait 800×1280 and tablet landscape 1280×800.
// Rows/cards, the full-screen chat view (with and without the keyboard) and the bottom sheets that are reachable
// without Supabase. Any RenderFlex overflow is a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/components/chat/chat_composer.dart';
import 'package:svr_tuition/components/chat/chat_sheets.dart';
import 'package:svr_tuition/components/chat/conversation_view.dart';
import 'package:svr_tuition/components/doubts/batch_faq.dart';
import 'package:svr_tuition/components/timings/timing_entry_dialog.dart';
import 'package:svr_tuition/components/timings/today_tuition_schedule_widget.dart';
import 'package:svr_tuition/lib/churn_risk.dart';
import 'package:svr_tuition/models/batch.dart';
import 'package:svr_tuition/models/enums.dart';
import 'package:svr_tuition/models/payment.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/models/timings.dart';
import 'package:svr_tuition/models/tuition_timing.dart';
import 'package:svr_tuition/screens/tutor/attendance_screen.dart';
import 'package:svr_tuition/screens/tutor/batches_screen.dart';
import 'package:svr_tuition/screens/tutor/components/batch_message_sheet.dart';
import 'package:svr_tuition/screens/tutor/components/question_bank_sheet.dart';
import 'package:svr_tuition/screens/tutor/fees_screen.dart';
import 'package:svr_tuition/screens/tutor/marks_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _long = 'Venkatasubramaniam Krishnamoorthy Iyengar';
const _email = 'venkatasubramaniam.krishnamoorthy@example.com';

const _windows = [
  (size: Size(780, 360), scale: 1.0),
  (size: Size(640, 360), scale: 1.0),
  (size: Size(780, 360), scale: 1.3),
  (size: Size(640, 360), scale: 1.3),
  (size: Size(400, 700), scale: 1.0),
  (size: Size(800, 1280), scale: 1.0),
  (size: Size(1280, 800), scale: 1.0),
];

String _name(({Size size, double scale}) w) => '${w.size.width.toInt()}×${w.size.height.toInt()} @${w.scale}x';

Future<void> _setWindow(WidgetTester tester, ({Size size, double scale}) w, {double keyboard = 0, EdgeInsets padding = EdgeInsets.zero}) async {
  tester.view.physicalSize = w.size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.view.padding = FakeViewPadding(left: padding.left, top: padding.top, right: padding.right, bottom: padding.bottom);
  tester.platformDispatcher.textScaleFactorTestValue = w.scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Widget _app(Widget home) => ProviderScope(
      overrides: [colorsProvider.overrideWithValue(lightColors), isDarkProvider.overrideWithValue(false)],
      child: MaterialApp(home: home),
    );

/// Same as the other layout tests: the default test font is ~2× wider than Roboto and flags overflows no phone shows.
Future<void> _loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final name in const ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']) {
    final f = File('${dir.path}/$name');
    if (f.existsSync()) loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

const _peer = ConversationPeer(id: 'p', name: 'Lakshmi Narayanan Subramaniam', email: _email, roleLabel: 'Student');

ChatMessage _msg(String id, String text, {bool mine = false}) => ChatMessage(
      id: id,
      senderId: mine ? 'me' : 'p',
      receiverId: mine ? 'p' : 'me',
      text: text,
      createdAt: '2026-09-27T10:0$id:00Z',
    );

final _thread = [
  for (var i = 0; i < 8; i++) _msg('$i', i.isEven ? 'Sir, could you explain question ${i + 1} of the worksheet again?' : 'Sure, look at step two first.', mine: i.isOdd),
];

Widget _conversation({List<ChatMessage>? messages}) => Scaffold(
      body: ConversationView(
        myId: 'me',
        peer: _peer,
        messages: messages ?? _thread,
        loading: false,
        quickPrompts: const [],
        accent: Palette.amber[600]!,
        emptyCopy: const EmptyCopy(title: 'Start a conversation', subtitle: 'Send a message or study resource.'),
        onSendText: (_) async {},
        onPickAttachment: () async {},
        onRetry: (_) {},
        onDiscard: (_) {},
        onRefresh: () {},
        onBack: () {},
      ),
    );

/// Opens a sheet from a real route so it gets the modal's constraints, then lets the entrance settle.
Future<void> _openSheet(WidgetTester tester, Future<void> Function(BuildContext) open) async {
  await tester.pumpWidget(_app(Scaffold(body: Builder(builder: (context) => Center(child: TextButton(onPressed: () => open(context), child: const Text('open')))))));
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadRoboto();
  });

  final students = [
    for (var i = 0; i < 3; i++) AttendanceStudent(id: 's$i', fullName: i == 1 ? null : _long, email: _email, status: AttendanceStatus.values[i], phone: '9876543210'),
  ];

  for (final w in _windows) {
    testWidgets('tutor rows and cards fit ${_name(w)}', (tester) async {
      await _setWindow(tester, w);
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              for (var i = 0; i < students.length; i++)
                AttendanceRosterRow(student: students[i], isSelected: i == 0, isUnsaved: i != 1, isDark: false, c: lightColors, onToggleSelect: () {}, onStatus: (_) {}),
              MarksStudentCard(
                student: const StudentMark(studentId: 'm1', fullName: _long, email: _email, score: 87.5, remarks: 'Consistently strong; watch the algebra section.', marksheetPhotos: [MarksheetPhoto(url: 'https://x/1.jpg', name: 'one.jpg')]),
                totalMarks: 100,
                uploading: null,
                onDraft: (_) {},
                onCommit: (_) {},
                onRemovePhoto: (_) {},
                onUpload: (_) {},
              ),
              const FeeLedgerRow(
                payment: Payment(id: 'p1', studentId: 's1', amount: 150000, status: PaymentStatus.paid, paymentMethod: 'gpay', transactionId: 'UPI1234567890ABCDEF', month: 9, year: 2026, verifiedBy: 'admin'),
                studentName: _long,
                canEdit: true,
                last: false,
                onEdit: _noop,
                onUndo: _noop,
              ),
              const FeeApprovalRow(
                payment: Payment(id: 'p2', studentId: 's1', amount: 150000, status: PaymentStatus.pending, paymentMethod: 'upi', transactionId: '412345678901', proofUrl: 'payment-proofs/s1/x.jpg', month: 9, year: 2026),
                studentName: _long,
                busy: false,
                last: true,
                onReview: _noop,
                onApprove: _noop,
                onReject: _noop,
              ),
              TutorBatchCard(
                item: const BatchWithCount(
                  batch: Batch(id: 'b1', name: 'Class 10 Mathematics Evening Batch', subject: 'Mathematics', schedule: {'days': ['monday', 'friday'], 'time': '6:00 PM - 7:30 PM'}),
                  studentCount: 42,
                  studentIds: ['s1'],
                ),
                atRisk: const [RiskRow(StudentRisk(studentId: 's1', flags: [RiskFlag.attendance, RiskFlag.fees], reasons: ['Absent 4 of last 6 classes', 'Fees pending 2 months']), _long)],
                onAttendance: _noop,
                onMessage: _noop,
                onChat: (_) {},
              ),
              const TodayTuitionScheduleWidget(
                timing: TuitionTiming(id: 't1', date: '2026-09-20', morningActive: true, morningStartTime: '06:00', morningEndTime: '08:00', morningNotes: 'Formula test and long problem-solving drill', eveningActive: true, eveningStartTime: '17:30', eveningEndTime: '20:30'),
                role: UserRole.tutor,
              ),
              FaqTile(
                faq: const BatchFaq(id: 'f1', batchId: 'b1', question: 'How do I pick the substitution in integration by parts?', answer: 'Choose u so that du is simpler: LIATE order.', subject: 'Mathematics', chapter: 'Integrals'),
                batchName: 'Class 12 Maths',
                onEdit: _noop,
                onUnpin: _noop,
              ),
              const FaqSuggestions(matches: [BatchFaq(id: 'f2', batchId: 'b1', question: 'Why is the derivative of a constant zero?', answer: 'It does not change.')]),
              QuickDoubtsBar(prompts: defaultQuickDoubts, onPick: (_) {}),
              ChatComposer(controller: TextEditingController(), peerFirstName: 'Lakshmi', sending: false, onSend: _noop, onAttach: _noop),
            ],
          ),
        ),
      )));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(AttendanceRosterRow), findsNWidgets(3));
    });

    testWidgets('chat conversation fits ${_name(w)} (notch + status bar)', (tester) async {
      final landscape = w.size.width > w.size.height;
      await _setWindow(tester, w, padding: landscape ? const EdgeInsets.only(left: 44, top: 24) : const EdgeInsets.only(top: 24));
      await tester.pumpWidget(_app(_conversation()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text(_peer.name), findsOneWidget);
      expect(find.byType(QuickDoubtsBar), findsOneWidget);
      if (landscape) {
        // Nothing from the thread sits under the left cut-out.
        expect(tester.getTopLeft(find.byType(ChatComposer)).dx, greaterThanOrEqualTo(44));
      }
    });

    testWidgets('empty chat fits ${_name(w)}', (tester) async {
      await _setWindow(tester, w);
      await tester.pumpWidget(_app(_conversation(messages: const [])));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('landscape keyboard keeps the composer and drops header + quick strip', (tester) async {
    await _setWindow(tester, (size: const Size(780, 360), scale: 1.3), keyboard: 200, padding: const EdgeInsets.only(top: 24));
    await tester.pumpWidget(_app(_conversation()));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(ChatComposer), findsOneWidget);
    expect(find.byType(QuickDoubtsBar), findsNothing);
    expect(find.text(_peer.name), findsNothing);
  });

  testWidgets('portrait keyboard keeps the full chat chrome (unchanged phone layout)', (tester) async {
    await _setWindow(tester, (size: const Size(360, 780), scale: 1.0), keyboard: 300, padding: const EdgeInsets.only(top: 24));
    await tester.pumpWidget(_app(_conversation()));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(QuickDoubtsBar), findsOneWidget);
    expect(find.text(_peer.name), findsOneWidget);
  });

  for (final w in _windows.where((w) => w.size.width > w.size.height)) {
    testWidgets('peer profile sheet fits ${_name(w)}', (tester) async {
      await _setWindow(tester, w);
      await _openSheet(tester, (context) => showPeerProfileSheet(context, _peer));
      expect(tester.takeException(), isNull);
      expect(find.text('Back to Conversation'), findsOneWidget);
    });

    testWidgets('batch message sheet fits ${_name(w)}', (tester) async {
      await _setWindow(tester, w);
      await _openSheet(tester, (context) => showBatchMessageSheet(context, batches: const [BatchLite(id: 'b1', name: 'Class 10 Mathematics Evening Batch'), BatchLite(id: 'b2', name: 'Class 9 Science')]));
      expect(tester.takeException(), isNull);
    });

    testWidgets('timing entry sheet fits ${_name(w)}', (tester) async {
      await _setWindow(tester, w);
      await _openSheet(
        tester,
        (context) => showTimingEntryDialog(
          context,
          date: '2026-09-20',
          batches: const [BatchOption(id: 'b1', name: 'Class 10 Mathematics Evening Batch', subject: 'Mathematics')],
          selectedBatchId: 'b1',
          onSave: (_, _) async {},
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('FAQ editor sheet fits ${_name(w)}', (tester) async {
      await _setWindow(tester, w);
      await _openSheet(tester, (context) => showFaqEditor(context, batchId: 'b1', question: 'How do I pick u in integration by parts?', answer: 'LIATE order.', offerResolve: true));
      expect(tester.takeException(), isNull);
    });

    testWidgets('question bank sheet fits ${_name(w)}', (tester) async {
      await _setWindow(tester, w);
      await _openSheet(tester, (context) => showQuestionBankSheet(context, existingPrompts: const [], onAdd: (_) {}));
      expect(tester.takeException(), isNull);
      expect(find.text('Question bank'), findsOneWidget);
    });
  }
}

void _noop() {}
