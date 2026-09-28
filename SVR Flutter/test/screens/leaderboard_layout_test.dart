// Layout robustness for the leaderboard podium / rows and the badge chips at the sizes that break real phones
// (same harness as student_layout_test.dart). Pure widgets only, no network.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/components/badges/badge_chips.dart';
import 'package:svr_tuition/lib/badges.dart';
import 'package:svr_tuition/lib/leaderboard.dart';
import 'package:svr_tuition/screens/shared/leaderboard_screen.dart';
import 'package:svr_tuition/ui/ui.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

const _longName = 'Venkata Subramanyam Lakshminarayanan Raghavendra';
const _longBatch = 'Class 12 CBSE Physics, Chemistry & Mathematics — Evening Batch B';

LeaderboardEntry _e(int rank, String name, double avg, {int n = 12}) => LeaderboardEntry(rank: rank, studentId: 's$rank$name', name: name, avgPercent: avg, attempts: n);

final _top = [_e(1, _longName, 100), _e(2, 'Asha K.', 97.5, n: 1), _e(3, 'Mohammed Irfan Siddiqui', 88.8)];

const _allBadges = [
  EarnedBadge(BadgeKind.batchTopper, '#1 in tests · $_longBatch'),
  EarnedBadge(BadgeKind.top3, '#3 in tests'),
  EarnedBadge(BadgeKind.quizChampion, '#1 in quizzes · $_longBatch'),
  EarnedBadge(BadgeKind.perfectScore, '100% in a quiz'),
  EarnedBadge(BadgeKind.mostImproved, '+22.5 pts in tests'),
  EarnedBadge(BadgeKind.attendanceStar, '24/24 classes this month'),
  EarnedBadge(BadgeKind.homeworkStreak, '31 on time in a row'),
];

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
  await tester.pump(const Duration(seconds: 1));
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void _forEachSize(String name, Widget Function() build) {
  for (final (size, scale) in _sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) => _pumpAt(tester, size, scale, build()));
  }
}

/// The test font renders every glyph 1 em wide; load the SDK's Roboto so widths match the device.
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
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadRoboto();
  });

  _forEachSize('podium (3, focus on 1st)', () => AppCard(child: LeaderboardPodium(top: _top, kind: BoardKind.tests, focusId: _top.first.studentId, youLabel: 'Your child')));
  _forEachSize('podium (1)', () => AppCard(child: LeaderboardPodium(top: [_top.first], kind: BoardKind.quizzes)));
  _forEachSize(
    'rows (rank 20, highlighted)',
    () => Column(spacing: 8, children: [
      LeaderboardRow(entry: _e(20, _longName, 45.6, n: 120), kind: BoardKind.quizzes, highlighted: true, youLabel: 'Your child'),
      LeaderboardRow(entry: _e(4, 'Asha K.', 100, n: 1), kind: BoardKind.tests),
    ]),
  );
  _forEachSize('badge chips (all kinds)', () => const BadgeChips(badges: _allBadges));

  testWidgets('podium order is 2nd · 1st · 3rd with the rank on each pedestal', (tester) async {
    await _pumpAt(tester, const Size(360, 780), 1, LeaderboardPodium(top: _top, kind: BoardKind.tests));
    final x = [for (final r in ['1', '2', '3']) tester.getCenter(find.text(r)).dx];
    expect(x[1] < x[0] && x[0] < x[2], isTrue);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('1 test'), findsOneWidget);
    expect(find.text('97.5%'), findsOneWidget);
  });
}
