// Streaks & rewards, admin store rows, marketing link card and the student picker at phone (1.6x text), landscape
// and tablet sizes. Any RenderFlex overflow surfaces as a FlutterError and fails the test.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/screens/engagement/link_qr_card.dart';
import 'package:svr_tuition/screens/engagement/rewards_data.dart';
import 'package:svr_tuition/screens/engagement/rewards_widgets.dart';
import 'package:svr_tuition/screens/engagement/student_picker.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/ui.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(800, 1280), 1.0)];

final _overview = RewardsOverview.fromJson({
  'balance': 123456,
  'lifetime_earned': 999999,
  'week_earned': 4321,
  'current_streak': 128,
  'longest_streak': 365,
  'freeze_tokens': 0,
  'pending_redemptions': 12,
  'today': '2026-10-06',
  'last_active_date': '2026-10-05',
  'days': [
    for (var d = 1; d <= 5; d++) {'day': '2026-10-0$d', 'frozen': d == 3},
  ],
});

const _challenges = [
  ChallengeProgress(id: '1', title: 'Homework hero: submit every single homework due this week before Sunday night', kind: 'homework_all', description: 'Every homework due Monday to Sunday, on time, including the extra worksheets.', target: 6, progress: 4, bonus: 1000, completed: false, awarded: false),
  ChallengeProgress(id: '2', title: 'Attend 3 classes', kind: 'attendance_all', target: 3, progress: 3, bonus: 10, completed: true, awarded: true),
  ChallengeProgress(id: '3', title: 'Homework', kind: 'homework_all', target: 0, progress: 0, bonus: 20, completed: false, awarded: false),
];

const _item = RewardItem(id: 'i', name: 'Premium geometry box with compass, protractor and a very long name', description: 'Collect it from the front desk any weekday between 4 and 7 pm.', cost: 99999, stock: 0);
const _cheap = RewardItem(id: 'j', name: 'Pen', cost: 10, stock: 5);

final _redemption = Redemption.fromJson({
  'id': 'r',
  'student_id': 's',
  'item_name': 'Premium geometry box with compass and protractor',
  'cost_points': 99999,
  'status': 'approved',
  'note': 'Please collect it from the office before the end of the month.',
  'created_at': '2026-10-01T10:00:00Z',
  'student': {'full_name': 'Subramanian Venkatakrishnan Ramaswamy Iyer'},
});

const _ledger = LedgerEntry(id: 'l', reason: 'challenge', createdAt: '2026-10-06T08:00:00Z', points: -100000, note: 'Challenge: Homework hero submit every single homework due this week before Sunday night');

const _pick = StudentPick(id: 's', name: 'Subramanian Venkatakrishnan Ramaswamy Iyer', batchNames: ['Class 10 Maths Evening Batch', 'Class 10 Science Weekend'], batchIds: ['b1', 'b2']);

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

Future<void> _pump(WidgetTester tester, Size size, double scale, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(Spacing.lg), child: child)),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void _noOverflow(WidgetTester tester, Size size, double scale) {
  final e = tester.takeException();
  final detail = e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : '$e';
  expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n$detail');
}

void main() {
  setUpAll(_loadRoboto);

  for (final (size, scale) in _sizes) {
    final tag = '${size.width.toInt()}×${size.height.toInt()} @${scale}x';

    testWidgets('student rewards overview fits $tag', (tester) async {
      await _pump(
        tester,
        size,
        scale,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            StreakHero(o: _overview, childName: 'Subramanian'),
            PointsSummary(o: _overview),
            ActivityCalendar(o: _overview),
            const ChallengesCard(challenges: _challenges),
            ReferralCard(code: 'AB12CD', uses: 12, onCopy: () {}, onShare: () {}, forParent: true),
            const HowToEarnCard(),
          ],
        ),
      );
      _noOverflow(tester, size, scale);
      expect(find.text('128 days'), findsOneWidget);
    });

    testWidgets('store, history and admin rows fit $tag', (tester) async {
      await _pump(
        tester,
        size,
        scale,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            const RewardItemTile(item: _item, balance: 5),
            RewardItemTile(item: _cheap, balance: 50, onRedeem: () {}),
            const RewardItemTile(item: _cheap, balance: 0, readOnly: true),
            RedemptionTile(
              r: _redemption,
              showStudent: true,
              trailing: Wrap(spacing: 8, runSpacing: 8, children: [
                AppButton(title: 'Approve', size: ButtonSize.sm, onPressed: () {}),
                AppButton(title: 'Handed over', size: ButtonSize.sm, onPressed: () {}),
                AppButton(title: 'Decline', size: ButtonSize.sm, onPressed: () {}),
              ]),
            ),
            const LedgerTile(e: _ledger),
          ],
        ),
      );
      _noOverflow(tester, size, scale);
      expect(find.text('Redeem'), findsOneWidget);
    });

    testWidgets('marketing link card and student picker fit $tag', (tester) async {
      final search = TextEditingController();
      addTearDown(search.dispose);
      await _pump(
        tester,
        size,
        scale,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            const LinkQrCard(title: 'Toppers page', subtitle: 'Public page of your best students (only families who agreed).', url: 'https://svr-tuition.vercel.app/toppers', shareMessage: 'x'),
            StudentFilterBar(
              search: search,
              batchId: '',
              batches: const [(id: 'b1', name: 'Class 10 Maths Evening Batch')],
              onBatch: (_) {},
              visible: 1234,
              selected: 1234,
              allVisibleSelected: false,
              onToggleAll: () {},
            ),
            StudentPickRow(s: _pick, selected: true, onTap: () {}),
          ],
        ),
      );
      _noOverflow(tester, size, scale);
    });
  }
}
