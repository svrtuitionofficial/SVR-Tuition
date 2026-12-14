// Dashboard entry points for v4.0 Learning. The lead drops these into the student / tutor dashboards:
//   StudentProgressCard()   → student dashboard "Your progress" (opens /student/insights)
//   SyllabusBehindCard()    → tutor dashboard "Syllabus behind" (opens /tutor/syllabus; renders nothing when on schedule)
// Both render nothing until the migration is applied or on error, so they never put an error on a dashboard.
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/my_batches.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'insights_model.dart';
import 'learning_widgets.dart';

/// `learning_student_insights` for one student — shared by the Insights screen and [StudentProgressCard]
/// (same cache key, so opening Insights from the dashboard is instant).
AsyncData<Map<String, dynamic>> useStudentInsights(String? studentId) => useAsyncData<Map<String, dynamic>>(
      () async => Map<String, dynamic>.from(await supabase.rpc('learning_student_insights', params: {'p_student_id': studentId}) as Map),
      cacheKey: 'learning-insights:$studentId',
      keys: [studentId],
      enabled: studentId != null && studentId.isNotEmpty,
      encode: (m) => m,
      decode: (j) => Map<String, dynamic>.from(j as Map),
    );

class StudentProgressCard extends HookConsumerWidget {
  const StudentProgressCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(userIdProvider);
    final data = useStudentInsights(uid);
    final raw = data.data;
    if (raw == null || raw['student_id'] != uid) return const SizedBox.shrink();
    final d = useMemoized(
      () => raw['student_id'] != uid ? null : buildInsights(raw, todayIST()),
      [raw, uid],
    );
    if (d == null || (d.exams.isEmpty && d.mastery.isEmpty)) return const SizedBox.shrink();
    final p = d.prediction;
    final up = p != null && p.samples >= 2 && p.slope >= 1, down = p != null && p.samples >= 2 && p.slope <= -1;
    return RepaintBoundary(
      child: AppCard(
        onTap: () => context.push('/student/insights'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.chartLine, size: 18, color: c.primary),
              const Expanded(child: AppText('Your progress', variant: TextVariant.subheading)),
              Icon(LucideIcons.chevronRight, size: 18, color: c.mutedForeground),
            ],
          ),
          Wrap(
            spacing: Spacing.md,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (d.recentAverage != null) AppText('${d.recentAverage!.round()}% avg', variant: TextVariant.heading),
              if (up || down)
                AppBadge(
                  label: '${up ? '+' : ''}${p.slope.round()} / test',
                  tone: up ? BadgeTone.success : BadgeTone.destructive,
                  icon: Icon(up ? LucideIcons.trendingUp : LucideIcons.trendingDown, size: 12, color: up ? Palette.emerald[600] : Palette.rose[600]),
                ),
              if (p != null) AppText('Next: ${p.next.low.round()}–${p.next.high.round()}%', variant: TextVariant.small, tone: TextTone.muted),
              if (d.last != null) AppText('Rank #${d.last!.rank}/${d.last!.classSize}', variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
          if (d.tips.isNotEmpty) AppText(d.tips.first, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
      ),
    );
  }
}

class SyllabusBehindCard extends HookConsumerWidget {
  const SyllabusBehindCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(userIdProvider) ?? '';
    final data = useAsyncData<List<Map<String, dynamic>>>(
      () async {
        final links = await tutorBatchLinkRows(uid);
        final ids = [for (final l in links) '${l['batch_id']}'];
        if (ids.isEmpty) return const [];
        return await supabase
            .from('syllabus_chapters')
            .select('id, title, planned_end, batch:batches(name)')
            .inFilter('batch_id', ids)
            .isFilter('covered_at', null)
            .lt('planned_end', getTodayIST())
            .order('planned_end')
            .limit(200);
      },
      cacheKey: 'syllabus-behind:$uid',
      keys: [uid],
      enabled: uid.isNotEmpty,
      encode: (l) => l,
      decode: (j) => [for (final r in j as List) Map<String, dynamic>.from(r as Map)],
    );
    final rows = data.data ?? const [];
    if (rows.isEmpty) return const SizedBox.shrink();
    final batches = <String>{for (final r in rows) '${(r['batch'] as Map?)?['name'] ?? 'Batch'}'};
    final oldest = rows.first;
    return AppCard(
      onTap: () => context.push('/tutor/syllabus'),
      borderColor: Palette.amber[300],
      child: Row(
        spacing: Spacing.md,
        children: [
          Icon(LucideIcons.triangleAlert, size: 22, color: Palette.amber[600]),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                AppText('Syllabus behind: ${rows.length} chapter${rows.length == 1 ? '' : 's'}', variant: TextVariant.subheading),
                AppText(
                  '${batches.take(3).join(', ')}${batches.length > 3 ? ' +${batches.length - 3}' : ''} · oldest "${oldest['title']}" was due ${shortDate(oldest['planned_end'] as String?)}',
                  variant: TextVariant.small,
                  tone: TextTone.muted,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Icon(LucideIcons.chevronRight, size: 18, color: Palette.amber[600]),
        ],
      ),
    );
  }
}
