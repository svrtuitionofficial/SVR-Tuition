import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/paged_select.dart';

typedef _Row = Map<String, dynamic>;

class _Data {
  final List<_Row> assignments;
  final List<_Row> batches;
  final List<_Row> students;
  const _Data({required this.assignments, required this.batches, required this.students});

  static List<_Row> _rows(Object? v) => ((v as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  factory _Data.fromJson(Object? j) {
    final m = j as Map;
    return _Data(assignments: _rows(m['assignments']), batches: _rows(m['batches']), students: _rows(m['students']));
  }
  Map<String, dynamic> toJson() => {'assignments': assignments, 'batches': batches, 'students': students};
}

String _msg(Object? e, String fallback) {
  final m = errorMessage(e, '');
  return m.isEmpty ? fallback : m;
}

_Row? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

/// Port of `screens/admin/QuestionPapersScreen.tsx`.
class AdminQuestionPapersScreen extends HookConsumerWidget {
  const AdminQuestionPapersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);

    final data = useAsyncData<_Data>(
      () async {
        final results = await Future.wait<Object?>([
          api<Map<String, dynamic>?>('/api/admin/question-papers/assignments'),
          supabase.from('batches').select('id, name').eq('is_active', true).order('name'),
          selectAll((f, t) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('full_name').order('id').range(f, t)),
        ]);
        final assign = results[0] as Map<String, dynamic>?;
        if (assign?['error'] != null) throw Exception(assign!['error'].toString());
        return _Data(assignments: _Data._rows(assign?['assignments']), batches: (results[1] as List).cast<_Row>(), students: (results[2] as List).cast<_Row>());
      },
      cacheKey: 'admin-question-papers',
      decode: _Data.fromJson,
      encode: (v) => v.toJson(),
    );

    final folders = useAsyncData<List<_Row>>(
      () async {
        final res = await api<Map<String, dynamic>?>('/api/admin/drive/folders');
        if (res?['error'] != null) throw Exception(res!['error'].toString());
        return _Data._rows(res?['folders']);
      },
      cacheKey: 'admin-drive-folders',
      refetchOnFocus: false,
      decode: (j) => _Data._rows(j),
    );

    final syncing = useState(false);
    // Asks Drive directly (the hook's refetch swallows errors into state) so the admin gets a real verdict.
    Future<void> syncDrive() async {
      syncing.value = true;
      try {
        final res = await api<Map<String, dynamic>?>('/api/admin/drive/folders');
        if (res?['error'] != null) throw Exception(res!['error'].toString());
        final rows = _Data._rows(res?['folders']);
        folders.setData((_) => rows);
        toast.success('Drive synced', '${rows.length} folder${rows.length == 1 ? '' : 's'} available');
      } catch (e) {
        toast.error('Drive sync failed', _msg(e, 'Could not reach Google Drive'));
        await folders.refetch();
      } finally {
        if (context.mounted) syncing.value = false;
      }
    }

    Future<void> remove(String id) async {
      final ok = await confirm(context, 'Are you sure you want to remove this assignment?', confirmLabel: 'Remove', destructive: true);
      if (!ok) return;
      try {
        await api<dynamic>('/api/admin/question-papers/assign?id=${Uri.encodeComponent(id)}', method: 'DELETE');
        toast.success('Assignment removed');
        await data.refetch();
      } catch (e) {
        toast.error(_msg(e, 'Failed to remove assignment'));
      }
    }

    // A failed Drive listing leaves the form unsubmittable: say why instead of "No folders found".
    final foldersError = folders.error != null ? _msg(folders.error, 'Failed to fetch Drive folders') : null;

    Future<void> openAssign() async {
      final created = await showAppSheet<bool>(
        context,
        title: 'New Folder Assignment',
        scroll: false,
        builder: (_) => _AssignSheet(folders: folders.data ?? const [], batches: data.data?.batches ?? const [], students: data.data?.students ?? const [], foldersError: foldersError, existing: data.data?.assignments ?? const []),
      );
      if (created == true) await data.refetch();
    }

    final folderList = folders.data ?? const <_Row>[];
    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;
    final d = data.data;
    final assignments = d?.assignments ?? const <_Row>[];
    final rows = useWindowed(assignments);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Question Papers'),
      body: AppScreen(
        refreshing: data.refreshing,
        onRefresh: () => Future.wait([data.refresh(), folders.refresh()]),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText('Question Papers', variant: TextVariant.title),
                AppText('Assign Google Drive folders containing question papers to students or batches.', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                AppButton(
                  title: 'Sync Drive',
                  variant: ButtonVariant.outline,
                  size: ButtonSize.sm,
                  onPressed: syncDrive,
                  loading: syncing.value || folders.loading || folders.refreshing,
                  icon: Icon(LucideIcons.refreshCw, size: 14, color: c.foreground),
                ),
                AppButton(
                  title: 'New Assignment',
                  size: ButtonSize.sm,
                  // Nothing can be assigned without the Drive folder list; the reason is on the card below.
                  disabled: foldersError != null || folders.loading,
                  onPressed: openAssign,
                  icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
                ),
              ],
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const CardHeader(title: 'Drive Status'),
                  KeyValue(
                    label: 'Available Folders',
                    value: folders.error != null ? 'Unavailable' : '${folderList.length}',
                    valueTone: folders.error != null ? TextTone.destructive : TextTone.defaultTone,
                  ),
                  KeyValue(label: 'Active Assignments', value: '${assignments.length}'),
                  if (folders.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: AppText(_msg(folders.error, 'Failed to fetch Drive folders'), variant: TextVariant.small, tone: TextTone.destructive),
                    ),
                  const Padding(
                    padding: EdgeInsets.only(top: Spacing.sm),
                    child: AppText('Note: Only folders directly inside your "SVR Tuition" (or configured root) folder are shown here.', variant: TextVariant.small, tone: TextTone.muted),
                  ),
                ],
              ),
            ),
            if (data.loading && d == null)
              const SkeletonList(count: 3)
            else if (data.error != null && d == null)
              ErrorState(error: data.error, onRetry: data.refetch)
            else
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(title: 'Current Assignments'),
                    if (assignments.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: Spacing.lg),
                        child: AppText('No assignments yet.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                      )
                    else
                      for (var i = 0; i < rows.visible.length; i++)
                        () {
                          final a = rows.visible[i];
                          final folder = _map(a['folder']);
                          final batch = _map(a['batch']);
                          final student = _map(a['student']);
                          return RepaintBoundary(
                            key: ValueKey(a['id']),
                            child: Container(
                            padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                            decoration: i < rows.visible.length - 1
                                ? BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(color: c.border, width: hairline),
                                    ),
                                  )
                                : null,
                            child: Row(
                              spacing: Spacing.md,
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50], borderRadius: BorderRadius.circular(Radii.md)),
                                  child: Center(child: Icon(LucideIcons.folder, size: 18, color: indigo)),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText((folder?['name'] as String?)?.isNotEmpty == true ? folder!['name'] as String : 'Untitled Folder', variant: TextVariant.subheading, maxLines: 1),
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Row(
                                          spacing: 4,
                                          children: batch != null
                                              ? [
                                                  Icon(LucideIcons.users, size: 14, color: amber),
                                                  Flexible(
                                                    child: AppText('Batch: ${batch['name'] ?? ''}', variant: TextVariant.small, color: amber, maxLines: 1),
                                                  ),
                                                ]
                                              : [
                                                  Icon(LucideIcons.user, size: 14, color: emerald),
                                                  Flexible(
                                                    child: AppText(
                                                      (student?['full_name'] as String?)?.isNotEmpty == true ? student!['full_name'] as String : 'Student',
                                                      variant: TextVariant.small,
                                                      color: emerald,
                                                      maxLines: 1,
                                                    ),
                                                  ),
                                                ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                AppIconButton(
                                  label: 'Remove assignment',
                                  size: 40,
                                  onPressed: () => remove(a['id'] as String),
                                  icon: Icon(LucideIcons.trash2, size: 16, color: Palette.red[600]),
                                ),
                              ],
                            ),
                            ),
                          );
                        }(),
                    ShowMore(remaining: rows.remaining, pageSize: rows.pageSize, onTap: rows.showMore),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "New Folder Assignment" sheet body; pops `true` after the assignment is created.
class _AssignSheet extends HookConsumerWidget {
  final List<_Row> folders;
  final List<_Row> batches;
  final List<_Row> students;
  /// Why the Drive folder list is empty, when it failed to load.
  final String? foldersError;
  /// Current assignments: a repeat of one of them is reported as "already assigned", not "created".
  final List<_Row> existing;
  const _AssignSheet({required this.folders, required this.batches, required this.students, this.foldersError, this.existing = const []});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final folderId = useState('');
    final targetType = useState('batch');
    final targetId = useState('');
    final assigning = useState(false);

    Future<void> assign() async {
      if (folderId.value.isEmpty || targetId.value.isEmpty) {
        toast.error('Please select both folder and target');
        return;
      }
      final dup = existing.any((a) =>
          _map(a['folder'])?['drive_folder_id'] == folderId.value && (targetType.value == 'batch' ? a['batch_id'] == targetId.value && a['student_id'] == null : a['student_id'] == targetId.value && a['batch_id'] == null));
      if (dup) {
        toast.info('Already assigned', 'This folder is already shared with that ${targetType.value}. Nothing changed.');
        return;
      }
      assigning.value = true;
      try {
        final folder = folders.where((f) => f['id'] == folderId.value).firstOrNull;
        await api<dynamic>(
          '/api/admin/question-papers/assign',
          method: 'POST',
          body: {
            'driveFolderId': folderId.value,
            'name': (folder?['name'] as String?)?.isNotEmpty == true ? folder!['name'] : 'Untitled Folder',
            'targetType': targetType.value,
            'targetId': targetId.value,
          },
        );
        final folderName = (folder?['name'] as String?)?.isNotEmpty == true ? folder!['name'] as String : 'Folder';
        final target = targetType.value == 'batch'
            ? (batches.where((b) => b['id'] == targetId.value).firstOrNull?['name'] as String? ?? 'the batch')
            : (students.where((s) => s['id'] == targetId.value).firstOrNull?['full_name'] as String? ?? 'the student');
        toast.success('Folder assigned', '$folderName is now visible to $target');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error('Failed to create assignment', _msg(e, 'Unknown error'));
      } finally {
        if (context.mounted) assigning.value = false;
      }

    }

    final isBatch = targetType.value == 'batch';
    return PopScope(
      canPop: !assigning.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  AppSelect<String>(
                    label: 'Select Drive Folder',
                    required: true,
                    placeholder: 'Select a folder...',
                    value: folderId.value.isEmpty ? null : folderId.value,
                    onChanged: (v) => folderId.value = v,
                    options: [for (final f in folders) SelectOption(value: f['id'] as String, label: (f['name'] as String?) ?? '', description: f['description'] as String?)],
                    searchable: true,
                    hint: foldersError ?? (folders.isEmpty ? 'No folders found in root. Please create some in Google Drive.' : null),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      const AppText('Assignment Target', variant: TextVariant.label),
                      Segmented<String>(
                        value: targetType.value,
                        onChanged: (v) {
                          targetType.value = v;
                          targetId.value = '';
                        },
                        options: const [
                          SegmentOption(value: 'batch', label: 'Batch'),
                          SegmentOption(value: 'student', label: 'Individual Student'),
                        ],
                      ),
                    ],
                  ),
                  AppSelect<String>(
                    label: 'Select ${isBatch ? 'Batch' : 'Student'}',
                    required: true,
                    placeholder: 'Select target...',
                    value: targetId.value.isEmpty ? null : targetId.value,
                    onChanged: (v) => targetId.value = v,
                    searchable: true,
                    options: isBatch
                        ? [for (final b in batches) SelectOption(value: b['id'] as String, label: (b['name'] as String?) ?? '')]
                        : [
                            for (final s in students)
                              SelectOption(value: s['id'] as String, label: (s['full_name'] as String?)?.isNotEmpty == true ? s['full_name'] as String : (s['email'] as String?) ?? ''),
                          ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: assigning.value),
                ),
                Expanded(
                  child: AppButton(title: assigning.value ? 'Assigning...' : 'Assign Folder', onPressed: assign, loading: assigning.value),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
