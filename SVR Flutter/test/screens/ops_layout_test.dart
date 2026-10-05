// Admissions, messaging hub and live classes at the sizes that break real phones (320×568 at 1.6× text,
// landscape, tablet). Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/auth/auth_provider.dart';
import 'package:svr_tuition/models/profile.dart' show UserRole;
import 'package:svr_tuition/screens/admin/admissions/admissions_screen.dart';
import 'package:svr_tuition/screens/ops/compose_message_screen.dart';
import 'package:svr_tuition/screens/ops/lead_detail_screen.dart';
import 'package:svr_tuition/screens/ops/live_class_detail_screen.dart';
import 'package:svr_tuition/screens/ops/message_log_screen.dart';
import 'package:svr_tuition/screens/ops/messaging_tabs.dart';
import 'package:svr_tuition/screens/ops/ops_logic.dart';
import 'package:svr_tuition/screens/shared/live_classes_screen.dart';
import 'package:svr_tuition/screens/shared/messaging_hub_screen.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/ui.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

final _now = DateTime.now().toUtc();
const _long = 'Subramanian Venkatakrishnan Ramaswamy Iyer';
final _leads = [
  Lead(
    id: '1',
    name: _long,
    status: 'new',
    source: 'website',
    parentName: 'Venkatakrishnan Ramaswamy Iyer',
    parentPhone: '9876543210',
    standard: 'Class 10',
    board: 'CBSE',
    subjects: const ['Mathematics', 'Science', 'Social Science', 'English'],
    area: 'Anna Nagar West Extension',
    referralCode: 'REF-ABCDEFGH',
    notes: 'Wants evening batch; elder sister studied here in 2022 and scored well.',
    nextFollowUpAt: _now.subtract(const Duration(hours: 3)),
    createdAt: _now.subtract(const Duration(days: 3)),
  ),
  Lead(
    id: '2',
    name: 'Anu',
    status: 'demo_scheduled',
    source: 'referral',
    phone: '9123456780',
    demoAt: _now.add(const Duration(days: 1)),
    nextFollowUpAt: _now.add(const Duration(hours: 1)),
    createdAt: _now,
  ),
  Lead(id: '3', name: 'Kavin', status: 'joined', createdAt: _now.subtract(const Duration(days: 10)), convertedAt: _now.subtract(const Duration(days: 2))),
  const Lead(id: '4', name: 'Divya', status: 'lost', lostReason: 'Fees too high'),
];

final _message = <String, dynamic>{
  'id': 'm1',
  'title': 'Parent-teacher meeting on Saturday for every batch of the centre',
  'body': 'Dear {parent}, a parent-teacher meeting for {batch} is scheduled on {date}. We look forward to discussing {student}\'s progress with you.',
  'audience_label': 'Class 10 Morning Mathematics Intensive, Class 9 Evening Science, Class 8 Weekend',
  'send_to': 'both',
  'channels': ['inapp', 'push', 'email', 'whatsapp_queue'],
  'send_at': _now.add(const Duration(days: 1)).toIso8601String(),
  'repeat': 'weekly',
  'status': 'scheduled',
  'source': 'compose',
  'run_count': 3,
  'last_run_at': _now.toIso8601String(),
  'stats': {'recipients': 120},
  'error': null,
};

final _log = <String, dynamic>{
  'message': {..._message, 'status': 'sent', 'repeat': 'none', 'error': 'Some students are not in your batches any more'},
  'summary': {
    'run': 3,
    'recipients': 3,
    'inapp': 2,
    'read': 1,
    'pushSent': 1,
    'pushFailed': 1,
    'pushMuted': 1,
    'noDevice': 1,
    'emailSent': 2,
    'emailPending': 1,
    'emailFailed': 1,
    'waTotal': 2,
    'waSent': 1,
  },
  'deliveries': [
    {'id': 'd1', 'name': 'Venkatakrishnan Ramaswamy Iyer', 'role': 'parent', 'phone': '9876543210', 'hasApp': true, 'push': 'sent', 'email': 'sent', 'read': true, 'wa': 'sent'},
    {'id': 'd2', 'name': _long, 'role': 'student', 'phone': null, 'hasApp': true, 'push': 'failed', 'email': 'failed', 'read': false, 'wa': null},
    {'id': 'd3', 'name': 'Lakshmi', 'role': 'parent', 'phone': '9988776655', 'hasApp': false, 'push': 'skipped', 'email': 'skipped', 'read': null, 'wa': 'pending'},
  ],
};

final _liveRow = <String, dynamic>{
  'id': 'c1',
  'batch_id': 'b1',
  'topic': 'Quadratic equations and the discriminant — worked examples from previous board papers',
  'meeting_url': 'https://meet.google.com/abc-defg-hij',
  'status': 'live',
  'started_at': _now.subtract(const Duration(minutes: 12)).toIso8601String(),
};

Future<void> _pump(WidgetTester tester, Size size, double scale, Widget child, {bool scroll = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          body: scroll ? SingleChildScrollView(padding: const EdgeInsets.all(Spacing.lg), child: child) : child,
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [roleProvider.overrideWithValue(UserRole.admin), userIdProvider.overrideWithValue('u1')],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: app!,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build, {bool scroll = true}) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) => _pump(tester, size, scale, build(), scroll: scroll));
  }
}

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

Future<void> _noop() async {}

void main() {
  setUpAll(_loadRoboto);

  // Admissions
  _forEachSize('admissions pipeline', () => AdmissionsPipeline(leads: _leads, onOpen: (_) {}, onRefresh: _noop, onAdd: () {}, onShare: () {}, onChanged: () {}), scroll: false);
  _forEachSize('admissions pipeline (empty)', () => AdmissionsPipeline(leads: const [], onOpen: (_) {}, onRefresh: _noop, onAdd: () {}, onShare: () {}, onChanged: () {}), scroll: false);
  _forEachSize('admissions funnel', () => AdmissionsFunnel(leads: _leads, onRefresh: _noop), scroll: false);
  _forEachSize('lead header + activity', () {
    final data = (
      lead: _leads.first,
      activities: <Map<String, dynamic>>[
        {
          'kind': 'status',
          'from_status': 'demo_scheduled',
          'to_status': 'demo_done',
          'note': 'Came with father; liked the teaching style but asked about weekend timings',
          'created_at': _now.toIso8601String(),
        },
        {'kind': 'call', 'note': null, 'created_at': _now.toIso8601String()},
      ],
      demoBatch: 'Class 10 Morning Mathematics Intensive Batch',
    );
    return Column(
      children: [
        LeadHeader(data: data),
        for (final a in data.activities) LeadActivityRow(a: a),
      ],
    );
  });

  // Messaging
  _forEachSize(
    'message card',
    () => Column(
      children: [
        MessageCard(message: _message, onTap: () {}),
        MessageCard(message: {..._message, 'status': 'failed', 'source': 'trigger:absent'}, onTap: () {}),
      ],
    ),
  );
  _forEachSize('delivery log', () => MessageLogView(data: _log, cancelling: false, onCancel: () {}));
  _forEachSize(
    'whatsapp queue card',
    () => WhatsAppQueueCard(
      row: {
        'id': 'q1',
        'recipient_name': 'Venkatakrishnan Ramaswamy Iyer',
        'phone': '9876543210',
        'body': _message['body'],
        'message': {'title': _message['title']},
      },
      busy: false,
      onSend: () {},
      onMark: (_) {},
    ),
  );
  _forEachSize(
    'automation card',
    () => TriggerCard(
      event: 'fee_due',
      row: const {
        'event': 'fee_due',
        'enabled': true,
        'template_id': 't1',
        'send_to': 'both',
        'channels': ['inapp', 'push', 'email', 'whatsapp_queue'],
        'config': {'day': 10},
      },
      templates: const [
        {'id': 't1', 'name': 'Fee due reminder with a rather long template name'},
      ],
      onSaved: _noop,
    ),
  );
  _forEachSize(
    'compose message',
    () => ComposeMessageScreen(
      template: _message,
      scopeLoader: () async => (batches: [for (var i = 0; i < 12; i++) (id: 'b$i', name: 'Class ${i + 1} Mathematics batch')], students: [(id: 's1', name: _long)]),
      templatesLoader: () async => [
        {
          'id': 't1',
          'name': 'Parent-teacher meeting',
          'title': 'PTM',
          'body': 'Dear {parent}',
          'category': 'events',
          'channels': ['inapp'],
        },
      ],
    ),
    scroll: false,
  );
  testWidgets('messaging hub mounts (tabs render, data errors handled)', (tester) async {
    await _pump(tester, const Size(320, 568), 1.6, const MessagingHubScreen(), scroll: false);
    expect(find.text('Messaging Hub'), findsOneWidget);
  });

  // Live classes
  _forEachSize(
    'live banner + class rows',
    () => Column(
      children: [
        LiveBanner(
          row: _liveRow,
          batch: 'Class 10 Morning Mathematics Intensive Batch',
          trailing: AppButton(title: 'Join now', onPressed: () {}, fullWidth: true),
        ),
        LiveClassRow(
          row: {..._liveRow, 'status': 'scheduled', 'scheduled_at': _now.add(const Duration(hours: 2)).toIso8601String()},
          batch: 'Class 10 Morning Mathematics Intensive Batch',
          badge: const AppBadge(label: 'Attendance saved', tone: BadgeTone.success),
          actions: [
            AppButton(title: 'Cancel', size: ButtonSize.sm, onPressed: () {}),
            AppButton(title: 'Start now', size: ButtonSize.sm, onPressed: () {}),
          ],
        ),
      ],
    ),
  );
  _forEachSize(
    'start live sheet',
    () => StartLiveSheet(batches: const [(id: 'b1', name: 'Class 10 Morning Mathematics Intensive Batch'), (id: 'b2', name: 'Physics')], links: const {'b1': 'https://meet.google.com/abc-defg-hij'}),
  );
  _forEachSize(
    'attendance review sheet',
    () => AttendanceReviewSheet(
      batchId: 'b1',
      classId: 'c1',
      date: '2026-10-06',
      students: [for (var i = 0; i < 25; i++) (id: 's$i', name: i == 0 ? _long : 'Student $i')],
      joins: {'s0': _now, 's3': _now},
    ),
  );

  testWidgets('pipeline phone stage chips filter the list', (tester) async {
    await _pump(tester, const Size(360, 780), 1, AdmissionsPipeline(leads: _leads, onOpen: (_) {}, onRefresh: _noop, onAdd: () {}, onShare: () {}, onChanged: () {}), scroll: false);
    expect(find.text("Today's follow-ups"), findsOneWidget);
    await tester.ensureVisible(find.text('Lost (1)'));
    await tester.pump();
    await tester.tap(find.text('Lost (1)'));
    await tester.pump();
    expect(find.text('Divya'), findsOneWidget);
    expect(find.text('Anu'), findsNothing);
  });

  testWidgets('compose preview renders placeholders with fallbacks', (tester) async {
    await _pump(
      tester,
      const Size(800, 1280),
      1,
      ComposeMessageScreen(
        template: const {
          'title': 'Hi {student}',
          'body': 'Fee {amount} due',
          'channels': ['push'],
        },
        scopeLoader: () async => (batches: const [(id: 'b1', name: 'B1')], students: const <({String id, String name})>[]),
        templatesLoader: () async => const [],
      ),
      scroll: false,
    );
    expect(find.text('Hi your child'), findsOneWidget);
    expect(find.text('Fee the fee due'), findsOneWidget);
  });
}
