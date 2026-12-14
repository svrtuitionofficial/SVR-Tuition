import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/haptics.dart';
import '../../models/json_helpers.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../learning/learning_data.dart';
import '../learning/learning_logic.dart';
import '../learning/learning_widgets.dart';
import '../learning/mastery_heatmap.dart';
import '../learning/tag_tests_screen.dart';
import 'components/question_bank_sheet.dart' show parseBankQuestion;
import 'notify.dart';

/// T4 Topic Mastery — batch → students × chapters heatmap (marks + quiz/mock per-question correctness), weakest first,
/// class-average row; select weak cells → one practice quiz from chapter-tagged questions to those students.
class TopicMasteryScreen extends HookConsumerWidget {
  const TopicMasteryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final role = ref.watch(roleProvider);
    final batches = useAsyncData<List<BatchLite>>(
      () => fetchStaffBatches(uid, role),
      cacheKey: 'learning-staff-batches:$uid',
      keys: [uid, role],
      enabled: uid.isNotEmpty,
      encode: (l) => [for (final b in l) b.toJson()],
      decode: decodeBatches,
    );
    final batchId = useState<String?>(null);
    final list = batches.data ?? const <BatchLite>[];
    final batch = list.where((b) => b.id == batchId.value).firstOrNull ?? list.firstOrNull;

    final gridData = useAsyncData<({String batchId, MasteryGrid grid})>(
      () async {
        final id = batch!.id;
        final raw = await supabase.rpc('learning_batch_mastery', params: {'p_batch_id': id});
        return (batchId: id, grid: parseMasteryGrid(Map<String, dynamic>.from(raw as Map)));
      },
      keys: [batch?.id],
      enabled: batch != null,
    );
    // Never show (or select from) the previous batch's grid while the new one loads.
    final current = gridData.data?.batchId == batch?.id ? gridData.data?.grid : null;
    final weakestFirst = useState(true);
    final selected = useState<Set<String>>(const {});
    useEffect(() {
      selected.value = const {};
      return null;
    }, [batch?.id]);

    final shown = useMemoized(() => current == null ? null : (weakestFirst.value ? current.sortedWeakestFirst() : current), [current, weakestFirst.value]);

    void toggle(String key) {
      haptics.selection();
      selected.value = selected.value.contains(key) ? ({...selected.value}..remove(key)) : {...selected.value, key};
    }

    Future<void> onCell(MasteryStudent s, MasteryChapter ch) async {
      final key = cellKey(s.id, ch.id);
      if (selected.value.isNotEmpty) {
        toggle(key);
        return;
      }
      final cell = current?.cell(s.id, ch.id);
      await showAppSheet<void>(
        context,
        title: s.name,
        subtitle: ch.label,
        builder: (ctx) => _CellSheet(
          pct: cell?.pct,
          earned: cell?.earned,
          possible: cell?.possible,
          onSelect: () {
            Navigator.of(ctx).pop();
            toggle(key);
          },
        ),
      );
    }

    Future<void> onChapter(MasteryChapter ch) async {
      final g = current;
      if (g == null) return;
      final weak = [
        for (final s in g.students)
          if ((g.cell(s.id, ch.id)?.pct ?? 101) < kWeakPct) (s: s, pct: g.cell(s.id, ch.id)!.pct),
      ]..sort((a, b) => a.pct.compareTo(b.pct));
      await showAppSheet<void>(
        context,
        title: ch.label,
        subtitle: ch.covered ? 'Covered in class' : 'Not marked covered yet',
        builder: (ctx) => _ChapterSheet(
          average: g.chapterAverage(ch.id),
          withData: g.students.where((s) => g.cell(s.id, ch.id) != null).length,
          total: g.students.length,
          weak: weak,
          onSelectWeak: weak.isEmpty
              ? null
              : () {
                  Navigator.of(ctx).pop();
                  selected.value = {...selected.value, for (final w in weak) cellKey(w.s.id, ch.id)};
                },
        ),
      );
    }

    Future<void> assignPractice() async {
      final g = current;
      if (g == null || batch == null || selected.value.isEmpty) return;
      final studentIds = <String>{}, chapterIds = <String>{};
      for (final k in selected.value) {
        final parts = k.split('|');
        studentIds.add(parts[0]);
        chapterIds.add(parts[1]);
      }
      final chapters = [for (final ch in g.chapters) if (chapterIds.contains(ch.id)) ch];
      final students = [for (final s in g.students) if (studentIds.contains(s.id)) s];
      final sent = await showAppSheet<bool>(
        context,
        title: 'Assign practice',
        subtitle: '${students.length} student${students.length == 1 ? '' : 's'} · ${chapters.length} chapter${chapters.length == 1 ? '' : 's'}',
        builder: (_) => _PracticeSheet(batch: batch, uid: uid, chapters: chapters, students: students),
      );
      if (sent == true && context.mounted) selected.value = const {};
    }

    Future<void> openTagging() async {
      if (batch == null) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TagTestsScreen(batch: batch)));
      if (context.mounted) await gridData.refetch();
    }

    Widget content() {
      if (batches.error != null && batches.data == null) return ErrorState(error: batches.error, onRetry: batches.refetch);
      if (batches.data == null) return const SkeletonList(count: 3);
      if (list.isEmpty) return EmptyState(title: 'No active batches', icon: Icon(LucideIcons.layoutGrid, size: 26, color: c.mutedForeground));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppSelect<String>(
            label: 'Batch',
            value: batch?.id,
            options: [for (final b in list) SelectOption(value: b.id, label: b.label)],
            onChanged: (v) => batchId.value = v,
            searchable: list.length > 8,
          ),
          if (gridData.error != null && current == null)
            isMissingSchema(gridData.error)
                ? SetupNeededState(migration: kLearningMigration, feature: 'Topic Mastery', onRetry: gridData.refetch)
                : ErrorState(error: gridData.error, onRetry: gridData.refetch)
          else if (shown == null)
            const SkeletonCard(lines: 6)
          else
            TopicMasteryView(
              grid: shown,
              weakestFirst: weakestFirst.value,
              onSort: (v) => weakestFirst.value = v,
              selected: selected.value,
              onCellTap: onCell,
              onChapterTap: onChapter,
              onTagTests: openTagging,
              onAddSyllabus: () => context.push('/tutor/syllabus'),
            ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Topic Mastery', actions: [
        AppIconButton(label: 'Tag tests with chapters', onPressed: batch == null ? null : openTagging, icon: Icon(LucideIcons.tags, size: 20, color: c.foreground)),
      ]),
      body: AppScreen(
        onRefresh: () async {
          await batches.refresh();
          await gridData.refresh();
        },
        child: content(),
      ),
      bottomNavigationBar: selected.value.isEmpty
          ? null
          : _SelectionBar(count: selected.value.length, onClear: () => selected.value = const {}, onAssign: assignPractice),
    );
  }
}

class TopicMasteryView extends ConsumerWidget {
  final MasteryGrid grid;
  final bool weakestFirst;
  final ValueChanged<bool> onSort;
  final Set<String> selected;
  final void Function(MasteryStudent, MasteryChapter) onCellTap;
  final ValueChanged<MasteryChapter> onChapterTap;
  final VoidCallback onTagTests;
  final VoidCallback onAddSyllabus;
  const TopicMasteryView({
    super.key,
    required this.grid,
    required this.weakestFirst,
    required this.onSort,
    required this.selected,
    required this.onCellTap,
    required this.onChapterTap,
    required this.onTagTests,
    required this.onAddSyllabus,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    if (grid.chapters.isEmpty) {
      return EmptyState(
        title: 'No syllabus for this batch',
        description: 'Mastery is tracked per chapter. Add the chapter list in Syllabus Tracker, then tag exams and quiz questions.',
        icon: Icon(LucideIcons.listTodo, size: 26, color: c.mutedForeground),
        action: onAddSyllabus,
        actionLabel: 'Open Syllabus Tracker',
      );
    }
    if (grid.students.isEmpty) {
      return EmptyState(title: 'No students enrolled', icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground));
    }
    final weakCells = [
      for (final s in grid.students)
        for (final ch in grid.chapters)
          if ((grid.cell(s.id, ch.id)?.pct ?? 101) < kWeakPct) 1,
    ].length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (!grid.hasData)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                const AppText('No tagged results yet', variant: TextVariant.subheading),
                const AppText(
                  'Tag exams and quiz questions with chapters. Mastery fills in from marks, quiz answers and mock tests.',
                  variant: TextVariant.small,
                  tone: TextTone.muted,
                ),
                AppButton(title: 'Tag tests', variant: ButtonVariant.outline, onPressed: onTagTests, icon: Icon(LucideIcons.tags, size: 16, color: c.foreground)),
              ],
            ),
          ),
        Segmented<bool>(
          value: weakestFirst,
          onChanged: onSort,
          options: const [SegmentOption(value: true, label: 'Weakest first'), SegmentOption(value: false, label: 'Syllabus order')],
        ),
        Wrap(
          spacing: Spacing.md,
          runSpacing: 6,
          children: [
            LegendDot(color: masteryColor(20)!, label: '< 40%'),
            LegendDot(color: masteryColor(50)!, label: '40–59%'),
            LegendDot(color: masteryColor(70)!, label: '60–74%'),
            LegendDot(color: masteryColor(90)!, label: '75%+'),
            LegendDot(color: c.muted, label: 'No data'),
          ],
        ),
        AppText(
          selected.isEmpty
              ? (weakCells == 0 ? 'Tap a cell for details. Tap a chapter to select its weak students.' : '$weakCells weak cell${weakCells == 1 ? '' : 's'} (< ${kWeakPct.round()}%). Tap a chapter to select its weak students, or tap a cell → Select.')
              : 'Tap cells to add or remove them, then Assign practice.',
          variant: TextVariant.small,
          tone: TextTone.muted,
        ),
        AppCard(
          padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.sm, Spacing.md),
          child: MasteryHeatmap(grid: grid, selected: selected, onCellTap: onCellTap, onChapterTap: onChapterTap),
        ),
      ],
    );
  }
}

class _SelectionBar extends ConsumerWidget {
  final int count;
  final VoidCallback onClear;
  final VoidCallback onAssign;
  const _SelectionBar({required this.count, required this.onClear, required this.onAssign});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Material(
      color: c.card,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText('$count selected', variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
              AppButton(title: 'Clear', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: onClear),
              AppButton(title: 'Assign practice', size: ButtonSize.sm, onPressed: onAssign, icon: const Icon(LucideIcons.send, size: 15, color: Palette.white)),
            ],
          ),
        ),
      ),
    );
  }
}

class _CellSheet extends ConsumerWidget {
  final double? pct;
  final double? earned;
  final double? possible;
  final VoidCallback onSelect;
  const _CellSheet({this.pct, this.earned, this.possible, required this.onSelect});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (pct == null)
          const AppText('No tagged marks or questions for this chapter yet.', tone: TextTone.muted)
        else ...[
          Row(
            spacing: Spacing.md,
            children: [
              AppText('${pct!.round()}%', variant: TextVariant.display, color: masteryColor(pct)),
              Expanded(child: AppText('${fmtNum(earned!)} of ${fmtNum(possible!)} marks across tagged exams, quizzes and mock tests', variant: TextVariant.small, tone: TextTone.muted)),
            ],
          ),
          LearningProgressBar(value: pct! / 100, color: masteryColor(pct)),
        ],
        AppButton(title: 'Select for practice', variant: ButtonVariant.outline, onPressed: onSelect, icon: Icon(LucideIcons.circleCheck, size: 16, color: c.foreground), fullWidth: true),
      ],
    );
  }
}

class _ChapterSheet extends ConsumerWidget {
  final double? average;
  final int withData;
  final int total;
  final List<({MasteryStudent s, double pct})> weak;
  final VoidCallback? onSelectWeak;
  const _ChapterSheet({required this.average, required this.withData, required this.total, required this.weak, required this.onSelectWeak});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        StatGrid(children: [
          StatTile(label: 'Class average', value: average == null ? '—' : '${average!.round()}%', color: masteryColor(average)),
          StatTile(label: 'Students with data', value: '$withData/$total'),
        ]),
        AppText(weak.isEmpty ? 'No student is below ${kWeakPct.round()}% here.' : '${weak.length} below ${kWeakPct.round()}%', variant: TextVariant.label),
        for (final w in weak.take(12)) MasteryBarRow(title: w.s.name, pct: w.pct),
        if (weak.length > 12) AppText('+${weak.length - 12} more', variant: TextVariant.small, tone: TextTone.muted),
        if (onSelectWeak != null)
          AppButton(
            title: 'Select ${weak.length} weak student${weak.length == 1 ? '' : 's'}',
            onPressed: onSelectWeak,
            icon: const Icon(LucideIcons.circleCheck, size: 16, color: Palette.white),
            fullWidth: true,
          )
        else
          Icon(LucideIcons.award, size: 28, color: c.mutedForeground),
      ],
    );
  }
}

class _PracticeSheet extends HookConsumerWidget {
  final BatchLite batch;
  final String uid;
  final List<MasteryChapter> chapters;
  final List<MasteryStudent> students;
  const _PracticeSheet({required this.batch, required this.uid, required this.chapters, required this.students});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final count = useState(10);
    final sending = useState(false);
    final pool = useMemoized(() async {
      final raw = await supabase.rpc('learning_practice_pool', params: {'p_chapter_ids': [for (final ch in chapters) ch.id], 'p_limit': 200});
      return [
        for (final q in asList(raw) ?? const [])
          if (q is Map && parseBankQuestion(q) != null) (q: parseBankQuestion(q)!, chapterId: q['chapter_id'] as String?),
      ];
    }, [chapters]);
    final snap = useFuture(pool);
    final available = snap.data?.length ?? 0;
    final n = min(count.value, available);
    final minutes = max(5, (n * 1.5).ceil());
    final title = 'Practice: ${chapters.map((x) => x.title).join(', ')}';
    final safeTitle = title.length > 90 ? '${title.substring(0, 87)}…' : title;

    Future<void> send() async {
      final poolData = snap.data;
      if (poolData == null || poolData.isEmpty) {
        toast.error('No practice questions available');
        return;
      }
      final picked = (List.of(poolData)..shuffle(Random())).take(n).toList();
      final ok = await confirm(
        context,
        'Send a $n-question practice quiz ($minutes min) to ${students.length} student${students.length == 1 ? '' : 's'}? They get a notification now.',
        title: 'Assign practice',
        confirmLabel: 'Send',
      );
      if (!ok || !context.mounted) return;
      sending.value = true;
      try {
        final created = await supabase
            .from('quizzes')
            .insert({
              'batch_id': batch.id,
              'title': safeTitle,
              'description': 'Practice on weak chapters',
              'questions': [
                for (final p in picked) {...p.q.toJson(), 'chapter_id': ?p.chapterId},
              ],
              'duration_minutes': minutes,
              'created_by': uid,
              'student_ids': [for (final s in students) s.id],
            })
            .select('id')
            .single();
        var notified = true;
        try {
          await notifyStudents([for (final s in students) s.id], {
            'title': 'Practice quiz: ${chapters.length == 1 ? chapters.first.title : '${chapters.length} chapters'}',
            'message': '$n questions · $minutes min — focused on chapters you can improve',
            'type': 'test',
            'priority': 'normal',
            'relatedId': created['id'],
            'link': '/student/quizzes/${created['id']}',
          });
        } catch (_) {
          notified = false;
        }
        if (!context.mounted) return;
        haptics.successPattern();
        toast.success('Practice quiz sent to ${students.length} student${students.length == 1 ? '' : 's'}', notified ? null : 'The quiz is assigned, but the notification could not be sent.');
        Navigator.of(context).pop(true);
      } catch (e) {
        if (context.mounted) toast.error('Could not create the practice quiz', errorMessage(e));
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(spacing: 6, runSpacing: 6, children: [for (final ch in chapters) AppBadge(label: ch.label, tone: BadgeTone.primary)]),
        AppText(students.map((s) => s.name).join(', '), variant: TextVariant.small, tone: TextTone.muted, maxLines: 3, overflow: TextOverflow.ellipsis),
        if (snap.connectionState == ConnectionState.waiting)
          const SkeletonList(count: 1, lines: 2)
        else if (snap.hasError)
          AppText(isMissingSchema(snap.error) ? 'Practice quizzes need $kLearningMigration — ask the admin to run it.' : errorMessage(snap.error!), tone: TextTone.destructive)
        else if (available == 0)
          AppCard(
            color: Palette.amber[50],
            borderColor: Palette.amber[300],
            child: AppText(
              'No questions are tagged with these chapters yet. Tag quiz questions with chapters (Tag tests), or create a quiz for them in Quiz Builder.',
              color: Palette.amber[800],
            ),
          )
        else ...[
          AppText('$available tagged question${available == 1 ? '' : 's'} available', variant: TextVariant.label),
          Segmented<int>(
            value: count.value,
            onChanged: (v) => count.value = v,
            options: const [SegmentOption(value: 5, label: '5 Qs'), SegmentOption(value: 10, label: '10 Qs'), SegmentOption(value: 15, label: '15 Qs'), SegmentOption(value: 20, label: '20 Qs')],
          ),
          if (available < count.value)
            AppText('Only $available available — the quiz will have $available question${available == 1 ? '' : 's'}.', variant: TextVariant.small, tone: TextTone.warning),
          AppText('$n questions · $minutes min · results land in Results and update mastery', variant: TextVariant.small, tone: TextTone.muted),
          AppButton(
            title: sending.value ? 'Sending…' : 'Send to ${students.length} student${students.length == 1 ? '' : 's'}',
            onPressed: sending.value || n == 0 ? null : send,
            loading: sending.value,
            fullWidth: true,
            icon: const Icon(LucideIcons.send, size: 16, color: Palette.white),
          ),
        ],
        if (available == 0 && !snap.hasError && snap.connectionState != ConnectionState.waiting)
          AppText('Tip: the mastery colours still guide your next class revision.', variant: TextVariant.small, color: c.mutedForeground),
      ],
    );
  }
}
