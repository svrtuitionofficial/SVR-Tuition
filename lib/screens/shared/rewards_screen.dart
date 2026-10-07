import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/haptics.dart';
import '../../lib/share.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../engagement/rewards_data.dart';
import '../engagement/rewards_widgets.dart';
import '../parent/components/student_selector.dart';
import '../parent/hooks/use_linked_students.dart';

/// Streaks & Rewards. Student (/student/rewards): own streak, points, challenges, store and history.
/// Parent (/parent/rewards): the selected child's view, read-only, plus "Send a cheer".
class RewardsScreen extends HookConsumerWidget {
  const RewardsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(roleProvider);
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Streaks & Rewards'),
      body: role == UserRole.parent ? const _ParentRewards() : const _StudentRewards(),
    );
  }
}

class _StudentRewards extends HookConsumerWidget {
  const _StudentRewards();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(userIdProvider);
    if (uid == null) return const LoadingState();
    return RewardsBody(studentId: uid, readOnly: false);
  }
}

class _ParentRewards extends HookConsumerWidget {
  const _ParentRewards();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ls = useLinkedStudents(ref);
    if (ls.loading && ls.students.isEmpty) return const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 3));
    if (ls.error != null && ls.students.isEmpty) return ErrorState(error: ls.error, onRetry: ls.refetch);
    if (ls.selectedId == null) {
      return Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: EmptyState(title: 'No students linked', description: 'Ask the admin to link your child to your account.', icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground)),
      );
    }
    final name = (ls.selected?.fullName ?? '').trim().split(RegExp(r'\s+')).first;
    return RewardsBody(
      key: ValueKey(ls.selectedId),
      studentId: ls.selectedId!,
      readOnly: true,
      childName: name.isEmpty ? 'Your child' : name,
      header: StudentSelector(students: ls.students, value: ls.selectedId, onChange: ls.select),
    );
  }
}

enum _Tab { overview, store, history }

/// The whole rewards view for one student. [readOnly] (parent): no redeem / cancel, adds "Send a cheer".
class RewardsBody extends HookConsumerWidget {
  final String studentId;
  final bool readOnly;
  final String? childName;
  final Widget? header;
  const RewardsBody({super.key, required this.studentId, required this.readOnly, this.childName, this.header});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final tab = useState(_Tab.overview);
    final busyId = useState<String?>(null);
    final data = useAsyncData<RewardsBundle>(() => loadRewards(studentId, self: !readOnly), cacheKey: null, keys: [studentId]);
    final referral = useAsyncData<Map<String, dynamic>?>(() async {
      final r = await supabase.rpc('my_referral_code');
      return r is Map ? Map<String, dynamic>.from(r) : null;
    }, keys: const []);

    if (data.error != null && data.data == null) {
      return Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: Column(children: [
          ?header,
          isMissingSchema(data.error)
              ? SetupNeededState(migration: engagementMigration, feature: 'Streaks & Rewards', onRetry: data.refetch)
              : ErrorState(error: data.error, onRetry: data.refetch),
        ]),
      );
    }
    final b = data.data;
    if (b == null) return const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 4, lines: 3));

    Future<void> redeem(RewardItem item) async {
      if (!await confirm(context, 'Spend ${formatIndianNumber(item.cost)} points on "${item.name}"? The admin will approve it and hand it over at the centre.', title: 'Redeem reward', confirmLabel: 'Redeem')) return;
      busyId.value = item.id;
      try {
        final res = await supabase.rpc('redeem_reward', params: {'p_item': item.id});
        haptics.successPattern();
        final left = res is Map ? res['balance'] : null;
        toast.success('Requested ${item.name}', left == null ? 'The admin will approve it soon.' : '$left points left. The admin will approve it soon.');
        await data.refresh();
      } catch (e) {
        haptics.errorPattern();
        toast.error('Could not redeem', errorMessage(e));
      } finally {
        if (context.mounted) busyId.value = null;
      }
    }

    Future<void> cancel(Redemption r) async {
      if (!await confirm(context, 'Cancel your request for "${r.itemName}"? ${r.cost} points will come back.', title: 'Cancel request', confirmLabel: 'Cancel request', cancelLabel: 'Keep', destructive: true)) return;
      busyId.value = r.id;
      try {
        await supabase.rpc('decide_redemption', params: {'p_id': r.id, 'p_action': 'cancel'});
        toast.success('Request cancelled', '${r.cost} points returned');
        await data.refresh();
      } catch (e) {
        toast.error('Could not cancel', errorMessage(e));
      } finally {
        if (context.mounted) busyId.value = null;
      }
    }

    Future<void> cheer() async {
      final msg = await showAppSheet<String>(context, title: 'Send a cheer', subtitle: '${childName ?? 'Your child'} sees it in their notifications', builder: (_) => const _CheerSheet());
      if (msg == null || !context.mounted) return;
      try {
        await supabase.rpc('send_encouragement', params: {'p_student': studentId, 'p_message': msg});
        toast.success('Cheer sent', '${childName ?? 'Your child'} will see it in the app');
      } catch (e) {
        toast.error('Could not send', errorMessage(e));
      }
    }

    final code = referral.data?['code'] as String?;
    final o = b.overview;
    final tabs = [
      const SegmentOption(value: _Tab.overview, label: 'Overview'),
      SegmentOption(value: _Tab.store, label: readOnly ? 'Rewards' : 'Store'),
      const SegmentOption(value: _Tab.history, label: 'History'),
    ];

    final List<Widget> body = switch (tab.value) {
      _Tab.overview => [
        Reveal(delay: 40, child: StreakHero(o: o, childName: childName)),
        if (readOnly)
          Reveal(delay: 80, child: AppButton(title: 'Send ${childName ?? 'them'} a cheer', variant: ButtonVariant.outline, fullWidth: true, onPressed: cheer, icon: Icon(LucideIcons.heart, size: 16, color: c.destructive))),
        Reveal(delay: 90, child: PointsSummary(o: o)),
        Reveal(delay: 130, child: ActivityCalendar(o: o)),
        Reveal(delay: 170, child: ChallengesCard(challenges: b.challenges)),
        Reveal(
          delay: 210,
          child: ReferralCard(
            forParent: readOnly,
            code: code,
            uses: (referral.data?['uses'] as num?)?.toInt() ?? 0,
            loading: referral.loading && referral.data == null,
            onCopy: code == null
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    toast.success('Code copied', code);
                  },
            onShare: code == null ? null : () => shareText(referralShareMessage(code), 'Join SVR Tuition'),
          ),
        ),
        const Reveal(delay: 250, child: HowToEarnCard()),
      ],
      _Tab.store => [
        if (!readOnly)
          Reveal(
            delay: 40,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
              decoration: BoxDecoration(
                color: c.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: c.primary.withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  const Icon(LucideIcons.coins, size: 18, color: Color(0xffc9a227)),
                  const SizedBox(width: Spacing.sm),
                  Text('Points Balance: ', style: TextStyle(fontSize: 13, color: c.mutedForeground, fontWeight: FontWeight.w600)),
                  Text('${formatIndianNumber(o.balance)} pts', style: TextStyle(fontSize: 15, color: c.foreground, fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
        if (b.redemptions.any((r) => r.open))
          Reveal(
            delay: 80,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const CardHeader(title: 'Requests in progress'),
                  for (final r in b.redemptions.where((r) => r.open))
                    RedemptionTile(
                      r: r,
                      trailing: readOnly || r.status != 'requested'
                          ? null
                          : AppButton(title: 'Cancel request', size: ButtonSize.sm, variant: ButtonVariant.ghost, loading: busyId.value == r.id, onPressed: busyId.value == null ? () => cancel(r) : null),
                    ),
                ],
              ),
            ),
          ),
        if (b.items.isEmpty)
          EmptyState(title: 'No rewards yet', description: 'The centre has not added rewards to the store yet. Keep collecting points!', icon: Icon(LucideIcons.gift, size: 26, color: c.mutedForeground))
        else
          for (var i = 0; i < b.items.length; i++)
            Reveal(
              delay: 90 + i * 30,
              child: RewardItemTile(
                item: b.items[i],
                balance: o.balance,
                busy: busyId.value == b.items[i].id,
                readOnly: readOnly,
                onRedeem: busyId.value == null ? () => redeem(b.items[i]) : null,
              ),
            ),
      ],
      _Tab.history => [
        if (b.redemptions.any((r) => !r.open))
          Reveal(
            delay: 40,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [const CardHeader(title: 'Past rewards'), for (final r in b.redemptions.where((r) => !r.open)) RedemptionTile(r: r)],
              ),
            ),
          ),
        if (b.ledger.isEmpty)
          EmptyState(title: 'No points yet', description: 'Points appear here as soon as they are earned.', icon: Icon(LucideIcons.coins, size: 26, color: c.mutedForeground))
        else
          Reveal(
            delay: 80,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CardHeader(title: 'Points history', subtitle: b.ledger.length >= 100 ? 'Latest 100 entries' : null),
                  for (final e in b.ledger) LedgerTile(e: e),
                ],
              ),
            ),
          ),
      ],
    };

    return AppScreen(
      onRefresh: () async {
        await Future.wait([data.refresh(), referral.refresh()]);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.lg,
        children: [
          ?header,
          Segmented<_Tab>(value: tab.value, options: tabs, onChanged: (v) => tab.value = v),
          ...body,
        ],
      ),
    );
  }
}

class _CheerSheet extends HookWidget {
  const _CheerSheet();

  static const _presets = ['Proud of you! Keep going 💪', 'Great streak, keep it alive! 🔥', 'Well done on your homework! ⭐'];

  @override
  Widget build(BuildContext context) {
    final ctl = useTextEditingController();
    final text = useValueListenable(ctl);
    final ok = text.text.trim().length >= 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [for (final p in _presets) AppChip(label: p, selected: text.text == p, onTap: () => ctl.text = p)],
        ),
        AppInput(label: 'Message', controller: ctl, multiline: true, maxLength: 200, placeholder: 'Write something encouraging'),
        AppButton(title: 'Send cheer', fullWidth: true, onPressed: ok ? () => Navigator.of(context).pop(ctl.text.trim()) : null),
      ],
    );
  }
}
