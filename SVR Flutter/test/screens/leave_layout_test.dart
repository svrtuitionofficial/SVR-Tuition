// Leave request / approval cards and the apply form at the sizes that break layouts: a 320 dp phone at 1.6x
// text, a 360 dp phone, an 800 dp tablet and a 1280 dp landscape tablet. Any RenderFlex overflow fails.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/leave_requests.dart';
import 'package:svr_tuition/screens/shared/leave_approvals_screen.dart';
import 'package:svr_tuition/screens/shared/leave_requests_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [
  (size: Size(320, 568), scale: 1.6),
  (size: Size(360, 780), scale: 1.0),
  (size: Size(800, 1280), scale: 1.0),
  (size: Size(1280, 800), scale: 1.0),
];

const _long = 'Venkatasubramaniam Krishnamoorthy Iyengar';
const _reason = 'High fever since last night; the doctor advised complete rest and a follow-up visit before returning to class.';

/// flutter_test's default font draws every glyph 1 em wide; load the SDK's Roboto so widths are realistic.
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

LeaveRequest _req(String id, {String status = 'pending', String? note, String requestedBy = 's1'}) => LeaveRequest(
      id: id,
      studentId: 's1',
      requestedBy: requestedBy,
      startDate: '2026-12-30',
      endDate: '2027-01-02',
      reason: _reason,
      status: status,
      reviewNote: note,
      createdAt: DateTime.now().toUtc().subtract(const Duration(hours: 3)).toIso8601String(),
    );

Future<void> _pump(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [colorsProvider.overrideWithValue(lightColors), isDarkProvider.overrideWithValue(false)],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child))),
    ),
  );
  await tester.pump();
  final e = tester.takeException();
  expect(e, isNull, reason: '${size.width}x${size.height} @${scale}x\n${e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : e}');
}

void main() {
  setUpAll(_loadRoboto);

  for (final v in _sizes) {
    final label = '${v.size.width.toInt()}x${v.size.height.toInt()} @${v.scale}x';

    testWidgets('request cards fit $label', (tester) async {
      await _pump(
        tester,
        v.size,
        v.scale,
        Column(spacing: 12, children: [
          LeaveRequestCard(request: _req('a'), onCancel: () {}),
          LeaveRequestCard(request: _req('b', status: 'rejected', note: 'Unit test that day - please attend and apply for the next day instead.')),
          LeaveRequestCard(request: _req('c', status: 'approved')),
        ]),
      );
      expect(find.text('Cancel request'), findsOneWidget);
      expect(find.text('Not approved'), findsOneWidget);
      expect(find.text('30 Dec 2026 – 2 Jan 2027'), findsNWidgets(3));
    });

    testWidgets('apply form fits $label', (tester) async {
      var submitted = false;
      await _pump(
        tester,
        v.size,
        v.scale,
        LeaveApplyForm(
          todayIso: '2026-09-27',
          existing: const [],
          onSubmit: (_, _, _) async => submitted = true,
        ),
      );
      await tester.tap(find.text('Family function'));
      await tester.pump();
      expect(find.byWidgetPredicate((w) => w is EditableText && w.controller.text == 'Family function'), findsOneWidget);
      // No dates yet: the inline error shows and onSubmit is never called.
      await tester.ensureVisible(find.text('Send Request'));
      await tester.tap(find.text('Send Request'));
      await tester.pump();
      expect(find.text('Choose the leave dates'), findsOneWidget);
      expect(submitted, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('approval cards fit $label', (tester) async {
      await _pump(
        tester,
        v.size,
        v.scale,
        Column(spacing: 12, children: [
          LeaveApprovalCard(
            request: _req('a', requestedBy: 'p1'),
            studentName: _long,
            requesterName: _long,
            hint: (marked: 3, absent: 2),
            selected: true,
            onSelect: (_) {},
            onApprove: () {},
            onReject: () {},
            onTap: () {},
          ),
          LeaveApprovalCard(request: _req('b', status: 'approved', note: 'Get well soon'), studentName: _long),
        ]),
      );
      expect(find.text('Attendance already marked on 3 days (2 absent) in this range'), findsOneWidget);
      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Approved'), findsOneWidget);
    });
  }
}
