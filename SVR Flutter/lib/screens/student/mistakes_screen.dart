import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../lib/mistakes.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../shared/doubts_screen.dart' show AskDoubtButton;
import 'quiz_attempt_screen.dart' show QuizOptionTile;

String _letter(int i) => i < 6 ? 'ABCDEF'[i] : '${i + 1}';

/// The notebook's data, shared by this screen and the "Mistake notebook (N)" entry on Quizzes (same cache key,
/// so one read serves both).
AsyncData<List<MistakeItem>> useMistakeNotebook(String uid, {bool enabled = true}) => useAsyncData<List<MistakeItem>>(
  () => loadMistakes(uid),
  cacheKey: 'student-mistakes:$uid',
  keys: [uid],
  enabled: enabled,
  encode: (v) => [for (final m in v) m.toJson()],
  decode: (j) => [for (final m in j as List) MistakeItem.fromJson(Map<String, dynamic>.from(m as Map))],
);

/// `/student/mistakes`: wrong answers from submitted quizzes, grouped by quiz, with a local practice mode.
class MistakeNotebookScreen extends HookConsumerWidget {
  const MistakeNotebookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final perf = ref.watch(perfProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final data = useMistakeNotebook(uid);
    final mastered = useState<Map<String, int>>(const {});
    final hideMastered = useState(true);
    final selected = useState<Set<String>>(const {});
    final expanded = useState<Set<String>?>(null);

    Future<void> readMastered() async {
      final m = await loadMastered(uid);
      if (context.mounted) mastered.value = m;
    }

    useEffect(() {
      readMastered();
      return null;
    }, [uid]);

    final all = data.data ?? const <MistakeItem>[];
    final shown = useMemoized(() => hideMastered.value ? unmastered(all, mastered.value) : all, [all, mastered.value, hideMastered.value]);
    final groups = useMemoized(() => groupMistakes(shown), [shown]);
    final masteredCount = all.length - unmastered(all, mastered.value).length;
    // Newest quiz open by default; the rest expand on tap (a 50-quiz notebook would otherwise mount every row).
    final open = expanded.value ?? {if (groups.isNotEmpty) groups.first.quizId};

    // The shown items (mastered ones only while "Show mastered" is on) of the selected quizzes, or of all.
    final deck = selected.value.isEmpty
        ? shown
        : [
            for (final m in shown)
              if (selected.value.contains(m.quizId)) m,
          ];
    final practiceCount = deck.length;

    Future<void> practice() async {
      if (deck.isEmpty) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MistakePracticeScreen(uid: uid, items: deck),
        ),
      );
      await readMastered();
    }

    Widget header() => AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.notebookPen, size: 22, color: Palette.rose[500]),
              const Expanded(child: AppText('Mistake Notebook', variant: TextVariant.title)),
            ],
          ),
          AppText(
            '${shown.length} question${shown.length == 1 ? '' : 's'} to review from ${groups.length} quiz${groups.length == 1 ? '' : 'zes'}. Practice is only for you — nothing is submitted.',
            variant: TextVariant.caption,
            tone: TextTone.muted,
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppButton(
                title: selected.value.isEmpty ? 'Retry only my mistakes ($practiceCount)' : 'Retry selected ($practiceCount)',
                size: ButtonSize.sm,
                color: Palette.violet[600],
                disabled: practiceCount == 0,
                onPressed: practice,
                icon: const Icon(LucideIcons.rotateCcw, size: 14, color: Palette.white),
              ),
              if (masteredCount > 0 || !hideMastered.value)
                AppButton(
                  title: hideMastered.value ? 'Show mastered ($masteredCount)' : 'Hide mastered ($masteredCount)',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: () => hideMastered.value = !hideMastered.value,
                ),
              if (selected.value.isNotEmpty)
                AppButton(title: 'Clear selection', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => selected.value = const {}),
            ],
          ),
        ],
      ),
    );

    Widget body() {
      if (data.loading && data.data == null) return const SkeletonList(count: 3);
      if (data.error != null && data.data == null) return ErrorState(error: data.error, onRetry: data.refetch);
      return EmptyState(
        title: all.isEmpty ? 'No mistakes yet' : 'All mistakes mastered',
        description: all.isEmpty
            ? 'Questions you get wrong in quizzes collect here so you can review and retry them. Take a quiz to get started.'
            : 'Great work! Show mastered items to practise them again.',
        icon: Icon(LucideIcons.sparkles, size: 26, color: c.mutedForeground),
        action: all.isEmpty ? () => context.canPop() ? context.pop() : context.push('/student/quizzes') : () => hideMastered.value = false,
        actionLabel: all.isEmpty ? 'Take a quiz' : 'Show mastered',
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Mistake Notebook'),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: RefreshIndicator(
          onRefresh: () => Future.wait([data.refresh(), readMastered()]),
          color: c.primary,
          backgroundColor: c.card,
          child: ListView.separated(
            padding: const EdgeInsets.all(Spacing.md).copyWith(bottom: 40),
            physics: const AlwaysScrollableScrollPhysics(),
            scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
            addAutomaticKeepAlives: false,
            itemCount: 1 + (groups.isEmpty ? 1 : groups.length),
            separatorBuilder: (_, _) => const SizedBox(height: Spacing.md),
            itemBuilder: (_, i) {
              if (i == 0) return Reveal(child: header());
              if (groups.isEmpty) return body();
              final g = groups[i - 1];
              return MistakeGroupCard(
                key: ValueKey(g.quizId),
                group: g,
                mastered: mastered.value,
                expanded: open.contains(g.quizId),
                selected: selected.value.contains(g.quizId),
                onToggleExpanded: () => expanded.value = open.contains(g.quizId) ? ({...open}..remove(g.quizId)) : {...open, g.quizId},
                onToggleSelected: () =>
                    selected.value = selected.value.contains(g.quizId) ? ({...selected.value}..remove(g.quizId)) : {...selected.value, g.quizId},
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One quiz's mistakes: header (select for practice, expand) and, when open, its questions a page at a time.
class MistakeGroupCard extends HookConsumerWidget {
  final MistakeGroup group;
  final Map<String, int> mastered;
  final bool expanded, selected;
  final VoidCallback onToggleExpanded, onToggleSelected;
  const MistakeGroupCard({
    super.key,
    required this.group,
    required this.mastered,
    required this.expanded,
    required this.selected,
    required this.onToggleExpanded,
    required this.onToggleSelected,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final g = group;
    final windowed = useWindowed(g.items);
    final sub = [if (g.batchName.isNotEmpty) g.batchName, if (g.submittedAt.isNotEmpty) formatRelativeTime(g.submittedAt)].join(' · ');
    return RepaintBoundary(
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Row(
              spacing: Spacing.xs,
              children: [
                Semantics(
                  label: 'Select ${g.title} for practice',
                  child: Checkbox(value: selected, onChanged: (_) => onToggleSelected(), activeColor: Palette.violet[600]),
                ),
                Expanded(
                  child: Semantics(
                    button: true,
                    expanded: expanded,
                    child: InkWell(
                      onTap: onToggleExpanded,
                      borderRadius: BorderRadius.circular(Radii.md),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: kTouchTarget),
                        child: Row(
                          spacing: Spacing.sm,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AppText(g.title, variant: TextVariant.label, maxLines: 2),
                                  if (sub.isNotEmpty) AppText(sub, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                ],
                              ),
                            ),
                            AppBadge(label: '${g.items.length}', tone: BadgeTone.destructive),
                            Icon(expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18, color: c.mutedForeground),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (expanded) ...[
              for (final m in windowed.visible) MistakeTile(key: ValueKey(m.key), item: m, mastered: (mastered[m.key] ?? 0) >= masteredAfter),
              ShowMore(remaining: windowed.remaining, pageSize: windowed.pageSize, onTap: windowed.showMore),
            ],
          ],
        ),
      ),
    );
  }
}

/// One wrong answer: prompt, the student's pick, the right one and the explanation (revealed after submission,
/// as on the quiz result screen), plus "Ask a doubt".
class MistakeTile extends ConsumerWidget {
  final MistakeItem item;
  final bool mastered;
  const MistakeTile({super.key, required this.item, this.mastered = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final m = item;
    final chosen = m.chosen != null && m.chosen! >= 0 && m.chosen! < m.options.length ? m.chosen : null;
    Widget line(String label, String text, Color color) => Text.rich(
      TextSpan(
        text: '$label ',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
        children: [
          TextSpan(
            text: text,
            style: TextStyle(fontWeight: FontWeight.w500, color: c.foreground),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppText('Q${m.index + 1}', variant: TextVariant.label, tone: TextTone.muted),
              if (mastered) const AppBadge(label: 'Mastered', tone: BadgeTone.success),
            ],
          ),
          AppText(m.prompt, variant: TextVariant.subheading),
          if (chosen != null)
            line('Your answer:', '${_letter(chosen)}. ${m.options[chosen]}', Palette.rose[isDark ? 400 : 600]!)
          else
            line('Your answer:', 'Not answered', Palette.amber[isDark ? 400 : 700]!),
          line('Correct answer:', '${_letter(m.correctIndex)}. ${m.options[m.correctIndex]}', Palette.emerald[isDark ? 400 : 600]!),
          if (m.explanation != null)
            Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.md)),
              child: AppText(m.explanation!, variant: TextVariant.small, tone: TextTone.muted),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: AskDoubtButton(question: 'Q${m.index + 1}: ${m.prompt}', reference: "Quiz '${m.quizTitle}', question ${m.index + 1}"),
          ),
        ],
      ),
    );
  }
}

/// Local practice over a deck of mistakes: shuffled, instant feedback, score at the end. Right answers count
/// towards "mastered" on this phone only; nothing is sent to the server.
class MistakePracticeScreen extends HookConsumerWidget {
  final String uid;
  final List<MistakeItem> items;
  const MistakePracticeScreen({super.key, required this.uid, required this.items});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final round = useState(0);
    final deck = useMemoized(() => practiceDeck(items), [items, round.value]);
    final at = useState(0);
    final picked = useState<int?>(null);
    final score = useState(0);
    final mastered = useRef<Map<String, int>?>(null);

    Future<void> record(MistakeItem m) async {
      final map = mastered.value ??= await loadMastered(uid);
      map[m.key] = (map[m.key] ?? 0) + 1;
      await saveMastered(uid, map);
    }

    void pick(MistakeItem m, int oi) {
      if (picked.value != null) return;
      picked.value = oi;
      if (oi == m.correctIndex) {
        score.value++;
        haptics.successPattern();
        record(m);
      } else {
        haptics.errorPattern();
      }
    }

    void next() {
      picked.value = null;
      at.value++;
    }

    void again() {
      at.value = 0;
      picked.value = null;
      score.value = 0;
      round.value++;
    }

    final done = at.value >= deck.length;
    Widget content;
    if (done) {
      final pct = deck.isEmpty ? 0 : (score.value * 100 / deck.length).round();
      final tone = pct >= 75
          ? Palette.emerald[600]!
          : pct >= 40
          ? Palette.amber[600]!
          : Palette.rose[600]!;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppCard(
            child: Column(
              spacing: 6,
              children: [
                Icon(LucideIcons.trophy, size: 36, color: tone),
                const AppText('Practice complete', variant: TextVariant.heading, textAlign: TextAlign.center),
                AppText('${score.value}/${deck.length}', variant: TextVariant.display, color: tone),
                AppText(
                  '$pct% correct · practice only, nothing was submitted',
                  variant: TextVariant.caption,
                  tone: TextTone.muted,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          AppButton(
            title: 'Practice again',
            onPressed: again,
            color: Palette.violet[600],
            icon: const Icon(LucideIcons.rotateCcw, size: 16, color: Palette.white),
          ),
          AppButton(title: 'Back to notebook', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop()),
        ],
      );
    } else {
      final m = deck[at.value];
      final p = picked.value;
      content = Reveal(
        key: ValueKey('${round.value}-${at.value}'),
        from: 6,
        scaleFrom: 1,
        duration: 180,
        child: AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              AppText('Question ${at.value + 1} of ${deck.length} · ${m.quizTitle}', variant: TextVariant.label, tone: TextTone.muted, maxLines: 2),
              AppText(m.prompt, variant: TextVariant.subheading),
              for (var oi = 0; oi < m.options.length; oi++)
                () {
                  final isCorrect = p != null && oi == m.correctIndex;
                  final isWrongPick = p != null && oi == p && oi != m.correctIndex;
                  return QuizOptionTile(
                    key: ValueKey('opt-$oi'),
                    selected: p == oi,
                    onTap: p == null ? () => pick(m, oi) : null,
                    border: isCorrect
                        ? Palette.emerald[500]!
                        : isWrongPick
                        ? Palette.rose[500]!
                        : c.border,
                    bg: isCorrect
                        ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[50]!)
                        : isWrongPick
                        ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.18) : Palette.rose[50]!)
                        : Colors.transparent,
                    children: [
                      SizedBox(width: 22, child: AppText('${_letter(oi)}.', variant: TextVariant.label)),
                      Expanded(child: AppText(m.options[oi])),
                      if (isCorrect) Icon(LucideIcons.circleCheck, size: 18, color: Palette.emerald[600]),
                      if (isWrongPick) Icon(LucideIcons.circleX, size: 18, color: Palette.rose[600]),
                    ],
                  );
                }(),
              if (p != null) ...[
                AppText(
                  p == m.correctIndex ? 'Correct!' : 'Not quite — the right answer is ${_letter(m.correctIndex)}.',
                  variant: TextVariant.label,
                  color: p == m.correctIndex ? Palette.emerald[600] : Palette.rose[600],
                ),
                if (m.explanation != null)
                  Container(
                    padding: const EdgeInsets.all(Spacing.sm),
                    decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
                    child: AppText(m.explanation!, variant: TextVariant.small, tone: TextTone.muted),
                  ),
                AppButton(
                  title: at.value == deck.length - 1 ? 'See score' : 'Next',
                  onPressed: next,
                  rightIcon: const Icon(LucideIcons.chevronRight, size: 16, color: Palette.white),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Scaffold(
      // Pushed on the Navigator (not a go_router location): the plain AppBar's back button pops it.
      appBar: AppBar(
        title: Text(
          'Practice mistakes',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: c.foreground),
        ),
        backgroundColor: c.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: c.foreground,
      ),
      body: AppScreen(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            if (!done) AppText('Score so far: ${score.value}', variant: TextVariant.caption, tone: TextTone.muted),
            content,
          ],
        ),
      ),
    );
  }
}
