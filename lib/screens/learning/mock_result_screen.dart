import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/quiz_parse.dart' show optionLetter;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'learning_data.dart';
import 'learning_logic.dart';
import 'mock_models.dart';

/// Result + analysis of one mock attempt. [studentId] null = the signed-in student; staff / parents pass one.
class MockResultScreen extends HookConsumerWidget {
  final String quizId;
  final String? studentId;
  final MockResult? initial;
  const MockResultScreen({super.key, required this.quizId, this.studentId, this.initial});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final result = useState<MockResult?>(initial);
    final error = useState<Object?>(null);
    final loading = useState(initial == null);

    Future<void> load() async {
      loading.value = true;
      error.value = null;
      try {
        final raw = await supabase.rpc('mock_result', params: {'p_quiz_id': quizId, 'p_student_id': studentId});
        if (!context.mounted) return;
        result.value = MockResult.fromJson(Map<String, dynamic>.from(raw as Map));
      } catch (e) {
        if (context.mounted) error.value = e;
      } finally {
        if (context.mounted) loading.value = false;
      }
    }

    useEffect(() {
      if (initial == null) load();
      return null;
    }, const []);

    final r = result.value;
    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, r == null ? 'Result' : (studentId == null ? 'Your result' : r.studentName)),
      body: AppScreen(
        onRefresh: load,
        refreshing: loading.value && r != null,
        child: r != null
            ? MockResultView(result: r)
            : error.value != null
                ? (isMissingSchema(error.value)
                    ? SetupNeededState(migration: kLearningMigration, feature: 'Mock tests', onRetry: load)
                    : ErrorState(error: error.value, onRetry: load, title: errorMessage(error.value!)))
                : const Column(spacing: Spacing.md, children: [SkeletonCard(lines: 4), SkeletonCard(lines: 6)]),
      ),
    );
  }
}

class MockResultView extends HookConsumerWidget {
  final MockResult result;
  const MockResultView({super.key, required this.result});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final r = result;
    final standing = standingOf(r.score, r.scores);
    final scored = useMemoized(
      () => r.keyVisible ? scoreMock([for (final q in r.questions) MockQ(q.correctIndex, q.points)], r.answers, r.negative, r.sections) : null,
      [r],
    );
    final review = useWindowed(r.order, pageSize: 15);
    final totalTime = r.answers.values.fold<int>(0, (a, x) => a + x.time);
    final attempted = r.correct + r.wrong;
    final accuracy = attempted == 0 ? null : r.correct * 100 / attempted;
    final pct = r.maxScore <= 0 ? 0.0 : (r.score / r.maxScore * 100).clamp(0, 100).toDouble();
    final slow = useMemoized(() {
      final l = [for (var p = 0; p < r.order.length; p++) (pos: p, time: r.answers[r.order[p]]?.time ?? 0)]..sort((a, b) => b.time.compareTo(a.time));
      return l.where((x) => x.time > 0).take(5).toList();
    }, [r]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // ---- Score
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              AppText(r.title, variant: TextVariant.subheading, maxLines: 2, overflow: TextOverflow.ellipsis),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: Spacing.sm,
                children: [
                  Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText(fmtNum(r.score), variant: TextVariant.display, color: r.score < 0 ? Palette.rose[600] : c.foreground))),
                  Padding(padding: const EdgeInsets.only(bottom: 6), child: AppText('/ ${fmtNum(r.maxScore)}', variant: TextVariant.heading, tone: TextTone.muted)),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  AppBadge(label: '${pct.round()}%', tone: pct >= 60 ? BadgeTone.success : pct >= 35 ? BadgeTone.warning : BadgeTone.destructive),
                  if (r.negative > 0 && r.wrong > 0) AppBadge(label: '−${fmtNum(r.negative * r.wrong)} negative marks', tone: BadgeTone.destructive),
                  if (r.autoSubmitted) const AppBadge(label: 'Auto-submitted at time up', tone: BadgeTone.warning),
                ],
              ),
            ],
          ),
        ),
        StatGrid(children: [
          StatTile(label: 'Accuracy', value: accuracy == null ? '—' : '${accuracy.round()}%', sub: '$attempted attempted', icon: Icon(LucideIcons.target, size: 18, color: c.primary)),
          StatTile(label: 'Correct', value: '${r.correct}', color: Palette.emerald[600], icon: Icon(LucideIcons.circleCheck, size: 18, color: Palette.emerald[600])),
          StatTile(label: 'Wrong', value: '${r.wrong}', color: Palette.rose[600], icon: Icon(LucideIcons.circleX, size: 18, color: Palette.rose[600])),
          StatTile(label: 'Skipped', value: '${r.unattempted}', icon: Icon(LucideIcons.circleMinus, size: 18, color: c.mutedForeground)),
          StatTile(
            label: 'Time taken',
            value: formatSpent(r.timeTakenSeconds > 0 ? r.timeTakenSeconds : totalTime),
            sub: 'of ${r.durationMinutes} min',
            icon: Icon(LucideIcons.timer, size: 18, color: Palette.amber[600]),
          ),
        ]),

        // ---- Standing
        if (standing != null)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                CardHeader(title: 'Standing', subtitle: '${standing.total} submitted so far'),
                StatGrid(children: [
                  StatTile(label: 'Rank', value: '#${standing.rank}', sub: 'of ${standing.total}', icon: Icon(LucideIcons.medal, size: 18, color: Palette.amber[600])),
                  StatTile(label: 'Percentile', value: standing.percentile.toStringAsFixed(1), icon: Icon(LucideIcons.chartColumn, size: 18, color: Palette.violet[600])),
                  StatTile(
                    label: 'Topper',
                    value: fmtNum(standing.top),
                    sub: standing.top - r.score <= 0 ? 'That\'s you' : '${fmtNum(standing.top - r.score)} ahead of you',
                    icon: Icon(LucideIcons.crown, size: 18, color: Palette.violet[600]),
                  ),
                  StatTile(label: 'Average', value: fmtNum(double.parse(standing.average.toStringAsFixed(1))), sub: r.score >= standing.average ? 'You\'re above' : 'You\'re below', icon: Icon(LucideIcons.users, size: 18, color: c.primary)),
                ]),
              ],
            ),
          ),

        if (!r.keyVisible)
          AppCard(
            color: c.surface,
            child: Row(
              spacing: Spacing.md,
              children: [
                Icon(LucideIcons.lock, size: 20, color: c.mutedForeground),
                Expanded(
                  child: AppText(
                    'Answer key, section-wise analysis and solutions unlock when the test window closes${r.closesAt == null ? '' : ' (${mockWhen(r.closesAt)})'}, so classmates still writing can\'t see them.',
                    variant: TextVariant.small,
                  ),
                ),
              ],
            ),
          ),

        // ---- Sections
        if (scored != null && scored.sections.length > 1)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                const CardHeader(title: 'Section-wise'),
                for (final s in scored.sections)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 4,
                      children: [
                        Row(
                          spacing: Spacing.sm,
                          children: [
                            Expanded(child: AppText(s.name, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                            AppText('${fmtNum(s.score)}/${fmtNum(s.max)}', variant: TextVariant.label),
                          ],
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(Radii.full),
                          child: LinearProgressIndicator(
                            value: s.max <= 0 ? 0 : (s.score / s.max).clamp(0, 1).toDouble(),
                            minHeight: 6,
                            color: Palette.emerald[500],
                            backgroundColor: c.muted,
                          ),
                        ),
                        AppText(
                          '${s.correct} correct · ${s.wrong} wrong · ${s.skipped} skipped${s.accuracy == null ? '' : ' · ${s.accuracy!.round()}% accuracy'} · ${formatSpent(s.time)}',
                          variant: TextVariant.small,
                          tone: TextTone.muted,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

        // ---- Time
        if (slow.isNotEmpty)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                CardHeader(title: 'Time per question', subtitle: 'Average ${formatSpent(r.order.isEmpty ? 0 : (totalTime / r.order.length).round())} · slowest below'),
                for (final s in slow)
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      SizedBox(width: 44, child: AppText('Q${s.pos + 1}', variant: TextVariant.label)),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(Radii.full),
                          child: LinearProgressIndicator(value: slow.first.time == 0 ? 0 : s.time / slow.first.time, minHeight: 6, color: Palette.amber[500], backgroundColor: c.muted),
                        ),
                      ),
                      AppText(formatSpent(s.time), variant: TextVariant.small, tone: TextTone.muted),
                      if (scored != null) _VerdictDot(verdict: scored.verdicts[r.order[s.pos]]),
                    ],
                  ),
              ],
            ),
          ),

        // ---- Review
        if (scored != null) ...[
          const SectionHeader(title: 'Review answers'),
          for (final qi in review.visible)
            _ReviewCard(
              key: ValueKey(qi),
              number: r.order.indexOf(qi) + 1,
              question: r.questions[qi],
              answer: r.answers[qi],
              verdict: scored.verdicts[qi],
              negative: r.negative,
            ),
          ShowMore(remaining: review.remaining, pageSize: review.pageSize, onTap: review.showMore),
        ],
      ],
    );
  }
}

class _VerdictDot extends StatelessWidget {
  final Verdict verdict;
  const _VerdictDot({required this.verdict});

  @override
  Widget build(BuildContext context) => Icon(
        switch (verdict) {
          Verdict.correct => LucideIcons.circleCheck,
          Verdict.wrong => LucideIcons.circleX,
          Verdict.skipped => LucideIcons.circleMinus,
        },
        size: 16,
        color: switch (verdict) {
          Verdict.correct => Palette.emerald[600],
          Verdict.wrong => Palette.rose[600],
          Verdict.skipped => Palette.slate[400],
        },
      );
}

class _ReviewCard extends ConsumerWidget {
  final int number;
  final MockQuestion question;
  final MockAnswer? answer;
  final Verdict verdict;
  final double negative;
  const _ReviewCard({super.key, required this.number, required this.question, required this.answer, required this.verdict, required this.negative});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final q = question;
    final pts = q.points < 1 ? 1.0 : q.points;
    final (String label, BadgeTone tone) = switch (verdict) {
      Verdict.correct => ('+${fmtNum(pts)}', BadgeTone.success),
      Verdict.wrong => (negative > 0 ? '−${fmtNum(negative)}' : '0', BadgeTone.destructive),
      Verdict.skipped => ('Skipped', BadgeTone.neutral),
    };
    return AppCard(
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              AppText('Q$number', variant: TextVariant.label, color: c.primary),
              AppBadge(label: label, tone: tone),
              const Spacer(),
              if ((answer?.time ?? 0) > 0) AppText(formatSpent(answer!.time), variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
          AppText(q.prompt),
          for (var k = 0; k < q.options.length; k++)
            Builder(builder: (_) {
              final isKey = q.correctIndex == k;
              final mine = answer?.choice == k;
              final color = isKey ? Palette.emerald[600]! : mine ? Palette.rose[600]! : c.border;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 6),
                decoration: BoxDecoration(
                  color: isKey ? Palette.emerald[500]!.withValues(alpha: 0.10) : mine ? Palette.rose[500]!.withValues(alpha: 0.10) : null,
                  border: Border.all(color: color, width: isKey || mine ? 1.5 : 1),
                  borderRadius: BorderRadius.circular(Radii.md),
                ),
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    AppText(optionLetter(k), variant: TextVariant.label),
                    Expanded(child: AppText(q.options[k], variant: TextVariant.body)),
                    if (isKey) Icon(LucideIcons.check, size: 16, color: Palette.emerald[600]),
                    if (mine && !isKey) Icon(LucideIcons.x, size: 16, color: Palette.rose[600]),
                    if (mine) const AppText('You', variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              );
            }),
          if (q.explanation != null && q.explanation!.trim().isNotEmpty)
            Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
              child: AppText('Solution: ${q.explanation}', variant: TextVariant.small),
            ),
        ],
      ),
    );
  }
}
