// v3.6 parent / shared / chat / auth pieces at every size the app ships to: a 320×568 phone at 1.6× text,
// 360×780, 412×915, an 800×1280 tablet and the same tablet in landscape. Any RenderFlex overflow surfaces as a
// FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/auth/roles.dart';
import 'package:svr_tuition/components/auth/student_details_fields.dart';
import 'package:svr_tuition/components/chat/chat_composer.dart';
import 'package:svr_tuition/lib/leave_requests.dart';
import 'package:svr_tuition/models/doubt.dart';
import 'package:svr_tuition/models/doubt_reply.dart';
import 'package:svr_tuition/models/marks.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/screens/parent/results_screen.dart';
import 'package:svr_tuition/screens/shared/doubt_thread_screen.dart';
import 'package:svr_tuition/screens/shared/doubts_screen.dart';
import 'package:svr_tuition/screens/shared/leave_approvals_screen.dart';
import 'package:svr_tuition/screens/tutor/chat_list_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(412, 915), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _long = 'Priya Raghunathan Venkatasubramanian';

final _student = Profile(id: 's1', email: 'priya.raghunathan.longname@example.com', fullName: _long, role: UserRole.student, isActive: true);

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child, {bool dark = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: dark ? ThemeData.dark() : null,
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
        home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))),
      ),
    ),
  );
  await tester.pump();
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build, {void Function(WidgetTester tester)? verify}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build());
      verify?.call(tester);
    });
  }
}

/// The test font renders every glyph 1 em wide (about twice Roboto); load the SDK's Roboto so widths match devices.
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

Doubt _doubt({String status = 'open', String? firstResponseAt}) => Doubt.fromJson({
      'id': 'd1',
      'student_id': 's1',
      'batch_id': 'b1',
      'subject': 'Mathematics (Advanced)',
      'chapter': 'Quadratic Equations and Inequalities',
      'question': 'In question 14 of the worksheet, why does the discriminant decide the number of real roots? I tried completing the square and got stuck.',
      'status': status,
      'first_response_at': firstResponseAt,
      'created_at': '2026-09-01T10:00:00Z',
      'student': {'full_name': _long, 'email': _student.email},
      'batch': {'name': 'Class 10 CBSE Evening Batch (Tue/Thu/Sat)'},
    });

Marks _mark() => Marks.fromJson({
      'id': 'm1',
      'exam_id': 'e1',
      'student_id': 's1',
      'score': 187.5,
      'remarks': 'Careful with signs in the last two problems. Otherwise very neat working, keep it up!',
      'created_at': '2026-09-01T10:00:00Z',
      'exam': {
        'name': 'Quarterly Examination - Mathematics Paper II',
        'description': 'Chapters 1 to 6, including the practical geometry section.',
        'total_marks': 200,
        'exam_date': '2026-08-28',
        'batch': {'name': 'Class 10 CBSE Evening Batch'},
      },
    });

void main() {
  setUpAll(_loadRoboto);

  group('doubt desk', () {
    _forEachSize('staff queue row (breached, long names)', () => DoubtRow(doubt: _doubt(), showStudent: true, onTap: () {}), verify: (t) {
      expect(find.textContaining(_long), findsOneWidget);
      expect(find.textContaining('Waiting'), findsOneWidget);
    });
    _forEachSize('student queue row (answered)', () => DoubtRow(doubt: _doubt(firstResponseAt: '2026-09-01T11:00:00Z'), showStudent: false, onTap: () {}));
    _forEachSize(
      'staff header numbers',
      () => const DoubtStatsRow(stats: (open: 1284, breached: 312, resolved: 10452, avgHours: 118.4), accent: Colors.teal),
      verify: (t) {
        expect(find.text('1284'), findsOneWidget);
        expect(find.text('118h'), findsOneWidget);
      },
    );
    _forEachSize(
      'reply bubble with an attachment',
      () => DoubtReplyBubble(
        reply: DoubtReply.fromJson({
          'id': 'r1',
          'doubt_id': 'd1',
          'sender_id': 't1',
          'text': 'Look at b² − 4ac: when it is negative the square root has no real value, so the parabola never meets the x-axis.',
          'attachment_url': 'https://example.com/worked-solution.pdf',
          'attachment_name': 'worked-solution-question-14-quadratic-equations-final.pdf',
          'created_at': '2026-09-01T11:00:00Z',
        }),
        mine: false,
        name: _long,
        onOpenAttachment: (_) {},
      ),
    );
    _forEachSize(
      'composer (student, AI follow-up)',
      () => DoubtComposer(doubt: _doubt(), profile: _student, aiReplies: 1, onReply: (_) {}),
      verify: (t) {
        expect(find.text('Ask AI a follow-up'), findsOneWidget);
        expect(find.text('Send'), findsOneWidget);
      },
    );

    testWidgets('typing in the composer enables Send without touching the bubbles above', (tester) async {
      var bubbleBuilds = 0;
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  Builder(builder: (_) {
                    bubbleBuilds++;
                    return const AiTutorReplyBubble(text: 'Answer', createdAt: '2026-09-01T11:00:00Z');
                  }),
                  DoubtComposer(doubt: _doubt(), profile: _student, aiReplies: 0, onReply: (_) {}),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      final before = bubbleBuilds;
      await tester.enterText(find.byType(TextField), 'One more thing about question 14');
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'One more thing about question 14, part b');
      await tester.pump();
      expect(bubbleBuilds, before);
      expect(tester.takeException(), isNull);
    });
  });

  group('parent results', () {
    _forEachSize('result card (collapsed)', () => ResultCard(mark: _mark(), open: false, onToggle: () {}), verify: (t) => expect(find.text('187.5/200'), findsOneWidget));
    _forEachSize('result card (expanded)', () => ResultCard(mark: _mark(), open: true, onToggle: () {}), verify: (t) => expect(find.text("Teacher's Remarks"), findsOneWidget));
  });

  group('leave approvals', () {
    _forEachSize(
      'queue row from a cached page',
      () {
        final item = LeaveApprovalItem.fromJson({
          'id': 'a',
          'student_id': 's1',
          'requested_by': 'p1',
          'start_date': '2026-09-28',
          'end_date': '2026-10-02',
          'reason': 'Family function out of town; we travel on the 27th evening and are back on the 3rd.',
          'status': 'pending',
          'created_at': '2026-09-20T10:00:00Z',
          'student_name': _long,
          'requester_name': 'Raghunathan Venkatasubramanian Iyer',
          'hint': [3, 2],
        });
        return LeaveApprovalCard(request: item.request, studentName: item.studentName, requesterName: item.requesterName, hint: item.hint, selected: true, onSelect: (_) {}, onApprove: () {}, onReject: () {}, onTap: () {});
      },
      verify: (t) => expect(find.textContaining('Attendance already marked on 3 days (2 absent)'), findsOneWidget),
    );

    test('a request keeps its embedded names through toJson', () {
      final r = LeaveRequest.fromJson({'id': 'a', 'student_id': 's1', 'requested_by': 's1', 'start_date': '2026-09-28', 'end_date': '2026-09-28', 'student': {'full_name': 'Asha'}});
      expect(LeaveRequest.fromJson(r.toJson()).studentName, 'Asha');
    });
  });

  group('tutor chat list', () {
    _forEachSize(
      'student row with unread messages',
      () => TutorChatRow(name: _long, email: _student.email, unread: 128, onTap: () {}, onInfo: () {}),
      verify: (t) {
        expect(find.text('99+ unread'), findsOneWidget);
        // Icon-only button: labelled and a full touch target.
        final info = find.bySemanticsLabel('Overview of $_long');
        expect(info, findsOneWidget);
        expect(t.getSize(info).shortestSide, greaterThanOrEqualTo(kTouchTarget));
      },
    );
    _forEachSize('student row without a name', () => TutorChatRow(name: null, email: _student.email, onTap: () {}, onInfo: () {}), verify: (t) => expect(find.textContaining('unread'), findsNothing));
  });

  group('chat composer', () {
    for (final (size, scale) in _sizes) {
      testWidgets('attach and send are full touch targets at ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
        final text = TextEditingController(text: 'Hello');
        addTearDown(text.dispose);
        await _pumpAt(tester, size, scale, ChatComposer(controller: text, peerFirstName: 'Lakshmi', sending: false, onSend: () {}, onAttach: () {}));
        for (final label in ['Attach photo or document', 'Send message']) {
          final s = tester.getSize(find.bySemanticsLabel(label));
          expect(s.width, greaterThanOrEqualTo(kTouchTarget), reason: label);
          expect(s.height, greaterThanOrEqualTo(kTouchTarget), reason: label);
        }
      });
    }
  });

  group('signup details', () {
    StudentDetails details() => StudentDetails.empty.copyWith(fatherName: 'Raghunathan Venkatasubramanian', fatherPhone: '9876543210', motherName: 'Lakshmi Raghunathan', motherPhone: '9876543211');

    _forEachSize('student details fields', () => StudentDetailsFields(value: details(), onChange: (_) {}));

    testWidgets('name and number share a row on a roomy phone and stack on a narrow one', (tester) async {
      await _pumpAt(tester, const Size(412, 915), 1.0, StudentDetailsFields(value: details(), onChange: (_) {}));
      expect(tester.getTopLeft(find.textContaining('Father Name', findRichText: true)).dy, tester.getTopLeft(find.textContaining('Father Mobile Number', findRichText: true)).dy);

      await _pumpAt(tester, const Size(320, 568), 1.6, StudentDetailsFields(value: details(), onChange: (_) {}));
      expect(tester.getTopLeft(find.textContaining('Father Mobile Number', findRichText: true)).dy, greaterThan(tester.getTopLeft(find.textContaining('Father Name', findRichText: true)).dy));
      expect(tester.getTopLeft(find.textContaining('Father Mobile Number', findRichText: true)).dx, tester.getTopLeft(find.textContaining('Father Name', findRichText: true)).dx);
    });
  });
}
