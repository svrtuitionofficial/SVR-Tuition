// Announcements: audience → server targets, validation, request body, history parsing, the composer's send flow
// and layout at the sizes that break real phones. Harness as in class_qr_layout_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/announcements/announce_sheet.dart';
import 'package:svr_tuition/lib/announcements.dart';
import 'package:svr_tuition/screens/shared/announcements_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];
const _longBatch = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';
const _a = '11111111-1111-4111-8111-111111111111';
const _b = '22222222-2222-4222-8222-222222222222';
const _c = '33333333-3333-4333-8333-333333333333';

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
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

void _forEachSize(String name, Widget Function() build) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      await _pumpAt(tester, size, scale, build());
    });
  }
}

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

Announcement _sent({bool emailed = true, String priority = 'high', String? label = _longBatch, int count = 1240}) => Announcement(
  id: 'a1',
  senderId: 'u1',
  senderName: 'Venkatasubramaniam Krishnamoorthy Iyengar',
  senderRole: 'tutor',
  title: 'Change in class timing for the Deepavali week and the following Monday',
  message: 'From Monday the class will be held from 5:30 PM to 7:00 PM. Please be on time and bring the worksheet. ' * 3,
  recipients: const ['batch:$_a', 'batch:$_b'],
  audienceLabel: label,
  priority: priority,
  includeParents: true,
  emailed: emailed,
  recipientCount: count,
  createdAt: '2026-09-28T04:30:00Z',
);

void main() {
  setUpAll(_loadRoboto);

  group('audience', () {
    test('a tutor may only pick batches or one student', () {
      expect(audiencesFor(admin: false), [AnnounceAudience.batches, AnnounceAudience.student]);
      expect(audiencesFor(admin: true), AnnounceAudience.values);
    });

    test('maps every audience to the server targets', () {
      expect(resolveAudience(AnnounceAudience.everyone).targets, ['all', 'role:parent', 'role:tutor']);
      expect(resolveAudience(AnnounceAudience.students).targets, ['all']);
      expect(resolveAudience(AnnounceAudience.parents).targets, ['role:parent']);
      expect(resolveAudience(AnnounceAudience.tutors).targets, ['role:tutor']);
    });

    test('batches: only known ones, in list order, with a readable label', () {
      const names = {_a: 'Maths A', _b: 'Physics B', _c: 'Chem C'};
      final two = resolveAudience(AnnounceAudience.batches, batchIds: {_b, _a, 'gone'}, batchNames: names);
      expect(two.targets, ['batch:$_a', 'batch:$_b']);
      expect(two.label, 'Maths A and Physics B');
      expect(resolveAudience(AnnounceAudience.batches, batchIds: {_a, _b, _c}, batchNames: names).label, '3 batches');
      expect(resolveAudience(AnnounceAudience.batches, batchNames: names).targets, isEmpty);
    });

    test('one student: nothing until picked', () {
      expect(resolveAudience(AnnounceAudience.student).targets, isEmpty);
      final one = resolveAudience(AnnounceAudience.student, studentId: _a, studentName: ' Arun ');
      expect(one.targets, ['student:$_a']);
      expect(one.label, 'Arun');
    });

    test('the parents option only shows where it changes who is reached', () {
      expect(parentsOptionApplies(['all']), isTrue);
      expect(parentsOptionApplies(['batch:$_a']), isTrue);
      expect(parentsOptionApplies(['student:$_a']), isTrue);
      expect(parentsOptionApplies(['family:$_a']), isFalse);
      expect(parentsOptionApplies(['role:parent', 'role:tutor']), isFalse);
    });
  });

  group('validation and body', () {
    test('rejects missing audience, short text, over-long text and unfilled template blanks', () {
      String? check({String title = 'Holiday', String message = 'Centre closed on Friday', List<String> to = const ['all']}) =>
          validateAnnouncement(title: title, message: message, recipients: to);
      expect(check(), isNull);
      expect(check(to: const []), contains('Choose who'));
      expect(check(to: List.filled(announceTargetsMax + 1, 'family:$_a')), contains('at most'));
      expect(check(title: ' a '), contains('title'));
      expect(check(title: 'x' * (announceTitleMax + 1)), contains('title'));
      expect(check(message: 'hi'), contains('message'));
      expect(check(message: 'x' * (announceMessageMax + 1)), contains('message'));
      expect(check(message: announceTemplates.first.message), contains('blanks'));
      expect(check(message: 'Marks < 40 and > 35 get a retest'), isNull, reason: 'plain comparisons are not template blanks');
    });

    test('one target goes as a string, several as a list; options only when set', () {
      final one = announceBody(title: ' Holiday ', message: ' Closed Friday ', recipients: const ['all']);
      expect(one, {'title': 'Holiday', 'message': 'Closed Friday', 'recipients': 'all', 'type': 'announcement', 'priority': 'normal', 'announce': true});
      final many = announceBody(
        title: 'Fees',
        message: 'Fee due this week',
        recipients: const ['family:$_a', 'family:$_b'],
        audienceLabel: ' 2 families ',
        type: 'payment',
        priority: 'high',
        link: '/parent/payments',
        includeParents: true,
        email: true,
      );
      expect(many['recipients'], ['family:$_a', 'family:$_b']);
      expect(many, containsPair('includeParents', true));
      expect(many, containsPair('channels', {'email': true}));
      expect(many, containsPair('link', '/parent/payments'));
      expect(many, containsPair('audienceLabel', '2 families'));
    });

    test('search text cannot break the PostgREST filter', () {
      expect(announceSearchTerm('  arun%,phone.eq.(1)  '), 'arun phone.eq. 1');
      expect(announceSearchTerm('98765_43210'), '98765 43210');
    });
  });

  group('history', () {
    test('round-trips through the cache and tolerates missing fields', () {
      final a = Announcement.fromJson(_sent().toJson());
      expect(a.recipients, ['batch:$_a', 'batch:$_b']);
      expect(a.audience, _longBatch);
      expect(a.important, isTrue);
      final bare = Announcement.fromJson(const {'id': 'x', 'title': 'T', 'message': 'M', 'created_at': '2026-09-28T04:30:00Z'});
      expect(bare.recipients, isEmpty);
      expect(bare.recipientCount, 0);
      expect(bare.emailed, isFalse);
    });

    test('describes raw targets when no label was stored', () {
      expect(describeTargets(const ['all', 'role:parent', 'role:tutor']), 'Everyone');
      expect(describeTargets(const ['batch:$_a', 'batch:$_b', 'family:$_c']), '2 batches, 1 family');
      expect(describeTargets(const []), 'Recipients');
      expect(_sent(label: '  ').audience, '2 batches');
    });
  });

  group('composer', () {
    testWidgets('validates, asks once, sends what was typed and reports it', (tester) async {
      final calls = <Map<String, Object?>>[];
      AnnounceResult? done;
      await _pumpAt(
        tester,
        const Size(360, 780),
        1,
        AnnounceForm(
          recipients: const ['batch:$_a'],
          audienceLabel: 'Maths A',
          type: 'class',
          link: '/student/attendance',
          onSent: (r) => done = r,
          send: ({required title, required message, required recipients, audienceLabel, type = 'announcement', priority = 'normal', link, includeParents = false, email = false}) async {
            calls.add({'title': title, 'message': message, 'recipients': recipients, 'label': audienceLabel, 'type': type, 'priority': priority, 'link': link, 'parents': includeParents, 'email': email});
            return const AnnounceResult(recipientCount: 42, emailQueued: false);
          },
        ),
      );

      await tester.tap(find.text('Send'));
      await tester.pump();
      expect(find.textContaining('Add a title'), findsOneWidget);
      expect(calls, isEmpty);

      await tester.enterText(find.byType(TextField).at(0), 'Class cancelled');
      await tester.enterText(find.byType(TextField).at(1), 'No class today, make-up on Sunday.');
      await tester.pump();
      expect(find.text('34 / $announceMessageMax'), findsOneWidget);

      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(find.text('Send to Maths A?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Send').last);
      await tester.pumpAndSettle();

      expect(calls, [
        {'title': 'Class cancelled', 'message': 'No class today, make-up on Sunday.', 'recipients': ['batch:$_a'], 'label': 'Maths A', 'type': 'class', 'priority': 'normal', 'link': '/student/attendance', 'parents': true, 'email': false},
      ]);
      expect(done?.recipientCount, 42);
      // Toast timers
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('layout', () {
    _forEachSize('composer form', () => AnnounceForm(recipients: const ['batch:$_a', 'batch:$_b'], audienceLabel: _longBatch, initialTitle: _sent().title, initialMessage: _sent().message, onSent: (_) {}));
    _forEachSize('history tile', () => AnnouncementTile(item: _sent(), showSender: true, mine: false));
    _forEachSize('history tile, bare', () => AnnouncementTile(item: _sent(emailed: false, priority: 'normal', label: null, count: 1)));
    _forEachSize('detail', () => AnnouncementDetail(item: _sent(), showSender: true, mine: false, onReuse: () {}));
  });
}
