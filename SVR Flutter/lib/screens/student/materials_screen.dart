import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/files/save_all_offline_button.dart';
import '../../components/files/save_offline_button.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/doubt_prefill.dart';
import '../../lib/files.dart';
import '../../lib/offline_files.dart';
import '../../models/models.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

class StudentMaterialsScreen extends HookConsumerWidget {
  const StudentMaterialsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));

    // Batch names (small, bounded) and the materials themselves, paged from the server newest first — the old
    // single `.limit(200)` left anything older unreachable.
    final d = useAsyncData<Map<String, String>>(
      () async {
        final enr = await supabase.from('enrollments').select('batch_id, batches:batch_id(name)').eq('student_id', uid).eq('is_active', true);
        final batches = <String, String>{};
        for (final r in enr) {
          final raw = r['batches'];
          final b = raw is List ? (raw.isNotEmpty ? raw.first : null) : raw;
          batches[r['batch_id'] as String] = (b is Map ? b['name'] as String? : null) ?? 'Batch';
        }
        return batches;
      },
      cacheKey: 'student-materials-batches:$uid',
      keys: [uid],
      decode: (j) => Map<String, String>.from(j as Map),
    );
    final batches = d.data;
    final ids = batches?.keys.toList() ?? const <String>[];
    final idsKey = ids.join(',');
    final paged = usePagedQuery<BatchMaterial>(
      (page) async {
        final rows = await supabase.from('batch_materials').select('*').inFilter('batch_id', ids).order('created_at', ascending: false).order('id').range(page.from, page.to);
        return [for (final m in rows) BatchMaterial.fromJson(m)];
      },
      cacheKey: 'student-materials:$uid:$idsKey',
      keys: [idsKey],
      enabled: ids.isNotEmpty,
      idOf: (m) => m.id,
      decodeItem: (j) => BatchMaterial.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (m) => m.toJson(),
    );

    final grouped = useMemoized(() {
      final g = <String, List<BatchMaterial>>{};
      for (final m in paged.items) {
        (g[m.batchId] ??= []).add(m);
      }
      return g.entries.toList();
    }, [paged.items]);
    final loading = (d.loading && batches == null) || (ids.isNotEmpty && paged.loading && paged.isEmpty);
    final error = batches == null ? d.error : (paged.isEmpty ? paged.error : null);

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Class Materials'),
      body: AppScreen(
        onRefresh: () => Future.wait([d.refresh(), paged.refresh()]),
        refreshing: d.refreshing || paged.refreshing,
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
            if (loading)
              const SkeletonList(count: 4)
            else if (error != null)
              ErrorState(error: error, onRetry: batches == null ? d.refetch : paged.refetch)
            else if (grouped.isEmpty)
              EmptyState(
                title: 'No materials yet',
                description: 'Files your tutor shares with your batch will appear here. Meanwhile, practise with past papers.',
                icon: Icon(LucideIcons.folderDown, size: 26, color: c.mutedForeground),
                action: () => context.push('/student/papers'),
                actionLabel: 'Browse question papers',
              )
            else ...[
              for (final e in grouped) _MaterialsGroup(key: ValueKey(e.key), batchId: e.key, title: batches?[e.key] ?? 'Batch', materials: e.value),
              PagedFooter(data: paged, auto: false),
            ],
          ],
        ),
      ),
    );
  }
}

/// One batch's card. A batch can hold well over the ~30-row budget (200 cap per screen), so rows are paged
/// with "Show more" instead of mounting every InkWell at once. [materials] is stable (memoised by the parent).
class _MaterialsGroup extends HookConsumerWidget {
  final String batchId;
  final String title;
  final List<BatchMaterial> materials;
  const _MaterialsGroup({super.key, required this.batchId, required this.title, required this.materials});

  // ponytail: the batch's newest 500 files (narrow columns), not just the page on screen; page it if a batch ever holds more.
  Future<List<OfflineItem>> _allFiles() async {
    final rows = await supabase.from('batch_materials').select('title, file_url, file_name').eq('batch_id', batchId).order('created_at', ascending: false).limit(500);
    return [
      for (final r in rows)
        if ((r['file_url'] as String? ?? '').isNotEmpty)
          OfflineItem(
            url: r['file_url'] as String,
            name: offlineFileName(fileName: r['file_name'] as String?, url: r['file_url'] as String, title: (r['title'] as String?) ?? ''),
            title: (r['title'] as String?) ?? 'Material',
            kind: OfflineKind.material,
          ),
    ];
  }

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
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: Align(alignment: Alignment.centerLeft, child: SaveAllOfflineButton(load: _allFiles)),
          ),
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
                      AppIconButton(
                        size: 40,
                        accessibilityLabel: 'Ask a doubt about ${m.title}',
                        icon: Icon(LucideIcons.messageCircleQuestionMark, size: 18, color: c.foreground),
                        onPressed: () => context.push(doubtComposeUrl(ref: "Class material '${m.title}' ($title)")),
                      ),
                      if (m.fileUrl.isNotEmpty) SaveOfflineButton(item: OfflineItem(url: m.fileUrl, name: offlineFileName(fileName: m.fileName, url: m.fileUrl, title: m.title), title: m.title, kind: OfflineKind.material)),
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
