import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../engagement/rewards_admin_sheets.dart';
import '../engagement/rewards_data.dart';
import '../engagement/rewards_widgets.dart';

enum _Tab { requests, catalog, challenges, points }

/// Admin rewards store: redemption queue, catalog, weekly challenges, points leaderboard + manual adjustments.
class RewardsAdminScreen extends HookConsumerWidget {
  const RewardsAdminScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = useState(_Tab.requests);
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Rewards Store'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, 0),
            child: Segmented<_Tab>(
              value: tab.value,
              scrollable: true,
              options: const [
                SegmentOption(value: _Tab.requests, label: 'Requests'),
                SegmentOption(value: _Tab.catalog, label: 'Catalog'),
                SegmentOption(value: _Tab.challenges, label: 'Challenges'),
                SegmentOption(value: _Tab.points, label: 'Points'),
              ],
              onChanged: (v) => tab.value = v,
            ),
          ),
          Expanded(
            child: switch (tab.value) {
              _Tab.requests => const _RequestsTab(),
              _Tab.catalog => const _CatalogTab(),
              _Tab.challenges => const _ChallengesTab(),
              _Tab.points => const _PointsTab(),
            },
          ),
        ],
      ),
    );
  }
}

Widget _failed(AsyncData<Object?> d, String feature) => Padding(
  padding: const EdgeInsets.all(Spacing.lg),
  child: isMissingSchema(d.error) ? SetupNeededState(migration: engagementMigration, feature: feature, onRetry: d.refetch) : ErrorState(error: d.error, onRetry: d.refetch),
);

Future<List<({String id, String name})>> _batches() async {
  final rows = await supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(500);
  return [for (final r in rows) (id: '${r['id']}', name: '${r['name']}')];
}

// ------------------------------------------------------------------------------------------------ requests

class _RequestsTab extends HookConsumerWidget {
  const _RequestsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final open = useState(true);
    final busy = useState<String?>(null);
    final data = useAsyncData<List<Redemption>>(() async {
      var q = supabase
          .from('reward_redemptions')
          .select('id, student_id, item_name, cost_points, status, note, created_at, student:profiles!reward_redemptions_student_id_fkey(full_name)');
      q = open.value ? q.inFilter('status', ['requested', 'approved']) : q.inFilter('status', ['fulfilled', 'rejected', 'cancelled']);
      final rows = await q.order('created_at', ascending: open.value).limit(100);
      return [for (final r in rows) Redemption.fromJson(r)];
    }, keys: [open.value]);

    Future<void> decide(Redemption r, String action) async {
      String? note;
      if (action == 'reject') {
        note = await showAppSheet<String>(context, title: 'Decline ${r.itemName}', subtitle: '${r.cost} points go back to ${r.studentName ?? 'the student'}', builder: (_) => const ReasonSheet(action: 'Decline and refund'));
        if (note == null) return;
      }
      busy.value = r.id;
      try {
        await supabase.rpc('decide_redemption', params: {'p_id': r.id, 'p_action': action, 'p_note': note});
        toast.success(
          switch (action) { 'approve' => 'Approved', 'fulfil' => 'Marked as handed over', _ => 'Declined and refunded' },
          '${r.studentName ?? 'Student'} · ${r.itemName} (notified)',
        );
        await data.refresh();
      } catch (e) {
        toast.error('Could not update the request', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    final list = data.data;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, 0),
          child: Segmented<bool>(
            value: open.value,
            options: const [SegmentOption(value: true, label: 'Open'), SegmentOption(value: false, label: 'Closed')],
            onChanged: (v) => open.value = v,
          ),
        ),
        Expanded(
          child: data.error != null && list == null
              ? _failed(data, 'Rewards store')
              : list == null
              ? const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 4))
              : RefreshIndicator(
                  onRefresh: data.refresh,
                  child: list.isEmpty
                      ? ListView(padding: const EdgeInsets.all(Spacing.lg), children: [
                          EmptyState(
                            title: open.value ? 'No requests waiting' : 'No closed requests yet',
                            description: open.value ? 'When a student redeems a reward it shows up here.' : null,
                            icon: Icon(LucideIcons.inbox, size: 26, color: c.mutedForeground),
                          ),
                        ])
                      : ListView.builder(
                          padding: const EdgeInsets.all(Spacing.lg),
                          itemCount: list.length,
                          itemBuilder: (_, i) {
                            final r = list[i];
                            final isBusy = busy.value == r.id;
                            final idle = busy.value == null;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: Spacing.md),
                              child: AppCard(
                                padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
                                child: RedemptionTile(
                                  r: r,
                                  showStudent: true,
                                  trailing: !r.open
                                      ? null
                                      : Wrap(
                                          spacing: Spacing.sm,
                                          runSpacing: Spacing.sm,
                                          children: [
                                            if (r.status == 'requested')
                                              AppButton(title: 'Approve', size: ButtonSize.sm, loading: isBusy, onPressed: idle ? () => decide(r, 'approve') : null),
                                            AppButton(title: 'Handed over', size: ButtonSize.sm, variant: ButtonVariant.success, onPressed: idle ? () => decide(r, 'fulfil') : null),
                                            AppButton(title: 'Decline', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: idle ? () => decide(r, 'reject') : null),
                                          ],
                                        ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------------------------------------ catalog

class _CatalogTab extends HookConsumerWidget {
  const _CatalogTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final data = useAsyncData<List<RewardItem>>(() async {
      final rows = await supabase.from('reward_items').select().order('is_active', ascending: false).order('cost_points').limit(200);
      return [for (final r in rows) RewardItem.fromJson(r)];
    });

    Future<void> edit([RewardItem? item]) async {
      final saved = await showAppSheet<bool>(context, title: item == null ? 'New reward' : 'Edit reward', builder: (_) => RewardItemSheet(item: item));
      if (saved == true) await data.refresh();
    }

    Future<void> remove(RewardItem item) async {
      if (!await confirm(context, 'Delete "${item.name}"? Past requests keep their history. To only hide it from students, edit it and turn off "Show in the store".', title: 'Delete reward', confirmLabel: 'Delete', destructive: true)) return;
      try {
        await supabase.from('reward_items').delete().eq('id', item.id);
        toast.success('Reward deleted', item.name);
        await data.refresh();
      } catch (e) {
        toast.error('Could not delete', errorMessage(e));
      }
    }

    if (data.error != null && data.data == null) return _failed(data, 'Rewards store');
    final items = data.data;
    return AppScreen(
      onRefresh: data.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppButton(title: 'Add reward', icon: const Icon(LucideIcons.plus, size: 16, color: Colors.white), onPressed: () => edit()),
          if (items == null)
            const SkeletonList(count: 3)
          else if (items.isEmpty)
            EmptyState(title: 'The store is empty', description: 'Add rewards students can buy with their points, e.g. stationery, a free doubt session or a certificate.', icon: Icon(LucideIcons.gift, size: 26, color: c.mutedForeground))
          else
            for (final item in items)
              AppCard(
                padding: const EdgeInsets.all(Spacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    Opacity(opacity: item.isActive ? 1 : 0.55, child: RewardItemTile(item: item, balance: 0, readOnly: true)),
                    Wrap(
                      spacing: Spacing.sm,
                      runSpacing: Spacing.sm,
                      children: [
                        if (!item.isActive) const AppBadge(label: 'Hidden from students'),
                        AppButton(title: 'Edit', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => edit(item)),
                        AppButton(title: 'Delete', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => remove(item)),
                      ],
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ challenges

class _ChallengesTab extends HookConsumerWidget {
  const _ChallengesTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final data = useAsyncData<(List<WeeklyChallenge>, List<({String id, String name})>)>(() async {
      final res = await Future.wait<Object?>([
        supabase.from('weekly_challenges').select().order('is_active', ascending: false).order('created_at', ascending: false).limit(100),
        _batches(),
      ]);
      return ([for (final r in res[0] as List) WeeklyChallenge.fromJson(Map<String, dynamic>.from(r as Map))], res[1] as List<({String id, String name})>);
    });

    Future<void> edit([WeeklyChallenge? ch]) async {
      final saved = await showAppSheet<bool>(context, title: ch == null ? 'New weekly challenge' : 'Edit challenge', builder: (_) => ChallengeSheet(challenge: ch, batches: data.data?.$2 ?? const []));
      if (saved == true) await data.refresh();
    }

    Future<void> remove(WeeklyChallenge ch) async {
      if (!await confirm(context, 'Delete "${ch.title}"? Bonus points already given stay with the students.', title: 'Delete challenge', confirmLabel: 'Delete', destructive: true)) return;
      try {
        await supabase.from('weekly_challenges').delete().eq('id', ch.id);
        toast.success('Challenge deleted', ch.title);
        await data.refresh();
      } catch (e) {
        toast.error('Could not delete', errorMessage(e));
      }
    }

    if (data.error != null && data.data == null) return _failed(data, 'Weekly challenges');
    final d = data.data;
    final batchName = {for (final b in d?.$2 ?? const <({String id, String name})>[]) b.id: b.name};
    return AppScreen(
      onRefresh: data.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          const AppText('Challenges run every week (Monday to Sunday). Students who complete one get the bonus automatically, once per week.', variant: TextVariant.caption, tone: TextTone.muted),
          AppButton(title: 'New challenge', icon: const Icon(LucideIcons.plus, size: 16, color: Colors.white), onPressed: d == null ? null : () => edit()),
          if (d == null)
            const SkeletonList(count: 3)
          else if (d.$1.isEmpty)
            EmptyState(title: 'No challenges yet', description: 'Try "Submit every homework this week" for +20 points.', icon: Icon(LucideIcons.target, size: 26, color: c.mutedForeground))
          else
            for (final ch in d.$1)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.sm,
                  children: [
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: AppText(ch.title, variant: TextVariant.subheading, maxLines: 2)),
                        AppBadge(label: '+${ch.bonus}', tone: BadgeTone.warning),
                      ],
                    ),
                    AppText(
                      challengeKinds[ch.kind]?.replaceAll(' N ', ' ${ch.target} ').replaceAll('least N', 'least ${ch.target}') ?? ch.kind,
                      variant: TextVariant.caption,
                      tone: TextTone.muted,
                    ),
                    Wrap(
                      spacing: Spacing.sm,
                      runSpacing: Spacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AppBadge(label: ch.batchId == null ? 'Every student' : (batchName[ch.batchId] ?? 'One batch'), tone: BadgeTone.info),
                        AppBadge(label: ch.isActive ? 'Active' : 'Paused', tone: ch.isActive ? BadgeTone.success : BadgeTone.neutral),
                        AppButton(title: 'Edit', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => edit(ch)),
                        AppButton(title: 'Delete', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => remove(ch)),
                      ],
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ points

class _PointsTab extends HookConsumerWidget {
  const _PointsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final days = useState<int?>(30);
    final batch = useState('');
    final batches = useAsyncData<List<({String id, String name})>>(_batches);
    final data = useAsyncData<List<Map<String, dynamic>>>(() async {
      final rows = await supabase.rpc('points_leaderboard', params: {'p_batch': batch.value.isEmpty ? null : batch.value, 'p_days': days.value, 'p_limit': 100});
      return [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
    }, keys: [days.value, batch.value]);

    Future<void> adjust([Map<String, dynamic>? row]) async {
      final res = await showAppSheet<Object?>(
        context,
        title: 'Adjust points',
        subtitle: 'Every adjustment is saved with your name and reason',
        builder: (_) => AdjustPointsSheet(studentId: row?['student_id'] as String?, studentName: row?['full_name'] as String?),
      );
      if (res != null) await data.refresh();
    }

    if (data.error != null && data.data == null) return _failed(data, 'Points leaderboard');
    final rows = data.data;
    return AppScreen(
      onRefresh: data.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppButton(title: 'Adjust a student\'s points', variant: ButtonVariant.outline, icon: Icon(LucideIcons.slidersHorizontal, size: 16, color: c.foreground), onPressed: () => adjust()),
          Segmented<int?>(
            value: days.value,
            options: const [SegmentOption(value: 7, label: '7 days'), SegmentOption(value: 30, label: '30 days'), SegmentOption(value: null, label: 'All time')],
            onChanged: (v) => days.value = v,
          ),
          AppSelect<String>(
            label: 'Batch',
            value: batch.value,
            searchable: (batches.data?.length ?? 0) > 8,
            options: [const SelectOption(value: '', label: 'All students'), for (final b in batches.data ?? const <({String id, String name})>[]) SelectOption(value: b.id, label: b.name)],
            onChanged: (v) => batch.value = v,
          ),
          if (rows == null)
            const SkeletonList(count: 5)
          else if (rows.isEmpty)
            EmptyState(title: 'No points earned yet', description: 'Points start flowing in as attendance, homework and quizzes are recorded.', icon: Icon(LucideIcons.trophy, size: 26, color: c.mutedForeground))
          else
            AppCard(
              padded: false,
              child: Column(
                children: [
                  for (final r in rows)
                    ListRow(
                      onTap: () => adjust(r),
                      left: AppText('#${r['rank']}', variant: TextVariant.label, fontWeight: FontWeight.w800, color: (r['rank'] as num? ?? 9) <= 3 ? const Color(0xffc9a227) : c.mutedForeground),
                      title: '${r['full_name']}',
                      subtitle: 'Balance ${formatIndianNumber((r['balance'] as num?) ?? 0)} · 🔥 ${r['current_streak'] ?? 0} day streak',
                      right: AppText(formatIndianNumber((r['points'] as num?) ?? 0), variant: TextVariant.subheading, fontWeight: FontWeight.w800, color: c.success),
                    ),
                ],
              ),
            ),
          if (rows != null && rows.isNotEmpty) const AppText('Points earned in the period (spending not counted). Tap a student to add or remove points.', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}
