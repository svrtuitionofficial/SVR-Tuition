import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/file_validation.dart';
import '../../lib/files.dart';
import '../../lib/haptics.dart';
import '../../lib/monitoring.dart';
import '../../lib/upload.dart';
import '../../models/models.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import 'homework_followup.dart';

enum _DueFilter { all, upcoming, overdue, undated }

/// `homework.due_date` exists in two shapes: `YYYY-MM-DD` (edited here) and `YYYY-MM-DDT23:59:59.000Z`
/// (created by `/api/tutor/homework`). 23:59:59Z is 05:29 IST the *next* day, so every compare, prefill
/// and display must use the calendar part only — otherwise each Edit round-trip shifts the due date a day.
String? dueDay(String? due) => due == null || due.length < 10 ? null : due.substring(0, 10);

/// Duplicate default due date: today + the day-gap the source had between creation and due (never past).
/// No source due date -> '' (no due date). `today` is the IST `YYYY-MM-DD` calendar day.
String duplicateDueDate(String? createdAt, String? dueDate, String today) {
  final due = dueDay(dueDate);
  if (due == null) return '';
  final created = createdAt == null || createdAt.isEmpty ? null : DateTime.tryParse('${getCalendarDateIST(createdAt)}T12:00:00Z');
  final dueAt = DateTime.tryParse('${due}T12:00:00Z');
  final gap = created == null || dueAt == null ? 0 : dueAt.difference(created).inDays;
  return addDaysIST(gap < 0 ? 0 : gap, today);
}

/// `homework.file_url` the create API will accept again (it only takes http(s) or `/api/files/*?token=` refs);
/// anything else can't be re-attached, so a duplicate copies text only.
String? reusableFileUrl(String? url) {
  final u = url?.trim() ?? '';
  if (u.startsWith('https://') || u.startsWith('http://') || u.startsWith('/api/files/view?token=') || u.startsWith('/api/files/download?token=')) return u;
  return null;
}

const _pendingPrefix = 'pending-';
const _hwPage = 100;

/// PostgREST embedded aggregate `rel(count)` -> `[{count: n}]`.
int _embeddedCount(Object? v) => v is List && v.isNotEmpty && v.first is Map ? ((v.first as Map)['count'] as num?)?.toInt() ?? 0 : 0;

enum _Mode { batch, individual }

class _StudentOption {
  final String id;
  final String? fullName;
  final String email;
  const _StudentOption({required this.id, this.fullName, required this.email});
  String get label => fullName ?? email;
  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName, 'email': email};
  factory _StudentOption.fromJson(Map<String, dynamic> j) => _StudentOption(id: (j['id'] as String?) ?? '', fullName: j['full_name'] as String?, email: (j['email'] as String?) ?? '');
}

class _HomeworkRow {
  final Homework hw;
  final Batch? batch;
  final int submissionCount;
  const _HomeworkRow({required this.hw, this.batch, required this.submissionCount});
  Map<String, dynamic> toJson() => {'hw': hw.toJson(), 'batch': batch?.toJson(), 'submission_count': submissionCount};
  factory _HomeworkRow.fromJson(Map<String, dynamic> j) => _HomeworkRow(
    hw: Homework.fromJson(Map<String, dynamic>.from(j['hw'] as Map)),
    batch: j['batch'] == null ? null : Batch.fromJson(Map<String, dynamic>.from(j['batch'] as Map)),
    submissionCount: (j['submission_count'] as num?)?.toInt() ?? 0,
  );
}

class _Data {
  final List<Batch> batches;
  final List<_HomeworkRow> homework;
  final Map<String, List<_StudentOption>> studentsByBatch;
  /// The page came back full: older homework exists beyond the loaded window.
  final bool hasMore;
  const _Data({required this.batches, required this.homework, required this.studentsByBatch, this.hasMore = false});
  Map<String, dynamic> toJson() => {
    'hasMore': hasMore,
    'batches': [for (final b in batches) b.toJson()],
    'homework': [for (final h in homework) h.toJson()],
    'studentsByBatch': {
      for (final e in studentsByBatch.entries) e.key: [for (final s in e.value) s.toJson()],
    },
  };
  factory _Data.fromJson(Map<String, dynamic> j) => _Data(
    batches: [for (final b in (j['batches'] as List? ?? const [])) Batch.fromJson(Map<String, dynamic>.from(b as Map))],
    hasMore: j['hasMore'] == true,
    homework: [for (final h in (j['homework'] as List? ?? const [])) _HomeworkRow.fromJson(Map<String, dynamic>.from(h as Map))],
    studentsByBatch: {
      for (final e in (j['studentsByBatch'] as Map? ?? const {}).entries) e.key as String: [for (final s in (e.value as List)) _StudentOption.fromJson(Map<String, dynamic>.from(s as Map))],
    },
  );
}

class _Form {
  final String title;
  final String description;
  final String batchId;
  final String studentId;
  final String dueDate;
  final HomeworkType homeworkType;
  final PickedFile? file;
  /// Attachment reference carried over from a "Use previous as template" pick (kept unless a new PDF is chosen).
  final String? fileUrl;
  const _Form({this.title = '', this.description = '', this.batchId = '', this.studentId = '', this.dueDate = '', this.homeworkType = HomeworkType.study, this.file, this.fileUrl});
  _Form copyWith({String? title, String? description, String? batchId, String? studentId, String? dueDate, HomeworkType? homeworkType, PickedFile? file}) => _Form(
    title: title ?? this.title,
    description: description ?? this.description,
    batchId: batchId ?? this.batchId,
    studentId: studentId ?? this.studentId,
    dueDate: dueDate ?? this.dueDate,
    homeworkType: homeworkType ?? this.homeworkType,
    file: file ?? this.file,
    fileUrl: fileUrl,
  );
}

class TutorHomeworkScreen extends HookConsumerWidget {
  const TutorHomeworkScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final uid = profile.id;
    final today = getTodayIST();

    final selectedBatch = useState('all');
    final searchQuery = useState('');
    final dueFilter = useState(_DueFilter.all);
    // Homework window: newest [_hwPage] first, "Load older" grows it (PostgREST caps a response at 1000 rows).
    final hwLimit = useState(_hwPage);

    final data = useAsyncData<_Data>(
      () async {
        final isAdmin = profile.role == UserRole.admin;
        final batchIds = isAdmin
            ? (await supabase.from('batches').select('id').eq('is_active', true)).map((b) => b['id'] as String).toList()
            : (await tutorBatchLinkRows(uid)).map((bt) => bt['batch_id'] as String).toList();
        if (batchIds.isEmpty) return const _Data(batches: [], homework: [], studentsByBatch: {});
        final results = await Future.wait([
          supabase.from('batches').select('*').inFilter('id', batchIds).eq('is_active', true),
          // Submission counts come back as an aggregate per row: no per-submission download, no 1000-row cap.
          supabase.from('homework').select('*, homework_submissions(count)').inFilter('batch_id', batchIds).order('due_date', ascending: false).order('created_at', ascending: false).range(0, hwLimit.value - 1),
          supabase.from('enrollments').select('batch_id, student_id').inFilter('batch_id', batchIds).eq('is_active', true),
        ]);
        final batches = results[0].map(Batch.fromJson).toList();
        final homeworkRaw = results[1];
        final homeworkData = homeworkRaw.map(Homework.fromJson).toList();
        final enrollments = results[2];
        final studentsByBatch = <String, List<_StudentOption>>{};
        if (enrollments.isNotEmpty) {
          final students = await supabase
              .from('profiles')
              .select('id, full_name, email')
              .inFilter('id', enrollments.map((r) => r['student_id'] as String).toSet().toList())
              .eq('role', 'student')
              .eq('is_active', true);
          final byId = {for (final s in students) s['id'] as String: _StudentOption.fromJson(s)};
          for (final row in enrollments) {
            final s = byId[row['student_id'] as String];
            if (s == null) continue;
            final list = studentsByBatch.putIfAbsent(row['batch_id'] as String, () => []);
            if (!list.any((x) => x.id == s.id)) list.add(s);
          }
          for (final list in studentsByBatch.values) {
            list.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
          }
        }
        if (homeworkData.isEmpty) return _Data(batches: batches, homework: const [], studentsByBatch: studentsByBatch);
        final batchMap = {for (final b in batches) b.id: b};
        final counts = {for (final h in homeworkRaw) h['id'] as String: _embeddedCount(h['homework_submissions'])};
        return _Data(
          batches: batches,
          studentsByBatch: studentsByBatch,
          hasMore: homeworkRaw.length >= hwLimit.value,
          homework: [for (final h in homeworkData) _HomeworkRow(hw: h, batch: batchMap[h.batchId], submissionCount: counts[h.id] ?? 0)],
        );
      },
      cacheKey: 'tutor-homework:$uid',
      keys: [uid, hwLimit.value],
      encode: (d) => d.toJson(),
      decode: (j) => _Data.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    final batches = data.data?.batches ?? const <Batch>[];
    final homework = data.data?.homework ?? const <_HomeworkRow>[];
    final studentsByBatch = data.data?.studentsByBatch ?? const <String, List<_StudentOption>>{};
    final studentLabelById = useMemoized(() {
      final m = <String, String>{};
      for (final list in studentsByBatch.values) {
        for (final s in list) {
          m.putIfAbsent(s.id, () => s.label);
        }
      }
      return m;
    }, [studentsByBatch]);

    Future<bool> handleSubmit(_Form form, _Mode mode, Homework? editing) async {
      final normalizedTitle = form.title.trim();
      if (normalizedTitle.isEmpty) {
        toast.error('Homework title is required');
        return false;
      }
      if (form.batchId.isEmpty) {
        toast.error('Please select a batch');
        return false;
      }
      final selectedStudentId = mode == _Mode.individual ? form.studentId : '';
      if (mode == _Mode.individual && selectedStudentId.isEmpty) {
        toast.error('Please select a student');
        return false;
      }
      try {
        var fileUrl = editing?.fileUrl ?? form.fileUrl;
        if (form.file != null) {
          final batchName = (batches.where((b) => b.id == form.batchId).firstOrNull?.name ?? 'general').replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), '');
          fileUrl = (await uploadFile(form.file!, UploadEntityType.homework, subPath: batchName)).url;
        }
        if (editing != null) {
          await supabase
              .from('homework')
              .update({
                'title': normalizedTitle,
                'description': form.description.isEmpty ? null : form.description,
                'batch_id': form.batchId,
                'student_id': mode == _Mode.individual ? selectedStudentId : null,
                // Same shape the create API writes, so Edit never rewrites the stored format.
                'due_date': form.dueDate.isEmpty ? null : '${form.dueDate}T23:59:59.000Z',
                'homework_type': form.homeworkType.name,
                'file_url': fileUrl,
              })
              .eq('id', editing.id);
          toast.success('Homework updated successfully');
        } else {
          await api<Object?>(
            '/api/tutor/homework',
            // The route may run 60 s (Drive upload + notifications); a 30 s client timeout made tutors retry a
            // create that was still succeeding -> duplicate homework.
            timeout: const Duration(seconds: 75),
            body: {
              'title': normalizedTitle,
              'description': form.description,
              'batchId': form.batchId,
              'studentId': mode == _Mode.individual ? selectedStudentId : null,
              'dueDate': form.dueDate,
              'homeworkType': form.homeworkType.name,
              'fileUrl': fileUrl,
            },
          );
          toast.success('Homework created successfully');
        }
        haptics.successPattern();
        data.refetch();
        return true;
      } catch (e) {
        final message = errorMessage(e, 'Failed to save homework');
        toast.error(message.toLowerCase().contains('google drive is required') ? 'Google Drive is not configured. Please contact admin.' : message);
        return false;
      }
    }

    // Duplicate = the same `/api/tutor/homework` create call as "Add Homework", with an optimistic row
    // at the top of the list that the refetch replaces (or that is removed again on failure).
    Future<bool> handleDuplicate(Homework src, String rawTitle, String batchId, String dueDate) async {
      final title = rawTitle.trim();
      if (title.isEmpty) {
        toast.error('Homework title is required');
        return false;
      }
      if (batchId.isEmpty) {
        toast.error('Please select a batch');
        return false;
      }
      final srcStudent = src.studentId ?? '';
      final studentId = srcStudent.isNotEmpty && (studentsByBatch[batchId] ?? const []).any((s) => s.id == srcStudent) ? srcStudent : null;
      final fileUrl = reusableFileUrl(src.fileUrl);
      final tempId = '$_pendingPrefix${DateTime.now().microsecondsSinceEpoch}';
      _Data? withRows(_Data? d, List<_HomeworkRow> Function(List<_HomeworkRow>) f) => d == null ? d : _Data(batches: d.batches, studentsByBatch: d.studentsByBatch, homework: f(d.homework));
      data.setData(
        (d) => withRows(d, (rows) => [
          _HomeworkRow(
            hw: Homework(
              id: tempId,
              title: title,
              description: src.description,
              batchId: batchId,
              studentId: studentId,
              dueDate: dueDate.isEmpty ? null : '${dueDate}T23:59:59.000Z',
              fileUrl: fileUrl,
              homeworkType: src.homeworkType,
              createdBy: uid,
              createdAt: DateTime.now().toUtc().toIso8601String(),
            ),
            batch: batches.where((b) => b.id == batchId).firstOrNull,
            submissionCount: 0,
          ),
          ...rows,
        ]),
      );
      try {
        await api<Object?>(
          '/api/tutor/homework',
          timeout: const Duration(seconds: 75),
          body: {
            'title': title,
            'description': src.description ?? '',
            'batchId': batchId,
            'studentId': studentId,
            'dueDate': dueDate,
            'homeworkType': src.homeworkType.name,
            'fileUrl': fileUrl,
          },
        );
        haptics.successPattern();
        toast.success('Homework duplicated');
        data.refetch();
        return true;
      } catch (e) {
        data.setData((d) => withRows(d, (rows) => [for (final r in rows) if (r.hw.id != tempId) r]));
        haptics.errorPattern();
        toast.error(errorMessage(e, 'Failed to duplicate homework'));
        return false;
      }
    }

    // Last ~30 distinct titles (newest first) for "Use previous as template".
    final templates = useMemoized(() {
      final sorted = [for (final r in homework) if (!r.hw.id.startsWith(_pendingPrefix)) r.hw]..sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
      final seen = <String>{};
      return [for (final h in sorted) if (seen.add(h.title.trim().toLowerCase())) h].take(30).toList();
    }, [homework]);

    void openDuplicate(Homework hw) {
      final initialBatch = batches.where((b) => b.id != hw.batchId).firstOrNull?.id ?? batches.firstOrNull?.id ?? '';
      showAppSheet<void>(
        context,
        title: 'Duplicate Homework',
        subtitle: 'Reuse this assignment for another batch or due date.',
        scroll: false,
        builder: (_) => _DuplicateSheet(
          source: hw,
          batches: batches,
          studentsByBatch: studentsByBatch,
          initialBatchId: initialBatch,
          initialDueDate: duplicateDueDate(hw.createdAt, hw.dueDate, today),
          today: today,
          onSubmit: (title, batchId, dueDate) => handleDuplicate(hw, title, batchId, dueDate),
        ),
      );
    }

    Future<void> openSheet({required Homework? editing, required _Mode mode, required _Form form}) => showAppSheet<void>(
      context,
      title: editing != null ? 'Edit Homework' : 'Create Homework',
      subtitle: 'Add assignment details and publish to a full batch or one student.',
      scroll: false,
      builder: (_) => _HomeworkFormSheet(editing: editing, initialMode: mode, initial: form, batches: batches, studentsByBatch: studentsByBatch, templates: editing == null ? templates : const [], onSubmit: (f, m) => handleSubmit(f, m, editing)),
    );

    void openAddModal() {
      final defaultBatchId = batches.firstOrNull?.id ?? '';
      openSheet(
        editing: null,
        mode: _Mode.batch,
        form: _Form(batchId: defaultBatchId, studentId: (defaultBatchId.isNotEmpty ? studentsByBatch[defaultBatchId] ?? const [] : const <_StudentOption>[]).firstOrNull?.id ?? ''),
      );
    }

    void openEditModal(Homework hw) {
      final individual = hw.studentId != null && hw.studentId!.isNotEmpty;
      openSheet(
        editing: hw,
        mode: individual ? _Mode.individual : _Mode.batch,
        form: _Form(
          title: hw.title,
          description: hw.description ?? '',
          batchId: hw.batchId,
          studentId: individual ? (hw.studentId ?? (studentsByBatch[hw.batchId] ?? const []).firstOrNull?.id ?? '') : '',
          dueDate: dueDay(hw.dueDate) ?? '',
          homeworkType: hw.homeworkType,
        ),
      );
    }

    /// Who the homework is for: the one student, or the batch's active roster.
    List<RosterEntry> rosterFor(Homework hw) {
      final batch = studentsByBatch[hw.batchId] ?? const <_StudentOption>[];
      final sid = hw.studentId ?? '';
      return [for (final s in batch) if (sid.isEmpty || s.id == sid) (id: s.id, name: s.label)];
    }

    void openFollowUp(Homework hw) => showAppSheet<void>(
      context,
      title: 'Not submitted',
      subtitle: hw.title,
      scroll: false,
      builder: (_) => HomeworkFollowUpSheet(homework: hw, roster: rosterFor(hw)),
    );

    Future<void> handleDelete(Homework hw) async {
      if (!await confirm(context, 'Are you sure you want to delete this homework?', destructive: true, confirmLabel: 'Delete')) return;
      try {
        await supabase.from('homework').delete().eq('id', hw.id);
        toast.success('Homework deleted');
        data.refetch();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to delete homework');
      }
    }

    final stats = useMemoized(
      () => (
        totalAssignments: homework.length,
        dueToday: homework.where((h) => dueDay(h.hw.dueDate) == today).length,
        overdue: homework.where((h) => (dueDay(h.hw.dueDate) ?? today).compareTo(today) < 0).length,
        totalSubmissions: homework.fold<int>(0, (sum, h) => sum + h.submissionCount),
      ),
      [homework, today],
    );

    final filteredHomework = useMemoized(() {
      final q = searchQuery.value.trim().toLowerCase();
      return homework.where((row) {
        final h = row.hw;
        final matchesBatch = selectedBatch.value == 'all' || h.batchId == selectedBatch.value;
        final matchesQuery =
            q.isEmpty ||
            h.title.toLowerCase().contains(q) ||
            (h.description ?? '').toLowerCase().contains(q) ||
            (row.batch?.name ?? '').toLowerCase().contains(q) ||
            (row.batch?.subject ?? '').toLowerCase().contains(q);
        final due = dueDay(h.dueDate);
        final isOverdue = due != null && due.compareTo(today) < 0;
        final isUndated = due == null;
        final matchesDue =
            dueFilter.value == _DueFilter.all ||
            (dueFilter.value == _DueFilter.overdue && isOverdue) ||
            (dueFilter.value == _DueFilter.undated && isUndated) ||
            (dueFilter.value == _DueFilter.upcoming && !isOverdue && !isUndated);
        return matchesBatch && matchesQuery && matchesDue;
      }).toList();
    }, [homework, selectedBatch.value, searchQuery.value, dueFilter.value, today]);
    final hwRows = useWindowed(filteredHomework);

    void view(String path) => openFile(path).catchError((e) => toast.error(errorMessage(e, 'Unable to open file')));

    Widget banner(Color bg, Color fg, IconData icon, String text) => Container(
      margin: const EdgeInsets.only(top: Spacing.sm),
      padding: const EdgeInsets.all(Spacing.sm),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.md)),
      child: Row(
        spacing: Spacing.sm,
        children: [
          Icon(icon, size: 16, color: fg),
          Expanded(
            child: AppText(text, variant: TextVariant.small, color: fg),
          ),
        ],
      ),
    );

    return AppScreen(
      refreshing: data.refreshing,
      onRefresh: data.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          const Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('Homework Workspace', variant: TextVariant.title),
                    AppText('Create assignments, track due dates, and review submissions faster.', variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
            ],
          ),
          AppButton(
            title: 'Add Homework',
            onPressed: openAddModal,
            disabled: batches.isEmpty,
            icon: const Icon(LucideIcons.plus, size: 18, color: Palette.white),
          ),
          if (data.loading && data.data == null)
            const SkeletonList(count: 3)
          else if (data.error != null && data.data == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else ...[
            StatGrid(
              gap: Spacing.sm,
              children: [
                for (final s in [
                  (label: 'Assignments', value: stats.totalAssignments, color: c.foreground),
                  (label: 'Due Today', value: stats.dueToday, color: Palette.amber[600]!),
                  (label: 'Overdue', value: stats.overdue, color: Palette.red[600]!),
                  (label: 'Submissions', value: stats.totalSubmissions, color: Palette.emerald[600]!),
                ])
                  AppCard(
                    padding: const EdgeInsets.all(Spacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(s.label.toUpperCase(), variant: TextVariant.small, tone: TextTone.muted, style: const TextStyle(letterSpacing: 0.6)),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: AppText('${s.value}', variant: TextVariant.title, color: s.color),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (batches.isEmpty)
              EmptyState(
                title: 'No batches assigned yet',
                icon: Icon(LucideIcons.bookOpen, size: 26, color: c.mutedForeground),
              )
            else ...[
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    AppInput(
                      placeholder: 'Search title, description, batch...',
                      value: searchQuery.value,
                      onChanged: (v) => searchQuery.value = v,
                      left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
                    ),
                    AppSelect<String>(
                      value: selectedBatch.value,
                      options: [
                        const SelectOption(value: 'all', label: 'All Batches'),
                        for (final b in batches) SelectOption(value: b.id, label: '${b.name} - ${b.subject}'),
                      ],
                      onChanged: (v) => selectedBatch.value = v,
                    ),
                    AppSelect<_DueFilter>(
                      value: dueFilter.value,
                      options: const [
                        SelectOption(value: _DueFilter.all, label: 'All Due States'),
                        SelectOption(value: _DueFilter.upcoming, label: 'Upcoming'),
                        SelectOption(value: _DueFilter.overdue, label: 'Overdue'),
                        SelectOption(value: _DueFilter.undated, label: 'No Due Date'),
                      ],
                      onChanged: (v) => dueFilter.value = v,
                    ),
                  ],
                ),
              ),
              if (filteredHomework.isEmpty)
                EmptyState(
                  title: 'No assignments match your current filters.',
                  icon: Icon(LucideIcons.bookOpen, size: 26, color: c.mutedForeground),
                  action: openAddModal,
                  actionLabel: 'Create First Assignment',
                )
              else
                for (final row in hwRows.visible)
                  Builder(
                    key: ValueKey(row.hw.id),
                    builder: (context) {
                      final hw = row.hw;
                      // Optimistic duplicate still in flight: no id the backend knows yet, so no actions.
                      final pending = hw.id.startsWith(_pendingPrefix);
                      final due = dueDay(hw.dueDate);
                      final hasDue = due != null;
                      final isOverdue = hasDue && due.compareTo(today) < 0;
                      final dueDateTime = hasDue ? DateTime.tryParse(due) : null;
                      final isDueSoon = hasDue && !isOverdue && dueDateTime != null && dueDateTime.difference(DateTime.now()) < const Duration(days: 2);
                      final isDueToday = due == today;
                      final studentTargetLabel = hw.studentId != null && hw.studentId!.isNotEmpty ? (studentLabelById[hw.studentId!] ?? 'Individual student') : null;
                      final dueColor = isOverdue
                          ? Palette.red[600]!
                          : isDueSoon
                          ? Palette.orange[600]!
                          : isDueToday
                          ? Palette.blue[600]!
                          : c.mutedForeground;
                      return RepaintBoundary(
                        child: AppCard(
                        borderColor: isOverdue ? (isDark ? const Color.fromRGBO(239, 68, 68, 0.5) : const Color(0xfffca5a5)) : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: Spacing.sm,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText(hw.title, variant: TextVariant.heading),
                                      if (row.batch != null)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: AppText('${row.batch!.name} - ${row.batch!.subject}', variant: TextVariant.caption, color: Palette.emerald[600]),
                                        ),
                                      if (studentTargetLabel != null)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: Row(
                                            spacing: 4,
                                            children: [
                                              Icon(LucideIcons.userPlus, size: 12, color: Palette.cyan[700]),
                                              Flexible(
                                                child: AppText('Student: $studentTargetLabel', variant: TextVariant.small, color: Palette.cyan[700]),
                                              ),
                                            ],
                                          ),
                                        ),
                                      Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: hw.homeworkType == HomeworkType.write
                                            ? AppBadge(
                                                label: 'Write',
                                                tone: BadgeTone.primary,
                                                icon: Icon(LucideIcons.fileText, size: 12, color: Palette.blue[700]),
                                              )
                                            : AppBadge(
                                                label: 'Study',
                                                tone: BadgeTone.violet,
                                                icon: Icon(LucideIcons.bookOpen, size: 12, color: Palette.violet[600]),
                                              ),
                                      ),
                                    ],
                                  ),
                                ),
                                AppIconButton(
                                  label: 'Duplicate homework',
                                  size: 40,
                                  onPressed: pending ? null : () => openDuplicate(hw),
                                  icon: Icon(LucideIcons.copy, size: 18, color: c.mutedForeground),
                                ),
                                AppIconButton(
                                  label: 'Edit homework',
                                  size: 40,
                                  onPressed: pending ? null : () => openEditModal(hw),
                                  icon: Icon(LucideIcons.squarePen, size: 18, color: c.mutedForeground),
                                ),
                                AppIconButton(
                                  label: 'Delete homework',
                                  size: 40,
                                  onPressed: pending ? null : () => handleDelete(hw),
                                  icon: Icon(LucideIcons.trash2, size: 18, color: c.destructive),
                                ),
                              ],
                            ),
                            if (hw.description != null && hw.description!.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: Spacing.sm),
                                child: AppText(hw.description!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                              ),
                            Padding(
                              padding: const EdgeInsets.only(top: Spacing.sm),
                              child: Wrap(
                                spacing: Spacing.md,
                                runSpacing: Spacing.sm,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (hasDue)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 4,
                                      children: [
                                        Icon(LucideIcons.clock, size: 14, color: dueColor),
                                        // Flexible: "Due: 20 Sep 2026 (Overdue)" overflowed a 320 dp card at 1.6x text.
                                        Flexible(child: AppText('Due: ${formatDisplayDate(due)}${isOverdue ? ' (Overdue)' : ''}${isDueToday ? ' (Today)' : ''}', variant: TextVariant.caption, color: dueColor)),
                                      ],
                                    )
                                  else
                                    AppBadge(
                                      label: 'No due date',
                                      icon: Icon(LucideIcons.calendar, size: 12, color: c.mutedForeground),
                                    ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 4,
                                    children: [
                                      Icon(LucideIcons.users, size: 14, color: c.mutedForeground),
                                      AppText('${row.submissionCount} submissions', variant: TextVariant.caption, tone: TextTone.muted),
                                    ],
                                  ),
                                  if (!pending && rosterFor(hw).length > row.submissionCount)
                                    AppButton(
                                      title: 'Not submitted (${rosterFor(hw).length - row.submissionCount})',
                                      size: ButtonSize.sm,
                                      variant: ButtonVariant.outline,
                                      onPressed: () => openFollowUp(hw),
                                      icon: Icon(LucideIcons.bellRing, size: 14, color: Palette.amber[600]),
                                    ),
                                ],
                              ),
                            ),
                            if (isOverdue)
                              banner(isDark ? const Color.fromRGBO(239, 68, 68, 0.12) : Palette.red[50]!, Palette.red[600]!, LucideIcons.triangleAlert, 'Overdue assignment. Follow up with students.'),
                            if (isDueToday && !isOverdue)
                              banner(isDark ? const Color.fromRGBO(37, 99, 235, 0.12) : Palette.blue[50]!, Palette.blue[600]!, LucideIcons.circleCheck, 'Due today. Consider sending a reminder.'),
                            Padding(
                              padding: const EdgeInsets.only(top: Spacing.md),
                              child: Row(
                                spacing: Spacing.sm,
                                children: [
                                  if (hw.fileUrl != null && hw.fileUrl!.isNotEmpty)
                                    Expanded(
                                      child: AppButton(
                                        title: 'View File',
                                        size: ButtonSize.sm,
                                        variant: ButtonVariant.outline,
                                        disabled: pending,
                                        onPressed: () => view('/api/tutor/homework/${hw.id}/material'),
                                        icon: Icon(LucideIcons.fileText, size: 14, color: c.foreground),
                                      ),
                                    ),
                                  Expanded(
                                    child: AppButton(
                                      title: 'View Submissions',
                                      size: ButtonSize.sm,
                                      disabled: pending,
                                      onPressed: () => context.push('${profile.role == UserRole.admin ? '/admin' : '/tutor'}/homework/${hw.id}/submissions'),
                                      icon: const Icon(LucideIcons.eye, size: 14, color: Palette.white),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        ),
                      );
                    },
                  ),
              ShowMore(remaining: hwRows.remaining, pageSize: hwRows.pageSize, onTap: hwRows.showMore),
              if (hwRows.remaining == 0 && (data.data?.hasMore ?? false))
                AppButton(
                  title: data.refreshing || data.loading ? 'Loading…' : 'Load older homework',
                  variant: ButtonVariant.ghost,
                  loading: data.refreshing || data.loading,
                  onPressed: () => hwLimit.value += _hwPage,
                ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Create / Edit homework sheet; owns the form state so the sheet re-renders as fields change.
class _HomeworkFormSheet extends HookConsumerWidget {
  final Homework? editing;
  final _Mode initialMode;
  final _Form initial;
  final List<Batch> batches;
  final Map<String, List<_StudentOption>> studentsByBatch;
  /// Recent homework offered by "Use previous as template" (empty when editing).
  final List<Homework> templates;
  final Future<bool> Function(_Form form, _Mode mode) onSubmit;
  const _HomeworkFormSheet({required this.editing, required this.initialMode, required this.initial, required this.batches, required this.studentsByBatch, required this.templates, required this.onSubmit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final form = useState(initial);
    final assignmentMode = useState(initialMode);
    final uploading = useState(false);

    final selectedBatchStudents = useMemoized(() => form.value.batchId.isNotEmpty ? studentsByBatch[form.value.batchId] ?? const <_StudentOption>[] : const <_StudentOption>[], [
      form.value.batchId,
      studentsByBatch,
    ]);

    useEffect(() {
      if (assignmentMode.value != _Mode.individual || form.value.batchId.isEmpty) return null;
      if (selectedBatchStudents.isEmpty) {
        if (form.value.studentId.isNotEmpty) form.value = form.value.copyWith(studentId: '');
        return null;
      }
      if (!selectedBatchStudents.any((s) => s.id == form.value.studentId)) form.value = form.value.copyWith(studentId: selectedBatchStudents[0].id);
      return null;
    }, [assignmentMode.value, form.value.batchId, form.value.studentId, selectedBatchStudents]);

    void handleBatchSelection(String nextBatchId) {
      final next = studentsByBatch[nextBatchId] ?? const <_StudentOption>[];
      final keep = form.value.studentId.isNotEmpty && next.any((s) => s.id == form.value.studentId);
      form.value = form.value.copyWith(batchId: nextBatchId, studentId: keep ? form.value.studentId : next.firstOrNull?.id ?? '');
    }

    Future<void> pickTemplate() async {
      final picked = await showAppSheet<Homework>(
        context,
        title: 'Use previous as template',
        subtitle: 'Prefills title, description, type and attachment.',
        scroll: false,
        builder: (_) => _TemplatePicker(templates: templates, batches: batches),
      );
      if (picked == null || !context.mounted) return;
      haptics.selection();
      final f = form.value;
      // Built directly (not copyWith) so a template without a file clears an earlier template's attachment.
      form.value = _Form(
        title: picked.title,
        description: picked.description ?? '',
        batchId: f.batchId,
        studentId: f.studentId,
        dueDate: f.dueDate,
        homeworkType: picked.homeworkType,
        file: f.file,
        fileUrl: reusableFileUrl(picked.fileUrl),
      );
    }

    Future<void> submit() async {
      if (uploading.value) return; // a double tap must not create the homework twice
      uploading.value = true;
      try {
        final ok = await onSubmit(form.value, assignmentMode.value);
        if (ok && context.mounted) Navigator.of(context).pop();
      } finally {
        if (context.mounted) uploading.value = false;
      }
    }

    return PopScope(
      canPop: !uploading.value,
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
                  if (editing == null && templates.isNotEmpty)
                    AppButton(
                      title: 'Use previous as template',
                      variant: ButtonVariant.secondary,
                      size: ButtonSize.sm,
                      onPressed: uploading.value ? null : pickTemplate,
                      icon: Icon(LucideIcons.copy, size: 14, color: c.foreground),
                    ),
                  AppInput(
                    label: 'Title',
                    placeholder: 'e.g., Chapter 5 Exercises',
                    value: form.value.title,
                    onChanged: (v) => form.value = form.value.copyWith(title: v),
                    required: true,
                  ),
                  AppSelect<HomeworkType>(
                    label: 'Homework Type',
                    value: form.value.homeworkType,
                    options: const [
                      SelectOption(value: HomeworkType.study, label: 'Study (No submission needed)'),
                      SelectOption(value: HomeworkType.write, label: 'Write (Student must submit)'),
                    ],
                    onChanged: (v) => form.value = form.value.copyWith(homeworkType: v),
                    required: true,
                  ),
                  AppInput(
                    label: 'Description',
                    placeholder: 'Instructions or details...',
                    value: form.value.description,
                    onChanged: (v) => form.value = form.value.copyWith(description: v),
                    multiline: true,
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      const AppText('Assign To', variant: TextVariant.label),
                      Segmented<_Mode>(
                        value: assignmentMode.value,
                        options: const [
                          SegmentOption(value: _Mode.batch, label: 'Batch'),
                          SegmentOption(value: _Mode.individual, label: 'Individual'),
                        ],
                        onChanged: (v) => assignmentMode.value = v,
                      ),
                    ],
                  ),
                  AppSelect<String>(
                    label: 'Batch',
                    placeholder: 'Select batch',
                    value: form.value.batchId,
                    options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} - ${b.subject}')],
                    onChanged: handleBatchSelection,
                    required: true,
                  ),
                  if (assignmentMode.value == _Mode.individual)
                    AppSelect<String>(
                      label: 'Student',
                      placeholder: 'Select student',
                      value: form.value.studentId,
                      options: [for (final s in selectedBatchStudents) SelectOption(value: s.id, label: s.label, description: s.fullName != null ? s.email : null)],
                      onChanged: (v) => form.value = form.value.copyWith(studentId: v),
                      required: true,
                      searchable: true,
                      hint: selectedBatchStudents.isEmpty ? 'No active students found in this batch.' : null,
                    ),
                  DateField(
                    label: 'Due Date',
                    value: form.value.dueDate,
                    onChanged: (v) => form.value = form.value.copyWith(dueDate: v),
                    placeholder: 'No due date',
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      const AppText('Attachment (PDF)', variant: TextVariant.label),
                      AppButton(
                        title: form.value.file?.name ?? 'Choose PDF',
                        variant: ButtonVariant.outline,
                        onPressed: () async {
                          final f = await pickDocument(const ['pdf']);
                          if (f != null) form.value = form.value.copyWith(file: f);
                        },
                        icon: Icon(LucideIcons.fileUp, size: 16, color: c.foreground),
                      ),
                      if (editing?.fileUrl != null && editing!.fileUrl!.isNotEmpty)
                        const AppText('Current file will be kept unless you upload a replacement.', variant: TextVariant.small, tone: TextTone.muted)
                      else if (form.value.fileUrl != null && form.value.file == null)
                        const AppText("The template's attachment will be reused unless you upload a replacement.", variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Expanded(
                  flex: 10,
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: uploading.value),
                ),
                Expanded(
                  flex: 14,
                  child: AppButton(
                    title: uploading.value
                        ? 'Saving...'
                        : editing != null
                        ? 'Update Homework'
                        : 'Create Homework',
                    onPressed: submit,
                    loading: uploading.value,
                    disabled: uploading.value,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Recent homework list for "Use previous as template"; pops the picked [Homework].
class _TemplatePicker extends ConsumerWidget {
  final List<Homework> templates;
  final List<Batch> batches;
  const _TemplatePicker({required this.templates, required this.batches});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final batchName = {for (final b in batches) b.id: b.name};
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            addAutomaticKeepAlives: false,
            itemCount: templates.length,
            itemBuilder: (context, i) {
              final h = templates[i];
              final meta = [
                if (batchName[h.batchId] != null) batchName[h.batchId]!,
                h.homeworkType == HomeworkType.write ? 'Write' : 'Study',
                if (h.createdAt != null) formatDisplayDate(h.createdAt),
              ].join(' · ');
              return ListRow(
                title: h.title,
                subtitle: meta,
                padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                left: Icon(h.fileUrl != null && h.fileUrl!.isNotEmpty ? LucideIcons.fileText : LucideIcons.bookOpen, size: 18, color: c.mutedForeground),
                onTap: () => Navigator.of(context).pop(h),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Duplicate sheet: target batch, new due date, optional title edit. Creation goes through the same
/// `/api/tutor/homework` call as "Add Homework" (see `handleDuplicate`).
class _DuplicateSheet extends HookConsumerWidget {
  final Homework source;
  final List<Batch> batches;
  final Map<String, List<_StudentOption>> studentsByBatch;
  final String initialBatchId;
  final String initialDueDate;
  final String today;
  final Future<bool> Function(String title, String batchId, String dueDate) onSubmit;
  const _DuplicateSheet({required this.source, required this.batches, required this.studentsByBatch, required this.initialBatchId, required this.initialDueDate, required this.today, required this.onSubmit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = useState(source.title);
    final batchId = useState(initialBatchId);
    final dueDate = useState(initialDueDate);
    final saving = useState(false);

    final hasFile = source.fileUrl != null && source.fileUrl!.isNotEmpty;
    final srcStudent = source.studentId ?? '';
    final notes = [
      if (hasFile)
        reusableFileUrl(source.fileUrl) != null ? 'The attached PDF will be reused.' : "The attachment can't be copied. Only the text will be duplicated; upload the PDF again via Edit.",
      if (srcStudent.isNotEmpty)
        (studentsByBatch[batchId.value] ?? const []).any((s) => s.id == srcStudent) ? 'Assigned to the same student as the original.' : 'The original was for one student; this copy goes to the whole batch.',
    ];

    Future<void> submit() async {
      saving.value = true;
      try {
        final ok = await onSubmit(title.value, batchId.value, dueDate.value);
        if (ok && context.mounted) Navigator.of(context).pop();
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value,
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
                  AppInput(label: 'Title', value: title.value, onChanged: (v) => title.value = v, required: true),
                  AppSelect<String>(
                    label: 'Batch',
                    placeholder: 'Select batch',
                    value: batchId.value,
                    options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} - ${b.subject}', description: b.id == source.batchId ? 'Original batch' : null)],
                    onChanged: (v) => batchId.value = v,
                    required: true,
                  ),
                  DateField(
                    label: 'Due Date',
                    value: dueDate.value,
                    onChanged: (v) => dueDate.value = v,
                    minimumDate: DateTime.tryParse(today),
                    placeholder: 'No due date',
                  ),
                  for (final n in notes) AppText(n, variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Expanded(
                  flex: 10,
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
                ),
                Expanded(
                  flex: 14,
                  child: AppButton(
                    title: saving.value ? 'Duplicating...' : 'Duplicate',
                    onPressed: submit,
                    loading: saving.value,
                    disabled: batchId.value.isEmpty,
                    icon: const Icon(LucideIcons.copy, size: 16, color: Palette.white),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
