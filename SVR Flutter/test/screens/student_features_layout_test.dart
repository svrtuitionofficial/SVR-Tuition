// Results "By subject", the attendance month calendar and student search results at the sizes that break real
// phones (any RenderFlex overflow fails). Harness as in v36_features_test.dart.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/student_search.dart';
import 'package:svr_tuition/models/attendance.dart';
import 'package:svr_tuition/screens/student/attendance/month_grid.dart';
import 'package:svr_tuition/screens/student/results/subject_trends.dart';
import 'package:svr_tuition/screens/student/search_screen.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0)];
const _long = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';

Future<void> _pumpAt(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: app!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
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

void main() {
  setUpAll(_loadRoboto);

  _forEachSize(
    'subject trends',
    () => const SubjectTrendsSection(
      trends: [
        SubjectTrend(subject: _long, points: [40, 55, 72, 64, 88, 91, 79, 100], tests: 14, delta: -21),
        SubjectTrend(subject: 'Maths', points: [70], tests: 1, delta: null),
        SubjectTrend(subject: 'Science', points: [60, 68], tests: 2, delta: 8),
      ],
    ),
  );

  const month = (year: 2026, month: 9);
  final summary = summariseMonth(
    [
      Attendance.fromJson(const {
        'id': '1',
        'date': '2026-09-01',
        'status': 'present',
        'batch': {'name': _long},
      }),
      Attendance.fromJson(const {'id': '2', 'date': '2026-09-02', 'status': 'late', 'late_minutes': 95}),
      Attendance.fromJson(const {'id': '3', 'date': '2026-09-03', 'status': 'absent'}),
    ],
    {'2026-09-10', '2026-09-11'},
  );
  _forEachSize(
    'attendance month calendar',
    () => AttendanceMonthCalendar(month: month, summary: summary, today: '2026-09-28', selected: '2026-09-02', onPick: (_) {}),
  );

  _forEachSize(
    'student search results',
    () => StudentSearchResultsView(
      groups: buildStudentSearchGroups(
        homework: [
          {'id': 'h1', 'title': 'Trigonometry identities and heights & distances worksheet — part two of three', 'due_date': '2026-10-01'},
        ],
        doubts: [
          {'id': 'd1', 'question': 'Why does the refractive index change with the wavelength of light in a prism?', 'subject': _long, 'status': 'answered'},
        ],
        quizzes: [
          for (var i = 0; i < 7; i++) {'id': 'q$i', 'title': 'Weekly revision quiz $i', 'batch_name': _long},
        ],
      ),
      onOpen: (_) {},
      onSeeAll: (_) {},
    ),
  );
}
