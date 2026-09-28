// The shared UI kit on every device class (see support/core_harness.dart): long names, 1.6x bold text, RTL,
// both themes, from 320 dp to a landscape tablet. Any RenderFlex overflow or layout error fails the test.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:svr_tuition/core/retry.dart';
import 'package:svr_tuition/hooks/use_paged_query.dart';
import 'package:svr_tuition/lib/confirm.dart';
import 'package:svr_tuition/lib/device_profile.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/ui.dart';

import 'support/core_harness.dart';

const _longName = 'Venkatasubramaniam Krishnamoorthy Iyengar';
const _longBatch = 'Grade 10 Mathematics Evening Batch (Coordinate Geometry revision)';

PagedData<Object?> _paged({bool hasMore = true, bool loadingMore = false, Object? moreError}) => PagedData<Object?>(
      items: const [1, 2, 3],
      loading: false,
      refreshing: false,
      loadingMore: loadingMore,
      hasMore: hasMore,
      error: null,
      moreError: moreError,
      fromCache: false,
      loadMore: () async {},
      refresh: () async {},
      refetch: () async {},
      update: (_) {},
    );

/// Every kit widget a screen composes, fed the longest realistic content.
Widget _kitchenSink() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        const SectionHeader(title: 'Attendance for $_longBatch', subtitle: 'Marked by $_longName', right: AppBadge(label: 'Awaiting approval', tone: BadgeTone.warning)),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(title: _longBatch, subtitle: _longName, right: AppIconButton(label: 'More options', onPressed: () {}, icon: const Icon(LucideIcons.ellipsisVertical, size: 18))),
              const KeyValue(label: 'Student', value: _longName),
              const KeyValue(label: 'Amount paid this academic year', value: '₹12,34,567.00'),
              const KeyValue(label: 'Status', value: AppBadge(label: 'Payment verification pending', tone: BadgeTone.info)),
              const AppDivider(),
              RowLine(children: [const Avatar(name: _longName, size: 40), Expanded(child: AppText(_longName, maxLines: 1)), const AppBadge(label: 'Tutor')]),
            ],
          ),
        ),
        StatGrid(children: [
          StatTile(label: 'Students enrolled this term', value: '1,28,450', sub: '+12 this week', icon: const Icon(LucideIcons.users, size: 20), onTap: () {}),
          const StatTile(label: 'Collected', value: '₹99,99,999', icon: Icon(LucideIcons.indianRupee, size: 20)),
          const StatTile(label: 'Attendance', value: '96.5%'),
          const StatTile(label: 'Pending approvals', value: 1234),
          const StatTile(label: 'Homework', value: 7),
        ]),
        ListRow(
          title: _longBatch,
          subtitle: 'Mon, Wed, Fri · 06:00 PM – 08:00 PM · $_longName',
          left: const Icon(LucideIcons.bookOpen, size: 20),
          right: const AppBadge(label: 'Overdue', tone: BadgeTone.destructive),
          badge: const AppBadge(label: 'Submitted late by 3 days', tone: BadgeTone.warning),
          onTap: () {},
        ),
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            for (final l in const ['All', 'Pending review', 'Submitted', 'Awaiting tutor approval']) AppChip(label: l, selected: l == 'All', onTap: () {}),
            AppChip(label: 'Outline', selected: false, outline: true, icon: LucideIcons.funnel, onTap: () {}),
          ],
        ),
        Segmented<int>(value: 1, onChanged: (_) {}, options: const [SegmentOption(value: 0, label: 'Upcoming', count: 128), SegmentOption(value: 1, label: 'Completed', count: 12), SegmentOption(value: 2, label: 'Cancelled')]),
        Segmented<int>(value: 0, scrollable: true, onChanged: (_) {}, options: [for (var i = 0; i < 8; i++) SegmentOption(value: i, label: 'Grade ${i + 5} Evening')]),
        const AppInput(label: 'Father / guardian full name as on the fee receipt', required: true, placeholder: 'Enter the full name', error: 'Name must be at least 3 characters and contain only letters', left: Icon(LucideIcons.user, size: 18)),
        const AppInput(label: 'Password', obscure: true, value: 'secret', hint: 'At least 6 characters'),
        const AppInput(label: 'Reason', multiline: true, value: 'Family function out of town.\nWill be back on Monday.'),
        AppSelect<String>(label: 'Batch', value: 'a', onChanged: (_) {}, options: const [SelectOption(value: 'a', label: _longBatch, description: _longName)], error: 'Pick the batch this payment belongs to'),
        DateField(label: 'Date of birth', value: '2011-08-29', onChanged: (_) {}, required: true),
        DateField(label: 'Class starts at', value: '18:30', mode: DateFieldMode.time, onChanged: (_) {}),
        for (final v in ButtonVariant.values) AppButton(title: 'Send fee reminders to all parents now', variant: v, onPressed: () {}, icon: const Icon(LucideIcons.sendHorizontal, size: 16), fullWidth: true),
        Row(
          spacing: Spacing.md,
          children: [
            Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () {})),
            Expanded(child: AppButton(title: 'Approve', onPressed: () {}, loading: true)),
            Expanded(child: AppButton(title: 'Reject', variant: ButtonVariant.destructive, onPressed: null)),
          ],
        ),
        Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [for (final s in ButtonSize.values) AppButton(title: 'Download receipt', size: s, onPressed: () {})]),
        const EmptyState(title: 'No homework has been assigned to this batch yet', description: 'New homework from your tutors will appear here as soon as it is posted.', actionLabel: 'Refresh', action: _noop),
        ErrorState(error: ApiError(500, 'The server is having trouble (500). Please try again in a moment.'), onRetry: () {}),
        ErrorState(error: const FormatException('Unexpected character at 1'), title: 'Could not load $_longBatch', onRetry: () {}),
        const SkeletonCard(),
        const SkeletonList(count: 2),
        const SkeletonAttendance(),
        const SkeletonPayments(),
        PagedFooter(data: _paged(moreError: ApiError.rateLimited(const Duration(seconds: 12))), auto: false),
        PagedFooter(data: _paged(), auto: false),
        ShowMore(remaining: 1280, pageSize: 40, onTap: () {}),
      ],
    );

void _noop() {}

void main() {
  setUpAll(loadRoboto);

  for (final d in kDevices) {
    testWidgets('kit widgets lay out without overflow: $d', (tester) async {
      await pumpOn(tester, d, _kitchenSink());
      // Entrance animations run (or are skipped on lite / reduce motion) and must end.
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(StatTile), findsNWidgets(5));
      expect(find.text('Too many requests. Try again in 12 s.'), findsOneWidget);
      // Programming errors never reach the user as text.
      expect(find.textContaining('Unexpected character'), findsNothing);
    });

    testWidgets('AppScreen pads for the system insets and caps line length: $d', (tester) async {
      await pumpOn(tester, d, AppScreen(onRefresh: () async {}, child: const SizedBox(height: 2000, child: Placeholder())), scroll: false);
      final content = tester.getRect(find.byType(Placeholder));
      expect(content.left, greaterThanOrEqualTo(d.insets.left), reason: 'clear of a side cutout');
      expect(content.right, lessThanOrEqualTo(d.size.width - d.insets.right));
      expect(content.width, lessThanOrEqualTo(760));
      await tester.drag(find.byType(AppScreen), const Offset(0, -5000));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(Placeholder)).bottom, lessThanOrEqualTo(d.size.height - d.insets.bottom), reason: 'the last row scrolls clear of the gesture / button bar');
    });

    testWidgets('sheet, select sheet and dialogs fit, with the keyboard up too: $d', (tester) async {
      late BuildContext ctx;
      await pumpOn(tester, d, Builder(builder: (c) {
        ctx = c;
        return const SizedBox.shrink();
      }));

      showAppSheet<void>(
        ctx,
        title: 'Record payment for $_longName',
        subtitle: _longBatch,
        footer: Row(spacing: Spacing.md, children: [Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () {})), Expanded(child: AppButton(title: 'Save payment', onPressed: () {}))]),
        builder: (_) => Column(spacing: Spacing.md, children: [for (var i = 0; i < 8; i++) AppInput(label: 'Field $i', value: 'value $i')]),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Close'), findsOneWidget);
      expect(tester.getRect(find.text('Save payment')).bottom, lessThanOrEqualTo(d.size.height - d.insets.bottom), reason: 'footer clears the gesture / button bar');
      expectNotTruncated(tester, 'Save payment');
      expect(tester.getSize(find.byType(AppInput).first).width, lessThanOrEqualTo(640), reason: 'sheets cap their width on tablets');
      // Keyboard: taller than the sheet's share of a short window. The sheet shrinks and scrolls, never throws.
      tester.view.viewInsets = FakeViewPadding(bottom: d.size.height * 0.62);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Save payment')).bottom, lessThanOrEqualTo(d.size.height * 0.38 + 1), reason: 'footer stays above the keyboard');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      Navigator.of(ctx).pop();
      await tester.pumpAndSettle();

      bool? pickedValue;
      showConfirmDialog(ctx, title: 'Delete this payment record?', message: 'This removes the receipt for $_longName from $_longBatch. It cannot be undone.', confirmLabel: 'Delete', destructive: true).then((v) => pickedValue = v);
      await tester.pumpAndSettle();
      expectNotTruncated(tester, 'Delete');
      expectNotTruncated(tester, 'Cancel');
      expect(tester.getSize(find.byType(ConfirmDialog)).width, lessThanOrEqualTo(d.size.width));
      // A window shorter than the dialog (split screen): the buttons are reached by scrolling.
      await tester.ensureVisible(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(pickedValue, isTrue);

      bool? okValue;
      confirm(ctx, 'Discard "Attendance · $_longBatch"? This change will not be saved.', title: 'Discard queued change', confirmLabel: 'Discard', destructive: true).then((v) => okValue = v);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(okValue, isFalse);
    });
  }

  testWidgets('lite budget: kit paints no shadow and animates nothing at rest', (tester) async {
    const d = Device('small old phone', Size(320, 568), scale: 1.6, level: PerfLevel.lite);
    await pumpOn(tester, d, _kitchenSink());
    await tester.pump(const Duration(milliseconds: 600));
    final root = find.byType(SingleChildScrollView).first;
    expect(decorationsUnder(root).where((b) => b.boxShadow != null && b.boxShadow!.isNotEmpty), isEmpty);
    expect(find.descendant(of: root, matching: find.byType(BackdropFilter)), findsNothing);
    expect(tester.widgetList<Opacity>(find.descendant(of: root, matching: find.byType(Opacity))).where((o) => o.opacity < 1 && o.opacity != 0.55), isEmpty, reason: 'only disabled buttons are dimmed');
    expect(tester.widgetList<FadeTransition>(find.descendant(of: root, matching: find.byType(FadeTransition))).where((f) => f.opacity.value < 1), isEmpty);
  });

  testWidgets('lite budget: an entrance slides, it does not fade (no opacity layer per card)', (tester) async {
    const d = Device('small old phone', Size(320, 568), level: PerfLevel.lite);
    await pumpOn(tester, d, const Reveal(child: Text('row')));
    Finder inReveal(Type t) => find.descendant(of: find.byType(Reveal), matching: find.byType(t));
    expect(inReveal(Opacity), findsNothing);
    expect(inReveal(Transform), findsWidgets);
    await tester.pumpAndSettle();
    expect(inReveal(Transform), findsNothing, reason: 'no wrapper left at rest');
  });

  testWidgets('reduce motion: loading, skeletons and entrances hold no running ticker', (tester) async {
    const d = Device('budget phone', Size(360, 780), level: PerfLevel.ultra, reduceMotion: true);
    await pumpOn(tester, d, Column(children: [const SkeletonList(count: 2), const Reveal(child: Text('row')), Pulse(child: const Text('live')), const EmptyState(title: 'Nothing here yet')]));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(find.text('row'), findsOneWidget);
  });

  testWidgets('a slow load says so after a while, and stops saying so when data arrives', (tester) async {
    const d = Device('budget phone', Size(360, 780), reduceMotion: true);
    await pumpOn(tester, d, const LoadingState());
    expect(find.text(LoadingState.slowHint), findsNothing);
    await tester.pump(const Duration(seconds: 9));
    expect(find.text(LoadingState.slowHint), findsOneWidget);
    await pumpOn(tester, d, const Text('data'));
    expect(find.text(LoadingState.slowHint), findsNothing);
  });

  group('touch targets', () {
    testWidgets('buttons, icon buttons, chips, segments and fields are at least 40 dp tall, primary ones 48', (tester) async {
      const d = Device('budget phone', Size(360, 780));
      await pumpOn(
        tester,
        d,
        Column(spacing: 8, children: [
          AppButton(key: const ValueKey('md'), title: 'Save', onPressed: () {}),
          AppButton(key: const ValueKey('sm'), title: 'Save', size: ButtonSize.sm, onPressed: () {}),
          AppIconButton(key: const ValueKey('icon'), label: 'Close', onPressed: () {}, icon: const Icon(LucideIcons.x)),
          AppChip(key: const ValueKey('chip'), label: 'All', selected: true, onTap: () {}),
          const AppInput(key: ValueKey('input'), placeholder: 'Name'),
          AppSelect<int>(key: const ValueKey('select'), value: null, options: const [], onChanged: (_) {}),
          ListRow(key: const ValueKey('row'), title: 'Row', onTap: () {}),
        ]),
      );
      double h(String key) => tester.getSize(find.byKey(ValueKey(key))).height;
      expect(h('md'), greaterThanOrEqualTo(kTouchTarget));
      expect(h('icon'), greaterThanOrEqualTo(kTouchTarget));
      expect(h('input'), greaterThanOrEqualTo(kTouchTarget));
      expect(h('select'), greaterThanOrEqualTo(kTouchTarget));
      expect(h('row'), greaterThanOrEqualTo(kTouchTarget));
      expect(h('sm'), greaterThanOrEqualTo(40));
      expect(h('chip'), greaterThanOrEqualTo(40));
    });

    testWidgets('every kit button is its own screen-reader node with a label', (tester) async {
      final handle = tester.ensureSemantics();
      const d = Device('budget phone', Size(360, 780));
      await pumpOn(
        tester,
        d,
        AppCard(
          child: Row(children: [
            const Expanded(child: AppText('Uploading homework.pdf')),
            AppIconButton(label: 'Cancel upload', onPressed: () {}, icon: const Icon(LucideIcons.x)),
            AppButton(title: 'Retry', size: ButtonSize.sm, onPressed: () {}),
          ]),
        ),
      );
      expect(tester.getSemantics(find.bySemanticsLabel('Cancel upload')), matchesSemantics(label: 'Cancel upload', tooltip: 'Cancel upload', isButton: true, hasTapAction: true, hasFocusAction: true, isFocusable: true, hasEnabledState: true, isEnabled: true));
      expect(find.bySemanticsLabel('Retry'), findsOneWidget);
      expect(find.bySemanticsLabel('Uploading homework.pdf'), findsOneWidget, reason: 'the text is not swallowed into a button');
      handle.dispose();
    });
  });
}
