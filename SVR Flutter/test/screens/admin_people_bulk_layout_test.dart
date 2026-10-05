// Admin people lists (students / tutors / parents): rows in normal and selection mode and the sticky bulk
// action bar must not overflow on a 320×568 phone at 1.6× text, phone landscape (280 dp body) or tablets.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/screens/admin/components/user_manager.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(780, 360), 1.0), (Size(640, 360), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

final _student = Profile(
  id: 's1',
  email: 'priya.raghunathan.longname@example.com',
  fullName: 'Priya Raghunathan Venkatasubramanian',
  role: UserRole.student,
  isActive: false,
  phone: '+919876543210',
  createdAt: '2024-11-05T00:00:00Z',
);

final List<SelectionAction> _actions = [
  (id: 'activate', label: 'Activate', icon: LucideIcons.userCheck, destructive: false, onPressed: () {}),
  (id: 'deactivate', label: 'Deactivate', icon: LucideIcons.userX, destructive: true, onPressed: () {}),
  (id: 'export', label: 'Export CSV', icon: LucideIcons.download, destructive: false, onPressed: () {}),
  (id: 'remind', label: 'Send fee reminder', icon: LucideIcons.bellRing, destructive: false, onPressed: () {}),
  (id: 'move', label: 'Move to batch', icon: LucideIcons.arrowRightLeft, destructive: false, onPressed: () {}),
];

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

void _forEachSize(String name, Widget Function() build, {bool scroll = true, List<(Size, double)> sizes = _sizes}) {
  for (final (size, scale) in sizes) {
    testWidgets('$name fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
            home: Scaffold(body: scroll ? SingleChildScrollView(child: build()) : Column(children: [const Spacer(), build()])),
          ),
        ),
      );
      await tester.pump();
      final e = tester.takeException();
      expect(e, isNull, reason: '${size.width}×${size.height} @${scale}x\n${e is FlutterError ? e.diagnostics.map((d) => d.toStringDeep()).join() : e}');
    });
  }
}

UserRow _row({bool selecting = false, bool selected = false}) => UserRow(
      user: _student,
      role: UserRole.student,
      isLast: false,
      toggling: false,
      selecting: selecting,
      selected: selected,
      onSelect: () {},
      onLongPress: () {},
      onEdit: () {},
      onReset: () {},
      onToggle: () {},
      onDelete: () {},
    );

void main() {
  setUpAll(_loadRoboto);

  _forEachSize('people row', _row);
  _forEachSize('people row (selected)', () => _row(selecting: true, selected: true));
  // Two columns only render at width >= 900 (the shell's landscape rail can take ~80 dp of that).
  _forEachSize(
    'people row pair (wide 2-column)',
    () => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: _row()), Expanded(child: _row(selecting: true))]),
    sizes: const [(Size(820, 600), 1.6), (Size(1280, 800), 1.0)],
  );
  _forEachSize(
    'bulk selection bar',
    () => UserSelectionBar(count: 1234, allSelected: false, onToggleAll: () {}, onClose: () {}, actions: _actions, busy: 'remind'),
    scroll: false,
  );
  _forEachSize('bulk selection bar (all selected)', () => UserSelectionBar(count: 3, allSelected: true, onToggleAll: () {}, onClose: () {}, actions: _actions.take(3).toList()), scroll: false);
}
