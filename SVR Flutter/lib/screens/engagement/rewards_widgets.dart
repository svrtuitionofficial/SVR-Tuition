import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/date_utils.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'rewards_data.dart';

const _flame = Color(0xfff97316);
const _gold = Color(0xffc9a227);
const _frost = Color(0xff38bdf8);

String _pts(int n) => '${n > 0 ? '+' : ''}${formatIndianNumber(n)}';

/// Flame + current streak, best streak, freeze and the next milestone.
class StreakHero extends ConsumerWidget {
  final RewardsOverview o;
  /// Parent view: "Asha's streak".
  final String? childName;
  const StreakHero({super.key, required this.o, this.childName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final next = nextMilestone(o.currentStreak);
    final alive = o.currentStreak > 0;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: alive
                      ? const LinearGradient(
                          colors: [Color(0xfffbbf24), Color(0xfff97316), Color(0xffea580c)],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        )
                      : null,
                  color: alive ? null : c.muted,
                  boxShadow: alive
                      ? [
                          BoxShadow(
                            color: const Color(0xfff97316).withValues(alpha: 0.35),
                            blurRadius: 16,
                            spreadRadius: 2,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : null,
                ),
                child: Icon(
                  LucideIcons.flame,
                  size: 34,
                  color: alive ? Colors.white : c.mutedForeground,
                  semanticLabel: 'Streak',
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    AppText(
                      childName == null ? 'CURRENT STREAK' : "${childName!.toUpperCase()}'S STREAK",
                      variant: TextVariant.caption,
                      tone: TextTone.muted,
                      style: const TextStyle(letterSpacing: 0.8),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    AppText('${o.currentStreak} day${o.currentStreak == 1 ? '' : 's'}', variant: TextVariant.title, fontWeight: FontWeight.w800, maxLines: 1),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: (o.activeToday ? c.success : (alive ? const Color(0xfff97316) : c.muted)).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(Radii.full),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            o.activeToday ? LucideIcons.circleCheck : (alive ? LucideIcons.flame : LucideIcons.circleDashed),
                            size: 11,
                            color: o.activeToday ? c.success : (alive ? const Color(0xfff97316) : c.mutedForeground),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              o.activeToday
                                  ? 'Today counted ✓'
                                  : (alive ? 'Open app today to continue' : 'Open daily to start streak'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: o.activeToday ? c.success : (alive ? const Color(0xfff97316) : c.mutedForeground),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (next != null)
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(
                color: c.muted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: c.border.withValues(alpha: 0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.target, size: 13, color: c.primary),
                          const SizedBox(width: 5),
                          Text(
                            'Next Milestone: ${next.milestone} Days',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: c.foreground),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xfff97316).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(Radii.full),
                        ),
                        child: Text(
                          '${next.left}d left',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xfff97316)),
                        ),
                      ),
                    ],
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.full),
                    child: LinearProgressIndicator(
                      value: next.milestone > 0 ? (o.currentStreak / next.milestone).clamp(0.0, 1.0) : 0,
                      minHeight: 6,
                      backgroundColor: c.muted,
                      valueColor: const AlwaysStoppedAnimation<Color>(Color(0xfff97316)),
                    ),
                  ),
                ],
              ),
            ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppBadge(label: 'Best: ${o.longestStreak} days', tone: BadgeTone.warning, icon: const Icon(LucideIcons.trophy, size: 12, color: _gold)),
              AppBadge(
                label: o.freezeTokens > 0 ? 'Freeze ready' : 'Freeze used this week',
                tone: o.freezeTokens > 0 ? BadgeTone.info : BadgeTone.neutral,
                icon: const Icon(LucideIcons.snowflake, size: 12, color: _frost),
              ),
              if (next != null) AppBadge(label: '${next.left} to ${next.milestone}-day bonus', tone: BadgeTone.primary),
            ],
          ),
          AppText('A freeze saves your streak if you miss one day. You get one free freeze every week.', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}

/// Five Monday-first weeks of activity: flame = active, snowflake = frozen, dot = missed.
class ActivityCalendar extends ConsumerWidget {
  final RewardsOverview o;
  const ActivityCalendar({super.key, required this.o});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final rows = streakCalendar(o.today, o.days);
    Widget cell(CalendarCell d) {
      final (Color bg, Widget? child, String label) = switch (d.state) {
        DayState.active => (const Color(0xfff97316).withValues(alpha: 0.18), const Icon(LucideIcons.flame, size: 14, color: _flame), 'active'),
        DayState.frozen => (const Color(0xff38bdf8).withValues(alpha: 0.18), const Icon(LucideIcons.snowflake, size: 14, color: _frost), 'frozen'),
        DayState.missed => (c.destructive.withValues(alpha: 0.08), null, 'missed'),
        DayState.today => (c.primary.withValues(alpha: 0.14), null, 'today'),
        DayState.future || DayState.idle => (c.muted.withValues(alpha: 0.5), null, ''),
      };
      return Expanded(
        child: Semantics(
          label: '${formatDisplayDateIST(d.date, 'd MMM')} $label',
          child: AspectRatio(
            aspectRatio: 1,
            child: Container(
              margin: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(Radii.sm),
                border: d.state == DayState.today ? Border.all(color: c.primary, width: 1.5) : null,
              ),
              child: Center(
                child: child ??
                    FittedBox(
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Text('${d.dayOfMonth}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: d.state == DayState.future ? c.mutedForeground.withValues(alpha: 0.45) : c.mutedForeground)),
                      ),
                    ),
              ),
            ),
          ),
        ),
      );
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          const CardHeader(title: 'Active days', subtitle: 'Last 5 weeks'),
          Row(children: [for (final l in const ['M', 'T', 'W', 'T', 'F', 'S', 'S']) Expanded(child: Center(child: Text(l, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.mutedForeground))))]),
          for (final r in rows) Row(children: [for (final d in r) cell(d)]),
        ],
      ),
    );
  }
}

/// Balance, this week and lifetime.
class PointsSummary extends ConsumerWidget {
  final RewardsOverview o;
  const PointsSummary({super.key, required this.o});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return StatGrid(
      children: [
        StatTile(label: 'Points balance', value: formatIndianNumber(o.balance), icon: const Icon(LucideIcons.coins, size: 20, color: _gold), color: _gold),
        StatTile(label: 'This week', value: formatIndianNumber(o.weekEarned), icon: Icon(LucideIcons.trendingUp, size: 20, color: c.success), color: c.success),
        StatTile(label: 'Earned in total', value: formatIndianNumber(o.lifetimeEarned), icon: Icon(LucideIcons.award, size: 20, color: c.primary)),
        StatTile(label: 'Rewards waiting', value: o.pendingRedemptions, icon: Icon(LucideIcons.gift, size: 20, color: c.accent), color: c.accent),
      ],
    );
  }
}

class ChallengeTile extends ConsumerWidget {
  final ChallengeProgress ch;
  const ChallengeTile({super.key, required this.ch});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final done = ch.completed || ch.awarded;
    final progressText = ch.kind == 'homework_all' && ch.target == 0 ? 'Nothing due yet this week' : '${ch.progress} / ${ch.target}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Row(
            spacing: Spacing.sm,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(done ? LucideIcons.circleCheck : LucideIcons.target, size: 18, color: done ? c.success : c.primary),
              Expanded(child: AppText(ch.title, variant: TextVariant.subheading, maxLines: 2)),
              AppBadge(label: '+${ch.bonus}', tone: done ? BadgeTone.success : BadgeTone.warning),
            ],
          ),
          if (ch.description != null) AppText(ch.description!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.full),
            child: LinearProgressIndicator(value: done ? 1 : ch.fraction, minHeight: 8, backgroundColor: c.muted, color: done ? c.success : c.primary),
          ),
          AppText(done ? 'Completed · bonus added' : progressText, variant: TextVariant.small, tone: done ? TextTone.success : TextTone.muted),
        ],
      ),
    );
  }
}

class ChallengesCard extends StatelessWidget {
  final List<ChallengeProgress> challenges;
  const ChallengesCard({super.key, required this.challenges});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CardHeader(title: "This week's challenges", subtitle: 'Resets every Monday'),
          if (challenges.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: Spacing.sm),
              child: AppText('No challenges this week. Keep earning points the usual way!', variant: TextVariant.caption, tone: TextTone.muted),
            )
          else
            for (final ch in challenges) ChallengeTile(ch: ch),
        ],
      ),
    );
  }
}

class HowToEarnCard extends ConsumerWidget {
  const HowToEarnCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          const CardHeader(title: 'How to earn points'),
          for (final h in howToEarn)
            Row(
              spacing: Spacing.sm,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.only(top: 3), child: Icon(LucideIcons.sparkles, size: 14, color: c.primary)),
                Expanded(child: AppText(h.label, variant: TextVariant.body)),
                Flexible(child: AppText(h.points, variant: TextVariant.label, color: c.success, textAlign: TextAlign.right, fontWeight: FontWeight.w700)),
              ],
            ),
        ],
      ),
    );
  }
}

class LedgerTile extends ConsumerWidget {
  final LedgerEntry e;
  const LedgerTile({super.key, required this.e});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final plus = e.points > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        spacing: Spacing.md,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: (plus ? c.success : c.destructive).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
            child: Icon(plus ? LucideIcons.plus : LucideIcons.minus, size: 16, color: plus ? c.success : c.destructive),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                AppText(e.note ?? reasonLabel(e.reason), variant: TextVariant.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                AppText('${reasonLabel(e.reason)} · ${formatDisplayDateIST(e.createdAt, 'd MMM, h:mm a')}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          AppText(_pts(e.points), variant: TextVariant.subheading, fontWeight: FontWeight.w800, color: plus ? c.success : c.destructive),
        ],
      ),
    );
  }
}

({String label, BadgeTone tone}) redemptionStatus(String s) => switch (s) {
  'requested' => (label: 'Waiting for approval', tone: BadgeTone.warning),
  'approved' => (label: 'Approved · collect it', tone: BadgeTone.info),
  'fulfilled' => (label: 'Received', tone: BadgeTone.success),
  'rejected' => (label: 'Declined · refunded', tone: BadgeTone.destructive),
  'cancelled' => (label: 'Cancelled · refunded', tone: BadgeTone.neutral),
  _ => (label: s, tone: BadgeTone.neutral),
};

class RedemptionTile extends StatelessWidget {
  final Redemption r;
  final Widget? trailing;
  final bool showStudent;
  const RedemptionTile({super.key, required this.r, this.trailing, this.showStudent = false});

  @override
  Widget build(BuildContext context) {
    final st = redemptionStatus(r.status);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              const Icon(LucideIcons.gift, size: 18, color: _gold),
              Expanded(child: AppText(showStudent ? '${r.studentName ?? 'Student'} · ${r.itemName}' : r.itemName, variant: TextVariant.subheading, maxLines: 2)),
              AppText('${formatIndianNumber(r.cost)} pts', variant: TextVariant.label, tone: TextTone.muted),
            ],
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppBadge(label: st.label, tone: st.tone),
              AppText(formatDisplayDateIST(r.createdAt, 'd MMM y'), variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
          if (r.note != null) AppText(r.note!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
          ?trailing,
        ],
      ),
    );
  }
}

/// One store item with its redeem button (or why it cannot be redeemed).
class RewardItemTile extends ConsumerWidget {
  final RewardItem item;
  final int balance;
  final bool busy;
  /// Parent view: no redeem button.
  final bool readOnly;
  /// null while another redeem is running.
  final VoidCallback? onRedeem;
  const RewardItemTile({super.key, required this.item, required this.balance, this.busy = false, this.readOnly = false, this.onRedeem});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final short = item.cost - balance;
    return AppCard(
      padding: const EdgeInsets.all(Spacing.md),
      child: Row(
        spacing: Spacing.md,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.md),
            child: Container(
              width: 56,
              height: 56,
              color: _gold.withValues(alpha: 0.12),
              child: item.imageUrl != null
                  ? CachedNetworkImage(
                      imageUrl: item.imageUrl!,
                      fit: BoxFit.cover,
                      memCacheWidth: 168,
                      placeholder: (_, _) => const Icon(LucideIcons.gift, color: _gold),
                      errorWidget: (_, _, _) => const Icon(LucideIcons.gift, color: _gold),
                    )
                  : const Icon(LucideIcons.gift, color: _gold),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                AppText(item.name, variant: TextVariant.subheading, maxLines: 2),
                if (item.description != null) AppText(item.description!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: 4,
                  children: [
                    AppBadge(label: '${formatIndianNumber(item.cost)} points', tone: BadgeTone.warning),
                    if (item.stock != null) AppBadge(label: item.outOfStock ? 'Out of stock' : '${item.stock} left', tone: item.outOfStock ? BadgeTone.destructive : BadgeTone.neutral),
                  ],
                ),
                if (!readOnly)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: item.outOfStock
                        ? const SizedBox.shrink()
                        : short > 0
                        ? AppText('${formatIndianNumber(short)} more points needed', variant: TextVariant.small, color: c.mutedForeground)
                        : AppButton(title: 'Redeem', size: ButtonSize.sm, loading: busy, onPressed: onRedeem, icon: const Icon(LucideIcons.gift, size: 14, color: Colors.white)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// My referral code with copy / share.
class ReferralCard extends ConsumerWidget {
  final String? code;
  final int uses;
  final bool loading;
  final VoidCallback? onShare;
  final VoidCallback? onCopy;
  /// Parent's own code: the referral points go to their child.
  final bool forParent;
  const ReferralCard({super.key, required this.code, this.uses = 0, this.loading = false, this.onShare, this.onCopy, this.forParent = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          CardHeader(
            title: forParent ? 'Invite a family' : 'Invite a friend',
            subtitle: forParent ? 'When a family joins with your code, your child gets 100 points' : 'When they join with your code you get 100 points and they get 25',
          ),
          if (loading)
            const Skeleton(height: 44)
          else if (code == null)
            const AppText('Your code could not be loaded. Pull down to try again.', variant: TextVariant.caption, tone: TextTone.muted)
          else ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
              decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(code!, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 4, color: c.foreground)),
                  ),
                  AppIconButton(icon: Icon(LucideIcons.copy, size: 18, color: c.mutedForeground), onPressed: onCopy, accessibilityLabel: 'Copy code'),
                ],
              ),
            ),
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppButton(title: 'Share invite', size: ButtonSize.sm, onPressed: onShare, icon: const Icon(LucideIcons.share2, size: 14, color: Colors.white)),
                AppText(uses == 0 ? 'No friends joined yet' : '$uses friend${uses == 1 ? '' : 's'} joined', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
