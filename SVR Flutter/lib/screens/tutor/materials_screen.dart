import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/timings/daily_timings_workspace.dart' show DashedBox;
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatRelativeTime;
import '../../lib/file_validation.dart' show PickedFile;
import '../../lib/files.dart';
import '../../lib/upload.dart';
import '../../models/batch_material.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

typedef _Row = Map<String, dynamic>;

class _BatchLite {
  final String id, name, subject;
  const _BatchLite({required this.id, required this.name, required this.subject});
  factory _BatchLite.fromJson(Map j) => _BatchLite(id: (j['id'] ?? '').toString(), name: (j['name'] ?? '').toString(), subject: (j['subject'] ?? '').toString());
  _Row toJson() => {'id': id, 'name': name, 'subject': subject};
}


/// Port of `src/screens/tutor/MaterialsScreen.tsx`.
class TutorMaterialsScreen extends HookConsumerWidget {
  final String? batchId;
  const TutorMaterialsScreen({super.key, this.batchId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final batchFilter = useState((batchId ?? '').isNotEmpty ? batchId! : 'all');

    final q = useAsyncData<List<_BatchLite>>(
      () async {
        final links = await supabase.from('batch_tutors').select('batches:batch_id(id, name, subject, is_active)').eq('tutor_id', uid);
        final batches = <_BatchLite>[];
        for (final l in links) {
          final raw = l['batches'];
          final b = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
          if (b == null || b['is_active'] != true) continue;
          batches.add(_BatchLite.fromJson(b));
        }
        return batches;
      },
      cacheKey: 'tutor-materials-batches:$uid',
      keys: [uid],
      encode: (list) => [for (final b in list) b.toJson()],
      decode: (j) => [for (final m in (j as List).whereType<Map>()) _BatchLite.fromJson(m)],
    );
    final batchList = q.data;

    final batchMap = useMemoized(() => {for (final b in batchList ?? const <_BatchLite>[]) b.id: b}, [batchList]);
    // A deep link can carry a batch this tutor is not linked to; leaving the filter on it shows
    // "Nothing shared yet" with no way back.
    useEffect(() {
      if (batchList != null && batchFilter.value != 'all' && !batchMap.containsKey(batchFilter.value)) batchFilter.value = 'all';
      return null;
    }, [batchMap, batchList]);
    // Server-side paging and batch filter: every file stays reachable (the old single query stopped at 200).
    final batchIdsKey = batchMap.keys.join(',');
    final filterId = batchFilter.value != 'all' && batchMap.containsKey(batchFilter.value) ? batchFilter.value : null;
    final paged = usePagedQuery<BatchMaterial>(
      (page) async {
        final rows = await supabase
            .from('batch_materials')
            .select()
            .inFilter('batch_id', filterId != null ? [filterId] : batchMap.keys.toList())
            .order('created_at', ascending: false)
            .range(page.from, page.to);
        return rows.map(BatchMaterial.fromJson).toList();
      },
      cacheKey: 'tutor-materials:$uid:${filterId ?? 'all'}',
      keys: [batchIdsKey, filterId],
      enabled: batchMap.isNotEmpty,
      idOf: (m) => m.id,
      decodeItem: (j) => BatchMaterial.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (m) => m.toJson(),
    );
    final list = paged.items;
    Future<void> reload() => paged.refetch();

    void openUpload() {
      final batches = batchList ?? const <_BatchLite>[];
      showAppSheet<void>(
        context,
        title: 'Upload material',
        subtitle: 'Students in the batch get a notification',
        scroll: false,
        builder: (_) => _UploadSheet(
          uid: uid,
          batches: batches,
          batchMap: batchMap,
          initialBatchId: batchFilter.value != 'all' ? batchFilter.value : (batches.firstOrNull?.id ?? ''),
          onSaved: reload,
        ),
      );
    }

    Future<void> remove(BatchMaterial m) async {
      if (!await confirm(context, 'Remove "${m.title}" for the whole batch?', destructive: true, confirmLabel: 'Remove')) return;
      try {
        await supabase.from('batch_materials').delete().eq('id', m.id);
      } catch (err) {
        toast.error(errorMessage(err));
        return;
      }
      toast.success('Removed');
      // Drop it from the loaded pages at once; the refetch reconciles the first page.
      paged.update((items) => [for (final x in items) if (x.id != m.id) x]);
      await reload();
    }

    Future<void> open(BatchMaterial m) async {
      try {
        // Storage fallbacks are stored as 7-day signed URLs, so a file older than a week stops opening.
        // Mint a fresh short-lived link with the viewer's session instead.
        await openFile(await resolveStoredFileUrl(m.fileUrl));
      } catch (err) {
        toast.error(errorMessage(err, 'Could not open file'));
      }
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Class Materials'),
      body: AppScreen(
        onRefresh: () => Future.wait([q.refresh(), paged.refresh()]),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [AppText('Class Materials', variant: TextVariant.title), AppText('Notes, worksheets and PDFs for your batches', variant: TextVariant.caption, tone: TextTone.muted)],
                  ),
                ),
                AppButton(title: 'Upload', size: ButtonSize.sm, onPressed: openUpload, disabled: (batchList ?? const []).isEmpty, icon: const Icon(LucideIcons.folderUp, size: 16, color: Palette.white)),
              ],
            ),
            if (q.loading && batchList == null)
              const SkeletonList(count: 4)
            else if (q.error != null && batchList == null)
              ErrorState(error: q.error, onRetry: q.refetch)
            else if (batchList == null || batchList.isEmpty)
              const EmptyState(title: 'No batches assigned', description: 'Ask an admin to link you to a batch first.')
            else ...[
              AppSelect<String>(
                value: batchFilter.value,
                onChanged: (v) => batchFilter.value = v,
                options: [const SelectOption(value: 'all', label: 'All batches'), for (final b in batchList) SelectOption(value: b.id, label: '${b.name} · ${b.subject}')],
              ),
              if (paged.loading && list.isEmpty)
                const SkeletonList(count: 3)
              else if (paged.error != null && list.isEmpty)
                ErrorState(error: paged.error, onRetry: paged.refetch)
              else if (list.isEmpty)
                EmptyState(title: 'Nothing shared yet', description: 'Upload notes or worksheets and every student in the batch gets notified.', icon: Icon(LucideIcons.fileText, size: 26, color: c.mutedForeground))
              else
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CardHeader(title: '${list.length}${paged.hasMore ? '+' : ''} file${list.length == 1 && !paged.hasMore ? '' : 's'}'),
                      for (var i = 0; i < list.length; i++)
                        () {
                          final m = list[i];
                          return RepaintBoundary(
                            key: ValueKey(m.id),
                            child: Tap(
                            onTap: () => open(m),
                            scale: 1,
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                              decoration: i < list.length - 1 ? BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))) : null,
                              child: Row(
                                spacing: Spacing.sm,
                                children: [
                                  Container(width: 36, height: 36, decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)), child: Center(child: Icon(LucideIcons.fileText, size: 18, color: c.primary))),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        AppText(m.title, variant: TextVariant.label, maxLines: 1),
                                        AppText('${batchMap[m.batchId]?.name ?? 'Batch'} · ${formatRelativeTime(m.createdAt ?? '')}${(m.description ?? '').isNotEmpty ? ' · ${m.description}' : ''}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                      ],
                                    ),
                                  ),
                                  if (m.uploadedBy == uid) AppIconButton(label: 'Remove material', size: 36, onPressed: () => remove(m), icon: Icon(LucideIcons.trash2, size: 16, color: c.destructive)),
                                ],
                              ),
                            ),
                            ),
                          );
                        }(),
                      PagedFooter(data: paged, auto: false),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _UploadSheet extends HookConsumerWidget {
  final String uid;
  final List<_BatchLite> batches;
  final Map<String, _BatchLite> batchMap;
  final String initialBatchId;
  final Future<void> Function() onSaved;
  const _UploadSheet({required this.uid, required this.batches, required this.batchMap, required this.initialBatchId, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final batchId = useState(initialBatchId);
    final title = useState('');
    final description = useState('');
    final file = useState<PickedFile?>(null);
    final saving = useState(false);

    void close() {
      if (!saving.value) Navigator.of(context).pop();
    }

    Future<void> pick() async {
      final f = await pickAttachment(context, documentExtensions: const ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp']);
      if (f == null) return;
      file.value = f;
      if (title.value.isEmpty) title.value = f.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    }

    Future<void> submit() async {
      if (batchId.value.isEmpty) {
        toast.error('Choose a batch');
        return;
      }
      final f = file.value;
      if (f == null) {
        toast.error('Attach a file');
        return;
      }
      if (title.value.trim().isEmpty) {
        toast.error('Enter a title');
        return;
      }
      saving.value = true;
      try {
        final up = await uploadFile(f, UploadEntityType.material, subPath: batchId.value, batchId: batchId.value);
        await supabase.from('batch_materials').insert({
          'batch_id': batchId.value,
          'uploaded_by': uid,
          'title': title.value.trim(),
          'description': description.value.trim().isEmpty ? null : description.value.trim(),
          'file_url': up.url,
          'file_name': up.fileName.isNotEmpty ? up.fileName : f.name,
        });
        // Notify + push the batch; failure here must not undo the upload.
        api<Object?>('/api/notifications/send', method: 'POST', body: {
          'title': 'New class material',
          'message': '${title.value.trim()} (${batchMap[batchId.value]?.name ?? 'your batch'})',
          'recipients': 'batch:${batchId.value}',
          'type': 'announcement',
          'link': '/student/materials',
        }).catchError((_) {
          toast.info('Uploaded, but students were not notified.');
          return null;
        });
        toast.success('Material shared with the batch');
        if (context.mounted) Navigator.of(context).pop();
        await onSaved();
      } catch (err) {
        if (err is UploadCancelledError) return;
        toast.error(errorMessage(err, 'Upload failed'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<String>(
          label: 'Batch',
          required: true,
          value: batchId.value.isEmpty ? null : batchId.value,
          onChanged: (v) => batchId.value = v,
          options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} · ${b.subject}')],
          placeholder: 'Choose batch',
        ),
        Tap(
          onTap: pick,
          scale: 1,
          child: DashedBox(
            color: c.border,
            strokeWidth: 2,
            background: c.surface,
            padding: const EdgeInsets.all(Spacing.lg),
            child: Column(
              spacing: 6,
              children: [
                file.value != null ? Icon(LucideIcons.fileText, size: 26, color: c.primary) : Icon(LucideIcons.fileUp, size: 26, color: c.mutedForeground),
                AppText(file.value?.name ?? 'Tap to attach PDF, DOC or image', variant: TextVariant.label, textAlign: TextAlign.center, maxLines: 2),
              ],
            ),
          ),
        ),
        AppInput(label: 'Title', required: true, value: title.value, onChanged: (v) => title.value = v, placeholder: 'e.g. Chapter 3 notes'),
        AppInput(label: 'Description', value: description.value, onChanged: (v) => description.value = v, placeholder: 'Optional', multiline: true),
      ],
    );

    return PopScope(
      canPop: !saving.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(child: SingleChildScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, child: body)),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: close, disabled: saving.value)),
                Expanded(child: AppButton(title: saving.value ? 'Uploading...' : 'Share', onPressed: submit, loading: saving.value)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
