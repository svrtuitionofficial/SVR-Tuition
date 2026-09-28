import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/device_profile.dart';
import '../../lib/revision_quiz_api.dart';
import '../../models/functions.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'mistakes_screen.dart' show useMistakeNotebook;
import 'paging/paged_by_ids.dart';
import 'paging/paged_show_more.dart';

String _num(double v) => v == v.roundToDouble() ? v.round().toString() : v.toString();

/// Quiz ids, newest first, split by "to attempt" / "completed": the two header counts and the order. The
/// cards themselves load a page at a time.
typedef _QuizIndex = ({List<String> open, List<String> done});

Future<_QuizIndex> _loadIndex() async {
  final rows = await fetchAllRows(
    (from, to) => supabase.rpc('student_quizzes').select('id, submitted_at, created_at').order('created_at', ascending: false).order('id').range(from, to),
  );
  return (open: [for (final r in rows) if (r['submitted_at'] == null) r['id'] as String], done: [for (final r in rows) if (r['submitted_at'] != null) r['id'] as String]);
}

Future<List<StudentQuiz>> _loadQuizzes(List<String> ids) async {
  final rows = await supabase.rpc('student_quizzes').inFilter('id', ids);
  return (rows as List? ?? const []).whereType<Map>().map((m) => StudentQuiz.fromJson(Map<String, dynamic>.from(m))).toList();
}

StudentQuiz _decodeQuiz(Object? j) => StudentQuiz.fromJson(Map<String, dynamic>.from(j as Map));

class StudentQuizzesScreen extends HookConsumerWidget {
  const StudentQuizzesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final res = useAsyncData<_QuizIndex>(
      _loadIndex,
      cacheKey: 'student-quizzes-index:$uid',
      keys: [uid],
      encode: (v) => {'open': v.open, 'done': v.done},
      decode: (j) => (open: List<String>.from((j as Map)['open'] as List), done: List<String>.from(j['done'] as List)),
    );
    final index = res.data;
    final openIds = index?.open ?? const <String>[];
    final doneIds = index?.done ?? const <String>[];
    final openQ = usePagedByIds<StudentQuiz>(openIds, _loadQuizzes, idOf: (q) => q.id, cacheKey: 'student-quizzes:$uid:open', keys: [uid], enabled: openIds.isNotEmpty, decodeItem: _decodeQuiz, encodeItem: (q) => q.toJson());
    final doneQ = usePagedByIds<StudentQuiz>(doneIds, _loadQuizzes, idOf: (q) => q.id, cacheKey: 'student-quizzes:$uid:done', keys: [uid], enabled: doneIds.isNotEmpty, decodeItem: _decodeQuiz, encodeItem: (q) => q.toJson());
    // Mistake notebook entry: only once something has been submitted (it reads submitted quizzes only).
    final mistakes = useMistakeNotebook(uid, enabled: doneIds.isNotEmpty);
    Future<void> refreshAll() => Future.wait([res.refresh(), openQ.refresh(), doneQ.refresh()]);
    // Weekly revision quiz: ask the backend to build this week's once its slot has passed (no-op otherwise).
    // Also on resume / return from an attempt, since the screen can stay mounted across the slot time.
    // Each call is a serverless invocation: resume / return-from-attempt re-checks at most every 10 minutes
    // (the slot is weekly), the first open always checks.
    final lastEnsure = useRef<DateTime?>(null);
    void ensure() {
      final now = DateTime.now();
      if (lastEnsure.value != null && now.difference(lastEnsure.value!) < const Duration(minutes: 10)) return;
      lastEnsure.value = now;
      ensureRevisionQuizzes().then((n) {
        // A new quiz changes the index; the open list follows it by itself.
        if (n > 0 && context.mounted) res.refetch();
      });
    }

    useEffect(() {
      ensure();
      return null;
    }, [uid]);
    useOnAppResume(ensure);
    useRouteRefocus(ensure);
    final data = index;
    // A card follows what its own row says: a quiz submitted a moment ago sits under "Completed" even
    // before the index has been re-read.
    final open = useMemoized(() => [...openQ.items, ...doneQ.items].where((q) => q.submittedAt == null).toList(), [openQ.items, doneQ.items]);
    final done = useMemoized(() => [...openQ.items, ...doneQ.items].where((q) => q.submittedAt != null).toList(), [openQ.items, doneQ.items]);
    // Both lists still waiting for their first page (nothing cached): one skeleton instead of two empty sections.
    final firstLoad = open.isEmpty && done.isEmpty && (openQ.loading || doneQ.loading);
    final rowsError = open.isEmpty && done.isEmpty ? (openQ.error ?? doneQ.error) : null;

    Widget statPill(Color bg, Color dotColor, String label, Color fg) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
              Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.2, color: fg)),
            ],
          ),
        );

    Widget sectionHead(String title, Widget badge) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [AppText(title, variant: TextVariant.label, fontSize: 11, fontWeight: FontWeight.w800, style: const TextStyle(letterSpacing: 1.2)), badge],
          ),
        );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Quizzes'),
      body: AppScreen(
        onRefresh: refreshAll,
        refreshing: res.refreshing || openQ.refreshing || doneQ.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            // Sleek header with stat pills (pills wrap under the title on narrow phones)
            Reveal(
              child: Padding(
                padding: const EdgeInsets.only(bottom: Spacing.xs),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Spacing.sm,
                  runSpacing: Spacing.sm,
                  children: [
                    const AppText('Quizzes', variant: TextVariant.title, fontWeight: FontWeight.w800, fontSize: 22, maxLines: 1),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        statPill(isDark ? const Color.fromRGBO(139, 92, 246, 0.15) : const Color(0xfff5f3ff), Palette.violet[500]!, '${openIds.length} Pending', Palette.violet[isDark ? 300 : 700]!),
                        statPill(isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : const Color(0xffecfdf5), Palette.emerald[500]!, '${doneIds.length} Completed', Palette.emerald[isDark ? 300 : 700]!),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (doneIds.isNotEmpty)
              Reveal(
                delay: 20,
                child: Semantics(
                  button: true,
                  label: 'Open mistake notebook',
                  child: Tap(
                    onTap: () => context.push('/student/mistakes'),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: kTouchTarget),
                      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(244, 63, 94, 0.1) : const Color(0xfffff1f2),
                        border: Border.all(color: isDark ? const Color.fromRGBO(244, 63, 94, 0.3) : const Color(0xfffecdd3)),
                        borderRadius: BorderRadius.circular(Radii.xl),
                      ),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Icon(LucideIcons.notebookPen, size: 18, color: Palette.rose[isDark ? 400 : 600]),
                          Expanded(
                            child: AppText(
                              mistakes.data == null ? 'Mistake notebook' : 'Mistake notebook (${mistakes.data!.length})',
                              variant: TextVariant.label,
                              color: Palette.rose[isDark ? 300 : 700],
                              maxLines: 2,
                            ),
                          ),
                          Flexible(child: AppText('Review & retry', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                          Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if ((res.loading && data == null) || firstLoad)
              const SkeletonList(count: 3)
            else if (res.error != null && data == null)
              ErrorState(error: res.error, onRetry: res.refetch)
            else if (rowsError != null)
              ErrorState(error: rowsError, onRetry: refreshAll)
            else if (openIds.isEmpty && doneIds.isEmpty)
              EmptyState(
                title: 'No quizzes available',
                description: 'Batch quizzes will appear here when assigned by your tutor. Meanwhile, revise from your class materials.',
                icon: Icon(LucideIcons.listChecks, size: 26, color: c.mutedForeground),
                action: () => context.push('/student/materials'),
                actionLabel: 'Open class materials',
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.lg,
                children: [
                  // Section 1: to attempt
                  Reveal(
                    delay: 40,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Spacing.sm,
                      children: [
                        sectionHead('TO ATTEMPT', AppBadge(label: '${openIds.length}', tone: openIds.isNotEmpty ? BadgeTone.violet : BadgeTone.success)),
                        if (open.isNotEmpty) ...[
                          for (final q in open) StudentQuizCard(key: ValueKey(q.id), quiz: q),
                          PagedShowMore(data: openQ, total: openIds.length),
                        ] else if (openIds.isNotEmpty)
                          // Rows of this section still loading (the other section painted from its cache).
                          openQ.error != null ? ErrorState(error: openQ.error, onRetry: openQ.refetch) : const SkeletonList(count: 1)
                        else
                          Container(
                            padding: const EdgeInsets.all(Spacing.md),
                            decoration: BoxDecoration(
                              color: isDark ? const Color.fromRGBO(16, 185, 129, 0.08) : const Color(0xfff0fdf4),
                              border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!),
                              borderRadius: BorderRadius.circular(Radii.xl),
                            ),
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Icon(LucideIcons.circleCheck, size: 18, color: Palette.emerald[600]),
                                Text('All quizzes completed!', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Palette.emerald[isDark ? 300 : 700])),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Section 2: completed
                  if (doneIds.isNotEmpty)
                    Reveal(
                      delay: 80,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.sm,
                        children: [
                          sectionHead('COMPLETED', AppBadge(label: '${doneIds.length}')),
                          for (final q in done) StudentQuizCard(key: ValueKey(q.id), quiz: q),
                          if (done.isEmpty) doneQ.error != null ? ErrorState(error: doneQ.error, onRetry: doneQ.refetch) : const SkeletonList(count: 1),
                          PagedShowMore(data: doneQ, total: doneIds.length),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// One quiz: title, size chips and either the score or the Start / Resume pill.
class StudentQuizCard extends ConsumerWidget {
  final StudentQuiz quiz;
  const StudentQuizCard({super.key, required this.quiz});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));

    Widget microChip(List<Widget> children) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100], borderRadius: BorderRadius.circular(Radii.sm)),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: children),
        );

    Widget actionPill(String label, Color bg) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Text(label, style: const TextStyle(color: Palette.white, fontWeight: FontWeight.w700, fontSize: 12)),
              const Icon(LucideIcons.arrowRight, size: 12, color: Palette.white),
            ],
          ),
        );

    Widget quizCard(StudentQuiz q) {
      final isDone = q.submittedAt != null;
      final pct = isDone && q.maxScore > 0 ? (((q.score ?? 0) / q.maxScore) * 100).round() : null;
      final pass = (pct ?? 0) >= 40;
      final accent = !isDone
          ? Palette.violet[isDark ? 400 : 600]!
          : pass
              ? Palette.emerald[600]!
              : Palette.rose[600]!;
      final chipStyle = TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.mutedForeground);
      // A score pill beside the details leaves them ~30 dp on a narrow phone at large text: it drops below.
      final below = isDone && MediaQuery.sizeOf(context).width < 400 && MediaQuery.textScalerOf(context).scale(1) > 1.2;
      Widget stack({required List<Widget> children}) => !below
          ? Row(spacing: Spacing.md, children: children)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Row(spacing: Spacing.md, children: children.sublist(0, 2)),
                Align(alignment: Alignment.centerRight, child: children.last),
              ],
            );
      return Semantics(
        button: true,
        label: q.title,
        child: Tap(
          onTap: () => context.push('/student/quizzes/${q.id}'),
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.xl), boxShadow: shadows ? Shadows.card : null),
            child: stack(
              children: [
                // Left icon badge
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: isDone
                        ? pass
                            ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : const Color(0xffecfdf5))
                            : (isDark ? const Color.fromRGBO(244, 63, 94, 0.15) : const Color(0xfffff1f2))
                        : (isDark ? const Color.fromRGBO(139, 92, 246, 0.15) : const Color(0xfff5f3ff)),
                    borderRadius: BorderRadius.circular(Radii.lg),
                  ),
                  child: Center(child: Icon(isDone ? LucideIcons.trophy : LucideIcons.listChecks, size: 19, color: accent)),
                ),
                // Center details
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      AppText(q.title, variant: TextVariant.subheading, maxLines: 1, fontWeight: FontWeight.w700, fontSize: 15),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          microChip([Text('${q.questionCount} Qs', style: chipStyle)]),
                          microChip([Icon(LucideIcons.clock, size: 10, color: c.mutedForeground), Text('${q.durationMinutes}m', style: chipStyle)]),
                          microChip([Text('${q.maxScore} pts', style: chipStyle)]),
                          if (isRevisionQuiz(q.title)) const AppBadge(label: 'Revision', tone: BadgeTone.violet),
                        ],
                      ),
                    ],
                  ),
                ),
                // Right action / status
                if (isDone)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 2,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: pass ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : const Color(0xffecfdf5)) : (isDark ? const Color.fromRGBO(244, 63, 94, 0.2) : const Color(0xfffff1f2)),
                          border: Border.all(color: pass ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.4) : const Color(0xffa7f3d0)) : (isDark ? const Color.fromRGBO(244, 63, 94, 0.4) : const Color(0xfffecdd3))),
                          borderRadius: BorderRadius.circular(Radii.full),
                        ),
                        child: Text('${_num(q.score ?? 0)}/${q.maxScore} ($pct%)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: pass ? Palette.emerald[600] : Palette.rose[600])),
                      ),
                      if (q.timedOut) AppText('Time ended', variant: TextVariant.small, color: Palette.rose[600], fontWeight: FontWeight.w600),
                    ],
                  )
                else if (q.startedAt != null)
                  actionPill('Resume', Palette.amber[600]!)
                else
                  actionPill('Start', Palette.violet[600]!),
              ],
            ),
          ),
        ),
      );
    }

    return quizCard(quiz);
  }
}
