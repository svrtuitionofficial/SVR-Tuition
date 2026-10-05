// The report card student sheet at phone, landscape and tablet sizes (1.6x text on the smallest).
// Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/shared/report_cards/report_card_sheets.dart';
import 'package:svr_tuition/screens/shared/report_cards_screen.dart';
import 'package:svr_tuition/theme/theme.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(800, 1280), 1.0)];

const _student = RcStudent('s1', 'Subramanian Venkatakrishnan Ramaswamy Iyer');
final _targets = [
  const RcTarget(studentId: 's1', phone: '9876543210', contactName: 'Venkatakrishnan Ramaswamy', relation: 'Father', sent: true),
  const RcTarget(studentId: 's1', phone: '12', contactName: 'Mother with a very long name indeed', relation: 'Mother', sent: false),
];

RcContext _ctx() => RcContext(
      month: (month: 9, year: 2026),
      admin: true,
      tracking: true,
      uid: 'u',
      summaryFor: (_) async => const ReportCardSummary(
        link: 'https://x/api/report-cards/pdf?token=t',
        studentName: 'Subramanian',
        monthLabel: 'September 2026',
        feeStatus: 'Pending approval',
        grade: 'A+',
        summary: 'Attended 21 of 23 classes (91%), scored an average of 67% across 4 tests and submitted 10 of 12 homework assignments.',
        attendancePercent: 91.5,
        averagePercent: 67,
        lateCount: 3,
        lateMinutes: 100,
      ),
      emailOne: (_, {bool force = false}) async {},
      markWhatsApp: (_) {},
      reload: () async {},
    );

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

void main() {
  setUpAll(_loadRoboto);

  for (final status in const [
    RcStatus(emailed: true, emailedTo: 'father.with.a.long.address@example.com, student.address@example.com', waSent: 1, waTotal: 2),
    RcStatus(emailProblem: 'SMTP 550: mailbox unavailable for this recipient because the domain does not exist', waTotal: 2),
  ]) {
    for (final (size, scale) in _sizes) {
      testWidgets('student report sheet (${status.emailed ? 'emailed' : 'failed'}) fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(Spacing.lg),
                child: StudentReportSheet(student: _student, targets: _targets, status: status, ctx: _ctx(), busy: false),
              ),
            ),
          ),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final e = tester.takeException();
        final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
        expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
        expect(find.text('View PDF'), findsOneWidget);
      });
    }
  }
}
