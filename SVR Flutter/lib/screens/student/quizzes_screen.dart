import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../models/functions.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

String _num(double v) => v == v.roundToDouble() ? v.round().toString() : v.toString();

class StudentQuizzesScreen extends HookConsumerWidget {
  const StudentQuizzesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final res = useAsyncData<List<StudentQuiz>>(
      () async {
        final rows = await supabase.rpc('student_quizzes');
        return (rows as List? ?? const []).whereType<Map>().map((m) => StudentQuiz.fromJson(Map<String, dynamic>.from(m))).toList();
      },
      cacheKey: 'student-quizzes:$uid',
      keys: [uid],
      encode: (v) => v.map((q) => q.toJson()).toList(),
      decode: (j) => (j as List).whereType<Map>().map((m) => StudentQuiz.fromJson(Map<String, dynamic>.from(m))).toList(),
    );
    final data = res.data;
    final open = useMemoized(() => (data ?? const <StudentQuiz>[]).where((q) => q.submittedAt == null).toList(), [data]);
    final done = useMemoized(() => (data ?? const <StudentQuiz>[]).where((q) => q.submittedAt != null).toList(), [data]);
    // Completed quizzes only ever grow: mount a page at a time.
    final doneRows = useWindowed(done);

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
      return Semantics(
        button: true,
        label: q.title,
        child: Tap(
          onTap: () => context.push('/student/quizzes/${q.id}'),
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.xl), boxShadow: Shadows.card),
            child: Row(
              spacing: Spacing.md,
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
        onRefresh: res.refresh,
        refreshing: res.refreshing,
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
                        statPill(isDark ? const Color.fromRGBO(139, 92, 246, 0.15) : const Color(0xfff5f3ff), Palette.violet[500]!, '${open.length} Pending', Palette.violet[isDark ? 300 : 700]!),
                        statPill(isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : const Color(0xffecfdf5), Palette.emerald[500]!, '${done.length} Completed', Palette.emerald[isDark ? 300 : 700]!),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (res.loading && data == null)
              const SkeletonList(count: 3)
            else if (res.error != null && data == null)
              ErrorState(error: res.error, onRetry: res.refetch)
            else if ((data ?? const []).isEmpty)
              EmptyState(title: 'No quizzes available', description: 'Batch quizzes will appear here when assigned by your tutor.', icon: Icon(LucideIcons.listChecks, size: 26, color: c.mutedForeground))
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
                        sectionHead('TO ATTEMPT', AppBadge(label: '${open.length}', tone: open.isNotEmpty ? BadgeTone.violet : BadgeTone.success)),
                        if (open.isNotEmpty)
                          for (final q in open) KeyedSubtree(key: ValueKey(q.id), child: quizCard(q))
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
                  if (done.isNotEmpty)
                    Reveal(
                      delay: 80,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.sm,
                        children: [
                          sectionHead('COMPLETED', AppBadge(label: '${done.length}')),
                          for (final q in doneRows.visible) KeyedSubtree(key: ValueKey(q.id), child: quizCard(q)),
                          ShowMore(remaining: doneRows.remaining, pageSize: doneRows.pageSize, onTap: doneRows.showMore),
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
