import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/file_validation.dart';
import '../../lib/files.dart';
import '../../lib/monitoring.dart';
import '../../lib/upload.dart';
import '../../models/models.dart' hide FileEntityType, allowedExtensions, fileSizeLimits, maxFilesPerEntity;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';

enum _TestType { hometest, tuition }

enum _Mode { batch, individual }

enum _ViewMode { all, filtered }

const _papersPage = 100;

/// PostgREST embedded aggregate `rel(count)` -> `[{count: n}]`.
int _embeddedCount(Object? v) => v is List && v.isNotEmpty && v.first is Map ? ((v.first as Map)['count'] as num?)?.toInt() ?? 0 : 0;

const _typeOptions = [SelectOption(value: _TestType.hometest, label: 'Home Test'), SelectOption(value: _TestType.tuition, label: 'Tuition Test')];

class _PaperRow {
  final TestPaper paper;
  final String? profileName;
  final String? profileEmail;
  final int submissionCount;
  final int gradedCount;
  final int pendingCount;
  const _PaperRow({required this.paper, this.profileName, this.profileEmail, required this.submissionCount, required this.gradedCount, required this.pendingCount});
}

class _Base {
  final List<Profile> students;
  final List<Batch> batches;
  const _Base({required this.students, required this.batches});
  Map<String, dynamic> toJson() => {
    'students': [for (final s in students) s.toJson()],
    'batches': [for (final b in batches) b.toJson()],
  };
  factory _Base.fromJson(Map<String, dynamic> j) => _Base(
    students: [for (final s in (j['students'] as List? ?? const [])) Profile.fromJson(Map<String, dynamic>.from(s as Map))],
    batches: [for (final b in (j['batches'] as List? ?? const [])) Batch.fromJson(Map<String, dynamic>.from(b as Map))],
  );
}

/// Sheet form values (RN keeps these in screen state shared with the filter section).
class _PaperForm {
  _Mode assignmentMode;
  String selectedBatch;
  String selectedStudent;
  String title;
  String description;
  String testDate;
  _TestType testType;
  PickedFile? file;
  _PaperForm({
    required this.assignmentMode,
    required this.selectedBatch,
    required this.selectedStudent,
    required this.title,
    required this.description,
    required this.testDate,
    required this.testType,
    this.file,
  });
}

class TutorTestPapersScreen extends HookConsumerWidget {
  const TutorTestPapersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final uid = profile.id;
    final today = useMemoized(getTodayIST, const []);

    final selectedBatch = useState('');
    final selectedStudent = useState('');
    final assignmentMode = useState(_Mode.batch);
    final viewMode = useState(_ViewMode.all);
    final searchQuery = useState('');
    final papers = useState<List<_PaperRow>>(const []);
    final papersLoading = useState(false);
    final papersError = useState<Object?>(null);
    // Newest [_papersPage] papers; "Load older" grows the window.
    final papersLimit = useState(_papersPage);
    final papersHasMore = useState(false);

    final base = useAsyncData<_Base>(
      () async {
        final isAdmin = profile.role == UserRole.admin;
        final batchIds = isAdmin
            ? (await supabase.from('batches').select('id').eq('is_active', true)).map((b) => b['id'] as String).toList()
            : (await tutorBatchLinkRows(uid)).map((bt) => bt['batch_id'] as String).toList();
        var batches = <Batch>[];
        var students = <Profile>[];
        if (batchIds.isNotEmpty) {
          final data = await supabase.from('batches').select('*').inFilter('id', batchIds).eq('is_active', true);
          batches = data.map(Batch.fromJson).toList();
          // "Individual student" targets this tutor's own students, not every student in the school.
          final enrolled = await supabase.from('enrollments').select('student_id').inFilter('batch_id', batchIds).eq('is_active', true);
          final ids = enrolled.map((e) => (e['student_id'] ?? '').toString()).where((id) => id.isNotEmpty).toSet().toList();
          if (ids.isNotEmpty) {
            final rows = await supabase.from('profiles').select('*').inFilter('id', ids).eq('role', 'student').order('full_name', ascending: true);
            students = rows.map(Profile.fromJson).toList();
          }
        }
        return _Base(students: students, batches: batches);
      },
      cacheKey: 'tutor-test-papers-base:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: (j) => _Base.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    useEffect(() {
      final d = base.data;
      if (d == null) return null;
      if (d.students.isNotEmpty && selectedStudent.value.isEmpty) selectedStudent.value = d.students[0].id;
      if (d.batches.isNotEmpty && selectedBatch.value.isEmpty) selectedBatch.value = d.batches[0].id;
      return null;
    }, [base.data]);

    final fetchTestPapers = useCallback(() async {
      papersLoading.value = true;
      papersError.value = null;
      final limit = papersLimit.value;
      try {
        // Submission totals and graded totals come back as per-paper aggregates (no per-submission download,
        // no giant `in.(...)` URL). `graded` counts rows with a non-empty grade.
        Future<List<Map<String, dynamic>>> load({required bool withGraded}) {
          var query = supabase
              .from('test_papers')
              .select('*, profiles:student_id(full_name, email), subs:test_submissions(count)${withGraded ? ', graded:test_submissions(count)' : ''}');
          if (profile.role != UserRole.admin) {
            query = query.eq('uploaded_by', uid);
          }
          if (withGraded) query = query.not('graded.grade', 'is', null).neq('graded.grade', '');
          if (viewMode.value == _ViewMode.filtered) {
            if (assignmentMode.value == _Mode.batch && selectedBatch.value.isNotEmpty) {
              query = query.eq('batch_id', selectedBatch.value);
            } else if (assignmentMode.value == _Mode.individual && selectedStudent.value.isNotEmpty) {
              query = query.eq('student_id', selectedStudent.value);
            }
          }
          return query.order('created_at', ascending: false).range(0, limit - 1);
        }

        List<Map<String, dynamic>> data;
        var gradedKnown = true;
        try {
          data = await load(withGraded: true);
        } on PostgrestException catch (e, st) {
          // Filtered embedded count rejected by this PostgREST: keep the list, just without pending counts.
          captureException(e, stack: st, context: {'op': 'test_papers graded count'});
          gradedKnown = false;
          data = await load(withGraded: false);
        }
        if (!context.mounted) return;
        papersHasMore.value = data.length >= limit;
        if (data.isEmpty) {
          papers.value = const [];
          return;
        }
        papers.value = [
          for (final p in data)
            () {
              final total = _embeddedCount(p['subs']);
              final graded = gradedKnown ? _embeddedCount(p['graded']).clamp(0, total) : total;
              final s = (total: total, graded: graded);
              final prof = p['profiles'];
              return _PaperRow(
                paper: TestPaper.fromJson(p),
                profileName: prof is Map ? prof['full_name'] as String? : null,
                profileEmail: prof is Map ? prof['email'] as String? : null,
                submissionCount: s.total,
                gradedCount: s.graded,
                pendingCount: s.total - s.graded,
              );
            }(),
        ];
      } catch (e, st) {
        captureException(e, stack: st);
        // Swallowing this showed "No test papers found." for a network failure, with no way to retry.
        if (context.mounted) papersError.value = e;
      } finally {
        if (context.mounted) papersLoading.value = false;
      }
      // Keyed on what the query actually reads: the default "all" view ignores batch/student, and seeding those
      // from the base data on first load re-ran the paper + submission queries a second time.
    }, [uid, papersLimit.value, viewMode.value == _ViewMode.filtered ? '${assignmentMode.value}:${selectedBatch.value}:${selectedStudent.value}' : 'all']);

    useEffect(() {
      fetchTestPapers();
      return null;
    }, [fetchTestPapers]);
    // Back from grading / the upload wizard: pending counts and new papers show without a manual pull.
    useRouteRefocus(() {
      if (!papersLoading.value) fetchTestPapers();
    });

    final batches = base.data?.batches ?? const <Batch>[];
    final students = base.data?.students ?? const <Profile>[];
    final batchNameById = useMemoized(() => {for (final b in batches) b.id: b.name}, [batches]);

    Future<bool> handleUpload(_PaperForm f) async {
      final targetId = f.assignmentMode == _Mode.batch ? f.selectedBatch : f.selectedStudent;
      if (targetId.isEmpty || f.title.isEmpty) {
        toast.error('Please fill all required fields');
        return false;
      }
      final file = f.file;
      if (file != null) {
        // Same rule as the upload wizard: `FileEntityType.testPaper` (PDF only, 20 MB).
        final v = validateFile(file, FileEntityType.testPaper);
        if (!v.valid) {
          toast.error(v.error ?? 'This file cannot be uploaded');
          return false;
        }
      }
      try {
        String? fileUrl;
        if (file != null) {
          final targetFolder = f.assignmentMode == _Mode.batch ? (batchNameById[f.selectedBatch] ?? 'batch-tests') : 'individual-tests';
          fileUrl = (await uploadFile(file, UploadEntityType.testPaper, subPath: targetFolder.replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), ''))).url;
        }
        await supabase.from('test_papers').insert({
          'batch_id': f.assignmentMode == _Mode.batch ? f.selectedBatch : null,
          'student_id': f.assignmentMode == _Mode.individual ? f.selectedStudent : null,
          'title': f.title,
          'description': f.description.isEmpty ? null : f.description,
          'file_url': fileUrl,
          'test_type': f.testType.name,
          'test_date': f.testDate,
          'uploaded_by': uid,
        });
        // Same alert as the upload wizard (test_paper_upload_screen): students learn about the paper.
        var notified = true;
        try {
          await api<Object?>('/api/notifications/send', body: {
            'title': 'New Test Assigned',
            'message': 'Tutor has assigned a new test: ${f.title}',
            'recipients': f.assignmentMode == _Mode.batch ? 'batch:${f.selectedBatch}' : 'student:${f.selectedStudent}',
            'type': 'test',
            'link': '/student/test-papers',
          });
        } catch (_) {
          notified = false;
        }
        if (notified) {
          toast.success('Test paper uploaded successfully', 'Students have been notified.');
        } else {
          toast.info('Test paper uploaded', 'The notification could not be sent.');
        }
        fetchTestPapers();
        return true;
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to upload test paper'));
        return false;
      }
    }

    Future<bool> handleUpdate(_PaperRow editing, _PaperForm f) async {
      if (f.title.isEmpty) return false;
      try {
        await supabase
            .from('test_papers')
            .update({
              'title': f.title,
              'description': f.description.isEmpty ? null : f.description,
              'test_type': f.testType.name,
              'test_date': f.testDate,
              'batch_id': f.assignmentMode == _Mode.batch ? f.selectedBatch : null,
              'student_id': f.assignmentMode == _Mode.individual ? f.selectedStudent : null,
            })
            .eq('id', editing.paper.id);
        toast.success('Test paper updated successfully');
        fetchTestPapers();
        return true;
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to update test paper'));
        return false;
      }
    }

    /// RN shares the sheet's mode/batch/student with the filter section; mirror the final values back.
    void syncFromForm(_PaperForm f) {
      assignmentMode.value = f.assignmentMode;
      selectedBatch.value = f.selectedBatch;
      selectedStudent.value = f.selectedStudent;
    }

    Future<void> openSheet({
      required String sheetTitle,
      required bool withFile,
      required _PaperForm initial,
      required String submitLabel,
      required String busyLabel,
      required Future<bool> Function(_PaperForm) onSubmit,
    }) async {
      final result = await showAppSheet<_PaperForm>(
        context,
        title: sheetTitle,
        scroll: false,
        builder: (_) => _PaperFormSheet(initial: initial, withFile: withFile, batches: batches, students: students, submitLabel: submitLabel, busyLabel: busyLabel, onSubmit: onSubmit),
      );
      if (result != null) syncFromForm(result);
    }

    void openUploadModal() {
      openSheet(
        sheetTitle: 'Upload Test Paper',
        withFile: true,
        initial: _PaperForm(
          assignmentMode: assignmentMode.value,
          selectedBatch: selectedBatch.value,
          selectedStudent: selectedStudent.value,
          title: '',
          description: '',
          testDate: today,
          testType: _TestType.hometest,
        ),
        submitLabel: 'Upload',
        busyLabel: 'Uploading',
        onSubmit: handleUpload,
      );
    }

    void openEditModal(_PaperRow row) {
      final paper = row.paper;
      final mode = paper.studentId != null ? _Mode.individual : _Mode.batch;
      // The list filter only follows the sheet on submit (openSheet's syncFromForm); setting it here left
      // the list filtered to this paper's batch/student when the tutor cancelled.
      openSheet(
        sheetTitle: 'Edit Test Paper',
        withFile: false,
        initial: _PaperForm(
          assignmentMode: mode,
          selectedBatch: paper.batchId ?? '',
          selectedStudent: paper.studentId ?? '',
          title: paper.title,
          description: paper.description ?? '',
          testDate: paper.testDate,
          testType: paper.testType == TestPaperType.tuition ? _TestType.tuition : _TestType.hometest,
        ),
        submitLabel: 'Save Changes',
        busyLabel: 'Saving',
        onSubmit: (f) => handleUpdate(row, f),
      );
    }

    Future<void> handleDelete(TestPaper paper) async {
      if (!await confirm(context, 'Are you sure you want to delete this test paper? This will also remove any associated results entries.', destructive: true, confirmLabel: 'Delete')) return;
      try {
        final linkedExams = await supabase.from('exams').select('id').or('name.ilike.%[TP:${paper.id}]%,description.ilike.%[TP:${paper.id}]%');
        for (final exam in linkedExams) {
          try {
            await api<Object?>('/api/tutor/marks?examId=${exam['id']}&deleteTestPaper=false', method: 'DELETE');
          } catch (err, st) {
            captureException(err, stack: st, context: {'op': 'Failed to clean up exam result'});
          }
        }
        await supabase.from('test_papers').delete().eq('id', paper.id);
        toast.success('Test paper deleted');
        fetchTestPapers();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to delete test paper');
      }
    }

    final filteredBySearch = useMemoized(() {
      final q = searchQuery.value.trim().toLowerCase();
      if (q.isEmpty) return papers.value;
      return papers.value.where((p) {
        final batchName = batchNameById[p.paper.batchId ?? ''] ?? '';
        final studentLabel = p.profileName ?? p.profileEmail ?? '';
        return p.paper.title.toLowerCase().contains(q) || (p.paper.description ?? '').toLowerCase().contains(q) || batchName.toLowerCase().contains(q) || studentLabel.toLowerCase().contains(q);
      }).toList();
    }, [papers.value, searchQuery.value, batchNameById]);
    final paperRows = useWindowed(filteredBySearch);

    final stats = useMemoized(() {
      final list = papers.value;
      // A paper dated today has been sat: marks entry loads it (`lte('test_date', today)`), so it is not upcoming.
      return (total: list.length, upcoming: list.where((p) => p.paper.testDate.compareTo(today) > 0).length, pendingGrading: list.fold<int>(0, (acc, p) => acc + p.pendingCount));
    }, [papers.value, today]);

    Widget targetSelect() => assignmentMode.value == _Mode.batch
        ? AppSelect<String>(
            label: 'Target Batch',
            value: selectedBatch.value,
            options: batches.isNotEmpty ? [for (final b in batches) SelectOption(value: b.id, label: b.name)] : const [SelectOption(value: '', label: 'No batches found')],
            onChanged: (v) => selectedBatch.value = v,
            required: true,
          )
        : AppSelect<String>(
            label: 'Target Student',
            value: selectedStudent.value,
            options: students.isNotEmpty
                ? [for (final s in students) SelectOption(value: s.id, label: s.fullName ?? s.email, description: s.fullName != null ? s.email : null)]
                : const [SelectOption(value: '', label: 'No students found')],
            onChanged: (v) => selectedStudent.value = v,
            searchable: true,
            required: true,
          );

    Widget meta(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 13, color: c.mutedForeground),
        // Flexible: a long student name / email target overflowed the card at 320 dp.
        Flexible(child: AppText(text, variant: TextVariant.small, tone: TextTone.muted)),
      ],
    );

    return AppScreen(
      refreshing: base.refreshing,
      onRefresh: () => Future.wait([base.refresh(), fetchTestPapers()]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.md,
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('Test Papers', variant: TextVariant.title),
                    AppText('Manage and monitor your student assessments', variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
              AppButton(
                title: 'Upload New',
                size: ButtonSize.sm,
                onPressed: openUploadModal,
                icon: const Icon(LucideIcons.upload, size: 16, color: Palette.white),
              ),
            ],
          ),
          if (base.loading && base.data == null)
            const SkeletonList(count: 3)
          else if (base.error != null && base.data == null)
            ErrorState(error: base.error, onRetry: base.refetch)
          else ...[
            Container(
              padding: const EdgeInsets.all(Spacing.lg),
              decoration: BoxDecoration(color: Palette.slate[900], borderRadius: BorderRadius.circular(Radii.xl)),
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth;
                  final three = w >= 96 * 3 + Spacing.md * 2;
                  final tileW = three ? (w - Spacing.md * 2) / 3 : (w - Spacing.md) / 2;
                  final tiles = [
                    (label: 'Total Papers', value: stats.total, note: 'Files', color: Palette.cyan[400]!),
                    (label: 'Pending Grading', value: stats.pendingGrading, note: 'To Review', color: stats.pendingGrading > 0 ? Palette.amber[400]! : Palette.emerald[400]!),
                    (label: 'Upcoming Tests', value: stats.upcoming, note: 'Scheduled', color: Palette.indigo[400]!),
                  ];
                  return Wrap(
                    spacing: Spacing.md,
                    runSpacing: Spacing.md,
                    children: [
                      for (var i = 0; i < tiles.length; i++)
                        SizedBox(
                          width: !three && i == tiles.length - 1 ? w : tileW,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              AppText(tiles[i].label.toUpperCase(), variant: TextVariant.small, color: Palette.slate[400], style: const TextStyle(letterSpacing: 0.6)),
                              AppText('${tiles[i].value}', variant: TextVariant.title, color: tiles[i].color),
                              AppText(tiles[i].note, variant: TextVariant.small, color: Palette.slate[500]),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Segmented<_ViewMode>(
                    value: viewMode.value,
                    options: const [
                      SegmentOption(value: _ViewMode.all, label: 'All'),
                      SegmentOption(value: _ViewMode.filtered, label: 'Filtered'),
                    ],
                    onChanged: (v) => viewMode.value = v,
                  ),
                  if (viewMode.value == _ViewMode.filtered) ...[
                    Segmented<_Mode>(
                      value: assignmentMode.value,
                      options: const [
                        SegmentOption(value: _Mode.batch, label: 'Batch'),
                        SegmentOption(value: _Mode.individual, label: 'Student'),
                      ],
                      onChanged: (v) => assignmentMode.value = v,
                    ),
                    targetSelect(),
                  ],
                  AppInput(
                    placeholder: 'Search...',
                    value: searchQuery.value,
                    onChanged: (v) => searchQuery.value = v,
                    left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
                  ),
                ],
              ),
            ),
            if (papersLoading.value && papers.value.isEmpty)
              const SkeletonList(count: 3)
            else if (papersError.value != null && papers.value.isEmpty)
              ErrorState(error: papersError.value, onRetry: fetchTestPapers)
            else if (filteredBySearch.isEmpty)
              EmptyState(
                title: 'No test papers found.',
                icon: Icon(LucideIcons.fileText, size: 26, color: c.mutedForeground),
              )
            else
              for (final row in paperRows.visible)
                Builder(
                  key: ValueKey(row.paper.id),
                  builder: (context) {
                    final paper = row.paper;
                    final isUpcoming = paper.testDate.compareTo(today) > 0;
                    final hasPending = row.pendingCount > 0;
                    final targetLabel = paper.studentId != null ? 'Student: ${row.profileName ?? row.profileEmail ?? 'Unknown'}' : 'Batch: ${batchNameById[paper.batchId ?? ''] ?? 'Unknown'}';
                    return RepaintBoundary(
                      child: AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: Spacing.sm,
                            runSpacing: Spacing.sm,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              AppText(paper.title, variant: TextVariant.subheading),
                              if (hasPending) AppBadge(label: '${row.pendingCount} pending', tone: BadgeTone.primary),
                              if (isUpcoming) const AppBadge(label: 'Upcoming', tone: BadgeTone.warning),
                            ],
                          ),
                          if (paper.description != null && paper.description!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: AppText(paper.description!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(top: Spacing.sm),
                            child: Wrap(
                              spacing: Spacing.md,
                              runSpacing: Spacing.sm,
                              children: [
                                meta(LucideIcons.calendar, formatDisplayDate(paper.testDate)),
                                meta(LucideIcons.target, targetLabel),
                                meta(LucideIcons.fileText, paper.testType == TestPaperType.tuition ? 'Tuition Test' : 'Home Test'),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: Spacing.md),
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Expanded(
                                  child: AppButton(
                                    title: hasPending ? 'Grade (${row.pendingCount})' : 'Submissions',
                                    size: ButtonSize.sm,
                                    variant: hasPending ? ButtonVariant.primary : ButtonVariant.outline,
                                    onPressed: () => context.push('${profile.role == UserRole.admin ? '/admin' : '/tutor'}/test-papers/${paper.id}/submissions'),
                                    icon: Icon(LucideIcons.users, size: 14, color: hasPending ? Palette.white : c.foreground),
                                  ),
                                ),
                                AppButton(
                                  title: 'View',
                                  size: ButtonSize.sm,
                                  variant: ButtonVariant.outline,
                                  onPressed: () => openFile('/api/test-papers/${paper.id}/view').catchError((e) => toast.error(errorMessage(e, 'Unable to open file'))),
                                ),
                                AppIconButton(
                                  label: 'Edit',
                                  size: 40,
                                  onPressed: () => openEditModal(row),
                                  icon: Icon(LucideIcons.penLine, size: 18, color: c.mutedForeground),
                                ),
                                AppIconButton(
                                  label: 'Delete',
                                  size: 40,
                                  onPressed: () => handleDelete(paper),
                                  icon: Icon(LucideIcons.trash2, size: 18, color: c.destructive),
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
            ShowMore(remaining: paperRows.remaining, pageSize: paperRows.pageSize, onTap: paperRows.showMore),
            if (paperRows.remaining == 0 && papersHasMore.value)
              AppButton(
                title: papersLoading.value ? 'Loading…' : 'Load older papers',
                variant: ButtonVariant.ghost,
                loading: papersLoading.value,
                onPressed: () => papersLimit.value += _papersPage,
              ),
          ],
        ],
      ),
    );
  }
}

/// Upload / Edit sheet. Owns the form state (RN kept it in screen state and re-rendered the Sheet).
class _PaperFormSheet extends HookConsumerWidget {
  final _PaperForm initial;
  final bool withFile;
  final List<Batch> batches;
  final List<Profile> students;
  final String submitLabel;
  final String busyLabel;
  final Future<bool> Function(_PaperForm) onSubmit;
  const _PaperFormSheet({required this.initial, required this.withFile, required this.batches, required this.students, required this.submitLabel, required this.busyLabel, required this.onSubmit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final assignmentMode = useState(initial.assignmentMode);
    final selectedBatch = useState(initial.selectedBatch);
    final selectedStudent = useState(initial.selectedStudent);
    final title = useState(initial.title);
    final description = useState(initial.description);
    final testDate = useState(initial.testDate);
    final testType = useState(initial.testType);
    final file = useState<PickedFile?>(initial.file);
    final uploading = useState(false);

    _PaperForm current() => _PaperForm(
      assignmentMode: assignmentMode.value,
      selectedBatch: selectedBatch.value,
      selectedStudent: selectedStudent.value,
      title: title.value,
      description: description.value,
      testDate: testDate.value,
      testType: testType.value,
      file: file.value,
    );

    Future<void> handlePick() async {
      final picked = await pickDocument(const ['pdf']);
      if (picked == null) return;
      file.value = picked;
      if (title.value.isEmpty) title.value = picked.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    }

    Future<void> submit() async {
      uploading.value = true;
      try {
        final ok = await onSubmit(current());
        if (ok && context.mounted) Navigator.of(context).pop(current());
      } finally {
        if (context.mounted) uploading.value = false;
      }
    }

    final uploadDisabled = uploading.value || title.value.trim().isEmpty || (assignmentMode.value == _Mode.batch ? selectedBatch.value.isEmpty : selectedStudent.value.isEmpty);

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
                  Segmented<_Mode>(
                    value: assignmentMode.value,
                    options: const [
                      SegmentOption(value: _Mode.batch, label: 'Batch'),
                      SegmentOption(value: _Mode.individual, label: 'Student'),
                    ],
                    onChanged: (v) => assignmentMode.value = v,
                  ),
                  if (assignmentMode.value == _Mode.batch)
                    AppSelect<String>(
                      label: 'Target Batch',
                      value: selectedBatch.value,
                      options: batches.isNotEmpty ? [for (final b in batches) SelectOption(value: b.id, label: b.name)] : const [SelectOption(value: '', label: 'No batches found')],
                      onChanged: (v) => selectedBatch.value = v,
                      required: true,
                    )
                  else
                    AppSelect<String>(
                      label: 'Target Student',
                      value: selectedStudent.value,
                      options: students.isNotEmpty
                          ? [for (final s in students) SelectOption(value: s.id, label: s.fullName ?? s.email, description: s.fullName != null ? s.email : null)]
                          : const [SelectOption(value: '', label: 'No students found')],
                      onChanged: (v) => selectedStudent.value = v,
                      searchable: true,
                      required: true,
                    ),
                  AppInput(label: 'Title', value: title.value, onChanged: (v) => title.value = v, placeholder: 'e.g. Chapter 3 Assessment', required: true),
                  AppInput(label: 'Description', value: description.value, onChanged: (v) => description.value = v, placeholder: 'Optional details', multiline: true),
                  DateField(label: 'Date', value: testDate.value, onChanged: (v) => testDate.value = v),
                  AppSelect<_TestType>(label: 'Type', value: testType.value, options: _typeOptions, onChanged: (v) => testType.value = v),
                  if (withFile)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 6,
                      children: [
                        const AppText('PDF File', variant: TextVariant.label),
                        AppButton(
                          title: file.value?.name ?? 'Choose PDF',
                          variant: ButtonVariant.outline,
                          onPressed: handlePick,
                          icon: Icon(LucideIcons.fileUp, size: 16, color: c.foreground),
                        ),
                        if (file.value?.size != null && file.value!.size! > 0) AppText(formatFileSize(file.value!.size!), variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: AppButton(title: uploading.value ? busyLabel : submitLabel, onPressed: submit, loading: uploading.value, disabled: uploadDisabled, fullWidth: true),
          ),
        ],
      ),
    );
  }
}
