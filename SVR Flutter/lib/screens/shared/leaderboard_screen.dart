import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/badges/badge_chips.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/badges.dart';
import '../../lib/date_utils.dart';
import '../../lib/haptics.dart';
import '../../lib/leaderboard.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Rows shown under the podium (top 20 overall); the viewer's own rank is pinned below when it is lower.
const _visible = 20;

String _count(int n, BoardKind k) => k == BoardKind.tests ? '$n test${n == 1 ? '' : 's'}' : '$n quiz${n == 1 ? '' : 'zes'}';

Color _medal(int i) => [Palette.amber[400]!, Palette.slate[400]!, Palette.orange[400]!][i];

/// Batch leaderboard (`/student|parent|tutor|admin/leaderboard`): tests and quizzes ranked separately, for
/// this month / 3 months / all time. [batchId] preselects a batch; [studentId] is the child a parent views
/// (or the student a tutor wants highlighted).
class LeaderboardScreen extends HookConsumerWidget {
  final String? batchId;
  final String? studentId;
  const LeaderboardScreen({super.key, this.batchId, this.studentId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(profileProvider.select((p) => p?.id)) ?? '';
    final role = ref.watch(roleProvider) ?? UserRole.student;
    final today = getTodayIST();
    final month = today.substring(0, 7);

    final batches = useAsyncData<List<BoardBatch>>(
      () => leaderboardBatches(role, uid, studentId: studentId),
      cacheKey: 'leaderboard-batches:${role.name}:$uid:${studentId ?? ''}',
      keys: [role, uid, studentId],
      enabled: uid.isNotEmpty,
      encode: (v) => [for (final b in v) b.toJson()],
      decode: (j) => [for (final e in (j as List?) ?? const []) BoardBatch.fromJson(Map<String, dynamic>.from(e as Map))],
    );
    final picked = useState<String?>(batchId);
    final kind = useState(BoardKind.tests);
    final period = useState(BoardPeriod.month);
    final list = batches.data ?? const <BoardBatch>[];
    final batch = list.where((b) => b.id == picked.value).firstOrNull ?? list.firstOrNull;

    final board = useAsyncData<Board>(
      () => fetchBoard(batch!.id, period.value, today),
      cacheKey: 'leaderboard:$uid:${batch?.id}:${period.value.name}:$month',
      keys: [batch?.id, period.value, month],
      enabled: batch != null,
      encode: (b) => b.toJson(),
      decode: (j) => Board.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    final focusId = switch (role) {
      UserRole.student => uid,
      UserRole.parent => batch?.studentId ?? studentId,
      _ => studentId,
    };
    final youLabel = role == UserRole.student ? 'You' : (role == UserRole.parent ? 'Your child' : 'Selected');
    final data = board.data;
    final rows = data?.of(kind.value) ?? const <LeaderboardEntry>[];
    final mine = entryFor(rows, focusId);
    final badges = useMemoized(
      () => focusId == null || data == null || data.unavailable ? const <EarnedBadge>[] : computeBadges(studentId: focusId, boards: [(batch: batch?.name ?? '', board: data)]),
      [focusId, data, batch?.name],
    );
    final showMine = focusId != null && data != null && !data.unavailable && rows.isNotEmpty && board.error == null;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Leaderboard'),
      bottomNavigationBar: showMine
          ? Container(
              decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm),
                  child: mine != null
                      ? LeaderboardRow(entry: mine, kind: kind.value, highlighted: true, youLabel: youLabel)
                      : AppText(
                          'Not ranked yet — ${kind.value == BoardKind.tests ? 'marks for a test' : 'a submitted quiz'} in this period counts.',
                          variant: TextVariant.caption,
                          tone: TextTone.muted,
                          textAlign: TextAlign.center,
                        ),
                ),
              ),
            )
          : null,
      body: AppScreen(
        onRefresh: () => Future.wait([batches.refresh(), board.refresh()]),
        child: DataState<List<BoardBatch>>(
          loading: batches.loading,
          error: batches.error,
          data: batches.data,
          onRetry: batches.refetch,
          loader: const SkeletonList(),
          empty: EmptyState(
            title: 'No batches',
            description: role == UserRole.tutor || role == UserRole.admin ? 'Leaderboards appear for batches you teach.' : 'Leaderboards appear once you are enrolled in a batch.',
            icon: Icon(LucideIcons.trophy, size: 26, color: c.mutedForeground),
            // Next step: admins open Batches; everyone else asks the centre to be added to one.
            action: role == UserRole.admin ? () => context.go('/admin/batches') : () => context.push('/${role.name}/contact'),
            actionLabel: role == UserRole.admin ? 'Open batches' : 'Contact the centre',
          ),
          builder: (all) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              if (all.length > 1)
                AppSelect<String>(
                  label: 'Batch',
                  value: batch?.id,
                  searchable: all.length > 8,
                  options: [for (final b in all) SelectOption(value: b.id, label: b.name)],
                  onChanged: (v) => picked.value = v,
                )
              else
                AppText(batch?.name ?? '', variant: TextVariant.label, tone: TextTone.muted, maxLines: 2),
              Segmented<BoardKind>(
                value: kind.value,
                options: [for (final k in BoardKind.values) SegmentOption(value: k, label: k.label)],
                onChanged: (k) {
                  if (k == kind.value) return;
                  haptics.selection();
                  kind.value = k;
                },
              ),
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  for (final p in BoardPeriod.values)
                    AppChip(
                      label: p.label,
                      selected: p == period.value,
                      onTap: () {
                        if (p == period.value) return;
                        haptics.selection();
                        period.value = p;
                      },
                    ),
                ],
              ),
              if (badges.isNotEmpty) BadgeChips(badges: badges),
              DataState<Board>(
                loading: board.loading,
                error: board.error,
                data: data,
                onRetry: board.refetch,
                loader: const SkeletonList(),
                isEmpty: (b) => b.unavailable || b.of(kind.value).isEmpty,
                empty: data?.unavailable == true
                    ? EmptyState(
                        title: 'Leaderboards are not available yet',
                        description: 'Ranks will appear here after the next server update.',
                        icon: Icon(LucideIcons.trophy, size: 26, color: c.mutedForeground),
                        action: board.refetch,
                        actionLabel: 'Check again',
                      )
                    : EmptyState(
                        title: 'No ranks yet',
                        description: kind.value == BoardKind.tests ? 'Ranks appear once test marks are entered for this period.' : 'Ranks appear once quizzes are submitted in this period.',
                        icon: Icon(LucideIcons.trophy, size: 26, color: c.mutedForeground),
                        // Next step: widen the window first; with all time already empty, a student can earn the first rank.
                        action: period.value != BoardPeriod.all
                            ? () => period.value = BoardPeriod.all
                            : role == UserRole.student
                                ? () => context.push(kind.value == BoardKind.tests ? '/student/test-papers' : '/student/quizzes')
                                : null,
                        actionLabel: period.value != BoardPeriod.all
                            ? 'Show all time'
                            : kind.value == BoardKind.tests
                                ? 'Open test papers'
                                : 'Take a quiz',
                      ),
                builder: (b) {
                  final ranked = b.of(kind.value);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      Reveal(child: AppCard(child: LeaderboardPodium(top: ranked.take(3).toList(), kind: kind.value, focusId: focusId, youLabel: youLabel))),
                      for (final e in ranked.skip(3).take(_visible - 3)) LeaderboardRow(entry: e, kind: kind.value, highlighted: e.studentId == focusId, youLabel: youLabel),
                      AppText(
                        'Ranked by average score, then number of ${kind.value == BoardKind.tests ? 'tests' : 'quizzes'}. Equal scores share a rank.',
                        variant: TextVariant.small,
                        tone: TextTone.muted,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Top three as a podium: 2nd · 1st · 3rd, pedestal height by place. Fewer than three leaves the slots empty.
class LeaderboardPodium extends ConsumerWidget {
  final List<LeaderboardEntry> top;
  final BoardKind kind;
  final String? focusId;
  final String youLabel;
  const LeaderboardPodium({super.key, required this.top, required this.kind, this.focusId, this.youLabel = 'You'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    Widget slot(int i) {
      if (i >= top.length) return const SizedBox.shrink();
      final e = top[i];
      final medal = _medal(i);
      final me = e.studentId == focusId;
      return Semantics(
        container: true,
        label: 'Rank ${e.rank}, ${e.name}${me ? ', $youLabel' : ''}, ${formatPct(e.avgPercent)}, ${_count(e.attempts, kind)}',
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (i == 0) Icon(LucideIcons.crown, size: 22, color: medal),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: medal, width: 2.5)),
                child: Avatar(name: e.name, size: i == 0 ? 52 : 42),
              ),
              AppText(e.name, variant: TextVariant.label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, color: me ? c.primary : null),
              if (me) AppText(youLabel, variant: TextVariant.small, color: c.primary, maxLines: 1),
              AppText(formatPct(e.avgPercent), variant: TextVariant.subheading, fontWeight: FontWeight.w800, maxLines: 1),
              AppText(_count(e.attempts, kind), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
              Container(
                height: const [52.0, 38.0, 28.0][i],
                width: double.infinity,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: medal.withValues(alpha: 0.22),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.md)),
                ),
                child: AppText('${e.rank}', variant: TextVariant.heading, fontWeight: FontWeight.w800, maxLines: 1),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: Spacing.sm,
      children: [Expanded(child: slot(1)), Expanded(child: slot(0)), Expanded(child: slot(2))],
    );
  }
}

/// One ranked student: rank, name, count, average. [highlighted] marks the viewer's (or their child's) row.
class LeaderboardRow extends ConsumerWidget {
  final LeaderboardEntry entry;
  final BoardKind kind;
  final bool highlighted;
  final String youLabel;
  const LeaderboardRow({super.key, required this.entry, required this.kind, this.highlighted = false, this.youLabel = 'You'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final e = entry;
    return Semantics(
      container: true,
      label: 'Rank ${e.rank}, ${e.name}${highlighted ? ', $youLabel' : ''}, ${formatPct(e.avgPercent)}, ${_count(e.attempts, kind)}',
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: kTouchTarget + 8),
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          decoration: BoxDecoration(
            color: highlighted ? c.primary.withValues(alpha: 0.08) : c.card,
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: highlighted ? c.primary.withValues(alpha: 0.45) : c.cardBorder),
          ),
          child: Row(
            spacing: Spacing.md,
            children: [
              SizedBox(
                width: 36,
                child: FittedBox(fit: BoxFit.scaleDown, child: AppText('#${e.rank}', variant: TextVariant.label, fontWeight: FontWeight.w800, color: highlighted ? c.primary : null)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(e.name, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    AppText('${highlighted ? '$youLabel · ' : ''}${_count(e.attempts, kind)}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              AppText(formatPct(e.avgPercent), variant: TextVariant.subheading, fontWeight: FontWeight.w800, maxLines: 1),
            ],
          ),
        ),
      ),
    );
  }
}
