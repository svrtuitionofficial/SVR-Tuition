import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/files.dart';
import '../../models/models.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

class _Data {
  final Map<String, String> batches;
  final List<BatchMaterial> materials;
  const _Data(this.batches, this.materials);

  Map<String, dynamic> toJson() => {'batches': batches, 'materials': [for (final m in materials) m.toJson()]};
  factory _Data.fromJson(Map<String, dynamic> j) => _Data(
        Map<String, String>.from(j['batches'] as Map),
        [for (final m in j['materials'] as List) BatchMaterial.fromJson(Map<String, dynamic>.from(m as Map))],
      );
}

class StudentMaterialsScreen extends HookConsumerWidget {
  const StudentMaterialsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));

    final d = useAsyncData<_Data>(
      () async {
        final enr = await supabase.from('enrollments').select('batch_id, batches:batch_id(name)').eq('student_id', uid).eq('is_active', true);
        final batches = <String, String>{};
        for (final r in enr) {
          final raw = r['batches'];
          final b = raw is List ? (raw.isNotEmpty ? raw.first : null) : raw;
          batches[r['batch_id'] as String] = (b is Map ? b['name'] as String? : null) ?? 'Batch';
        }
        final ids = batches.keys.toList();
        if (ids.isEmpty) return _Data(batches, const []);
        final materials = await supabase.from('batch_materials').select('*').inFilter('batch_id', ids).order('created_at', ascending: false).limit(200);
        return _Data(batches, [for (final m in materials) BatchMaterial.fromJson(m)]);
      },
      cacheKey: 'student-materials:$uid',
      keys: [uid],
      encode: (v) => v.toJson(),
      decode: (j) => _Data.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final data = d.data;

    final grouped = useMemoized(() {
      final g = <String, List<BatchMaterial>>{};
      for (final m in data?.materials ?? const <BatchMaterial>[]) {
        (g[m.batchId] ??= []).add(m);
      }
      return g.entries.toList();
    }, [data]);

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Class Materials'),
      body: AppScreen(
        onRefresh: d.refresh,
        refreshing: d.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText('Class Materials', variant: TextVariant.title),
                AppText('Notes and worksheets shared by your tutors', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
            if (d.loading && data == null)
              const SkeletonList(count: 4)
            else if (d.error != null && data == null)
              ErrorState(error: d.error, onRetry: d.refetch)
            else if (grouped.isEmpty)
              EmptyState(
                title: 'No materials yet',
                description: 'Files your tutor shares with your batch will appear here.',
                icon: Icon(LucideIcons.folderDown, size: 26, color: c.mutedForeground),
              )
            else
              for (final e in grouped) _MaterialsGroup(key: ValueKey(e.key), title: data?.batches[e.key] ?? 'Batch', materials: e.value),
          ],
        ),
      ),
    );
  }
}

/// One batch's card. A batch can hold well over the ~30-row budget (200 cap per screen), so rows are paged
/// with "Show more" instead of mounting every InkWell at once. [materials] is stable (memoised by the parent).
class _MaterialsGroup extends HookConsumerWidget {
  final String title;
  final List<BatchMaterial> materials;
  const _MaterialsGroup({super.key, required this.title, required this.materials});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final windowed = useWindowed(materials);
    final rows = windowed.visible;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(title: title, subtitle: '${materials.length} file${materials.length == 1 ? '' : 's'}'),
          for (final (i, m) in rows.indexed)
            Semantics(
              button: true,
              child: InkWell(
                key: ValueKey(m.id),
                onTap: () => openFile(m.fileUrl).catchError((_) => toast.error('Could not open file')),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                  decoration: i < rows.length - 1 ? BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))) : null,
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
                        child: Icon(LucideIcons.fileText, size: 18, color: c.primary),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(m.title, variant: TextVariant.label, maxLines: 1),
                            AppText(
                              '${formatRelativeTime(m.createdAt ?? '')}${m.description != null && m.description!.isNotEmpty ? ' · ${m.description}' : ''}',
                              variant: TextVariant.small,
                              tone: TextTone.muted,
                              maxLines: 2,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ShowMore(remaining: windowed.remaining, pageSize: windowed.pageSize, onTap: windowed.showMore),
        ],
      ),
    );
  }
}
