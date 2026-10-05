import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../learning/batch_syllabus_screen.dart';
import '../learning/learning_data.dart';
import '../learning/learning_logic.dart';
import '../learning/learning_widgets.dart';

class SyllabusOverview {
  final List<BatchLite> batches;
  final Map<String, List<SyllabusChapter>> chapters;
  const SyllabusOverview(this.batches, this.chapters);

  Map<String, dynamic> toJson() => {
        'batches': [for (final b in batches) b.toJson()],
        'chapters': {for (final e in chapters.entries) e.key: [for (final c in e.value) c.toJson()]},
      };
  factory SyllabusOverview.fromJson(Map<String, dynamic> j) => SyllabusOverview(
        decodeBatches(j['batches']),
        {
          for (final e in Map<String, dynamic>.from(j['chapters'] as Map? ?? const {}).entries)
            e.key: [for (final c in e.value as List) SyllabusChapter.fromJson(Map<String, dynamic>.from(c as Map))],
        },
      );
}

/// T3 Syllabus Tracker — tutor (/tutor/syllabus) and admin (/admin/syllabus): coverage of every batch, behind-schedule
/// first; tap a batch to plan, reorder and mark chapters covered.
class SyllabusScreen extends HookConsumerWidget {
  const SyllabusScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(userIdProvider) ?? '';
    final role = ref.watch(roleProvider);
    final data = useAsyncData<SyllabusOverview>(
      () async {
        final batches = await fetchStaffBatches(uid, role);
        if (batches.isEmpty) return const SyllabusOverview([], {});
        final rows = await supabase
            .from('syllabus_chapters')
            .select('id, batch_id, title, planned_start, planned_end, covered_at, sort')
            .inFilter('batch_id', [for (final b in batches) b.id])
            .limit(5000);
        final map = <String, List<SyllabusChapter>>{};
        for (final r in rows) {
          final ch = SyllabusChapter.fromJson(r);
          (map[ch.batchId] ??= []).add(ch);
        }
        return SyllabusOverview(batches, map);
      },
      cacheKey: 'syllabus-overview:$uid',
      keys: [uid, role],
      enabled: uid.isNotEmpty,
      encode: (d) => d.toJson(),
      decode: (j) => SyllabusOverview.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    Future<void> open(BatchLite b) async {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BatchSyllabusScreen(batch: b, otherBatches: data.data?.batches ?? const [])));
      if (context.mounted) await data.refetch();
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Syllabus Tracker'),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Builder(builder: (_) {
          if (data.error != null && data.data == null) {
            return isMissingSchema(data.error)
                ? SetupNeededState(migration: kLearningMigration, feature: 'Syllabus Tracker', onRetry: data.refetch)
                : ErrorState(error: data.error, onRetry: data.refetch);
          }
          if (data.data == null) return const SkeletonList(count: 4);
          return SyllabusOverviewView(overview: data.data!, today: todayIST(), onOpen: open);
        }),
      ),
    );
  }
}

class SyllabusOverviewView extends HookConsumerWidget {
  final SyllabusOverview overview;
  final DateTime today;
  final ValueChanged<BatchLite> onOpen;
  const SyllabusOverviewView({super.key, required this.overview, required this.today, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final rows = useMemoized(() => _rows(overview, today), [overview, today]);
    final shown = useWindowed(rows);
    if (overview.batches.isEmpty) {
      return EmptyState(title: 'No active batches', description: 'Batches you teach will appear here.', icon: Icon(LucideIcons.listTodo, size: 26, color: c.mutedForeground));
    }

    final planned = rows.where((r) => r.s.total > 0).toList();
    final avg = planned.isEmpty ? 0 : (planned.fold<int>(0, (a, r) => a + r.s.percent) / planned.length).round();
    final behind = rows.fold<int>(0, (a, r) => a + r.s.behind);
    final behindBatches = rows.where((r) => r.s.behind > 0).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        StatGrid(children: [
          StatTile(label: 'Avg coverage', value: '$avg%', icon: Icon(LucideIcons.chartPie, size: 18, color: c.primary)),
          StatTile(
            label: 'Chapters behind',
            value: '$behind',
            sub: behindBatches == 0 ? 'All on schedule' : 'in $behindBatches batch${behindBatches == 1 ? '' : 'es'}',
            color: behind > 0 ? Palette.amber[600] : Palette.emerald[600],
            icon: Icon(LucideIcons.triangleAlert, size: 18, color: behind > 0 ? Palette.amber[600] : Palette.emerald[600]),
          ),
        ]),
        for (final r in shown.visible)
          SyllabusCoverageCard(
            key: ValueKey(r.batch.id),
            title: r.batch.name,
            subtitle: r.s.total == 0 ? 'Tap to add the syllabus' : (r.batch.subject.isEmpty ? null : r.batch.subject),
            summary: r.s,
            onTap: () => onOpen(r.batch),
          ),
        ShowMore(remaining: shown.remaining, pageSize: shown.pageSize, onTap: shown.showMore),
      ],
    );
  }
}

List<({BatchLite batch, SyllabusSummary s})> _rows(SyllabusOverview o, DateTime today) => [
      for (final b in o.batches) (batch: b, s: summarizeSyllabus(o.chapters[b.id] ?? const [], today)),
    ]..sort((a, b) {
        // Most overdue first, then most behind, then batches with no syllabus (needs setup), then name.
        final o = b.s.overdue.compareTo(a.s.overdue);
        if (o != 0) return o;
        final bh = b.s.behind.compareTo(a.s.behind);
        if (bh != 0) return bh;
        final e = (a.s.total == 0 ? 0 : 1).compareTo(b.s.total == 0 ? 0 : 1);
        return e != 0 ? e : a.batch.name.compareTo(b.batch.name);
      });
