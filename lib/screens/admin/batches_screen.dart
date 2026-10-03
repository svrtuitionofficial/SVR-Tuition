import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../models/batch.dart';
import '../../models/profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/check_row.dart';
import 'components/paged_select.dart';

typedef _Row = Map<String, dynamic>;

class _BatchRow {
  final Batch batch;
  final int studentCount;
  final int tutorCount;
  final List<Profile> tutors;
  const _BatchRow({required this.batch, required this.studentCount, required this.tutorCount, required this.tutors});

  factory _BatchRow.fromJson(_Row j) => _BatchRow(
    batch: Batch.fromJson(_Row.from(j['batch'] as Map)),
    studentCount: (j['student_count'] as num?)?.toInt() ?? 0,
    tutorCount: (j['tutor_count'] as num?)?.toInt() ?? 0,
    tutors: _profiles(j['tutors']),
  );
  _Row toJson() => {'batch': batch.toJson(), 'student_count': studentCount, 'tutor_count': tutorCount, 'tutors': tutors.map((t) => t.toJson()).toList()};
}

List<Profile> _profiles(Object? v) => ((v as List?) ?? const []).map((e) => Profile.fromJson(_Row.from(e as Map))).toList();

class _Data {
  final List<_BatchRow> batches;
  final List<Profile> tutors;
  final List<Profile> students;
  const _Data({required this.batches, required this.tutors, required this.students});

  factory _Data.fromJson(_Row j) =>
      _Data(batches: ((j['batches'] as List?) ?? const []).map((e) => _BatchRow.fromJson(_Row.from(e as Map))).toList(), tutors: _profiles(j['tutors']), students: _profiles(j['students']));
  _Row toJson() => {'batches': batches.map((b) => b.toJson()).toList(), 'tutors': tutors.map((t) => t.toJson()).toList(), 'students': students.map((s) => s.toJson()).toList()};
}

class _Form {
  final String name, standard, description;
  final int capacity;
  final List<String> tutorIds, studentIds;
  const _Form({this.name = '', this.standard = '', this.description = '', this.capacity = 30, this.tutorIds = const [], this.studentIds = const []});
  _Form copyWith({String? name, String? standard, String? description, int? capacity, List<String>? tutorIds, List<String>? studentIds}) => _Form(
    name: name ?? this.name,
    standard: standard ?? this.standard,
    description: description ?? this.description,
    capacity: capacity ?? this.capacity,
    tutorIds: tutorIds ?? this.tutorIds,
    studentIds: studentIds ?? this.studentIds,
  );
}

const _steps = ['Details', 'Mentor', 'Students', 'Review'];

/// Starts [f] now; a failure resolves to null instead of surfacing as an unhandled async error before it is awaited.
Future<List<_Row>?> _settle(Future<List<_Row>> f) => f.then<List<_Row>?>((v) => v, onError: (_) => null);

Future<_Data> _loadData() async {
  // One parallel round (was three sequential: batches -> enrollments + links -> tutor profiles). The
  // `batch_id in (every batch)` filters matched every row anyway, so they are dropped; tutor names come
  // embedded on the link rows. Growing tables page past PostgREST's 1000-row cap.
  final tutorsF = _settle(supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').eq('is_active', true));
  final studentsF = _settle(selectAll((f, t) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('id').range(f, t)));
  final batchesF = _settle(supabase.from('batches').select('id, name, subject, description, capacity, schedule, is_active').order('created_at', ascending: false));
  final enrollmentsF = _settle(selectAll((f, t) => supabase.from('enrollments').select('batch_id, student_id').eq('is_active', true).order('id').range(f, t)));
  final linksF = _settle(selectAll((f, t) => supabase.from('batch_tutors').select('batch_id, tutor_id, profiles:tutor_id(id, full_name, email)').order('id').range(f, t)));
  final batchRows = await batchesF ?? (throw Exception('Failed to fetch batches'));
  final enrollmentRows = await enrollmentsF;
  final tutorLinks = await linksF;
  if (batchRows.isNotEmpty && (enrollmentRows == null || tutorLinks == null)) throw Exception('Failed to fetch batches');
  final tutorsRes = await tutorsF ?? (throw Exception('Failed to fetch tutors'));
  final studentsRes = await studentsF ?? (throw Exception('Failed to fetch students'));
  // Count only enrollments of students who still have an active profile: the roster screen and the edit
  // wizard both drop deactivated students, so counting them here gave one batch three different numbers.
  final activeStudentIds = studentsRes.map((s) => s['id'] as String).toSet();
  final studentCount = <String, int>{};
  for (final e in enrollmentRows ?? const <_Row>[]) {
    if (!activeStudentIds.contains(e['student_id'])) continue;
    final batchId = e['batch_id'] as String;
    studentCount[batchId] = (studentCount[batchId] ?? 0) + 1;
  }
  final tutorsByBatch = <String, List<Profile>>{};
  for (final l in tutorLinks ?? const <_Row>[]) {
    final p = l['profiles'];
    if (p is Map) (tutorsByBatch[l['batch_id'] as String] ??= []).add(Profile.fromJson(_Row.from(p)));
  }
  final batches = batchRows.map((raw) {
    final b = Batch.fromJson(raw);
    final tutors = tutorsByBatch[b.id] ?? const <Profile>[];
    return _BatchRow(batch: b, studentCount: studentCount[b.id] ?? 0, tutorCount: tutors.length, tutors: tutors);
  }).toList();
  return _Data(batches: batches, tutors: tutorsRes.map(Profile.fromJson).toList(), students: studentsRes.map(Profile.fromJson).toList());
}

/// Inactive batches fade toward the page colour: a foreground tint instead of an Opacity layer per card.
Widget _dimmed(bool on, Color bg, Widget child) =>
    on ? DecoratedBox(position: DecorationPosition.foreground, decoration: BoxDecoration(color: bg.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(Radii.xl)), child: child) : child;

/// Width >= 900: cards two per row.
List<Widget> _pairUp(bool wide, List<Widget> cards) => !wide
    ? cards
    : [
        for (var i = 0; i < cards.length; i += 2)
          Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.md, children: [Expanded(child: cards[i]), Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink())]),
      ];

class AdminBatchesScreen extends HookConsumerWidget {
  const AdminBatchesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final layout = useLayout();
    final data = useAsyncData<_Data>(_loadData, cacheKey: 'admin-batches-list', decode: (j) => _Data.fromJson(_Row.from(j as Map)), encode: (v) => v.toJson());

    final search = useState('');
    final q = useDebounced(search.value, const Duration(milliseconds: 300)) ?? search.value;
    final togglingId = useState<String?>(null);

    final batches = data.data?.batches ?? const <_BatchRow>[];
    final tutors = data.data?.tutors ?? const <Profile>[];
    final students = data.data?.students ?? const <Profile>[];

    final filtered = useMemoized(() {
      final term = q.trim().toLowerCase();
      return batches.where((b) => term.isEmpty || b.batch.name.toLowerCase().contains(term) || b.batch.subject.toLowerCase().contains(term)).toList();
    }, [batches, q]);
    final rows = useWindowed(filtered);

    Future<void> openWizard(_BatchRow? editing, _Form initial) => showAppSheet<void>(
      context,
      header: const SizedBox.shrink(),
      scroll: false,
      builder: (_) => _BatchWizard(editing: editing, initial: initial, tutors: tutors, students: students, onSaved: data.refetch),
    );

    Future<void> openEdit(_BatchRow row) async {
      List<_Row> enrolled;
      try {
        enrolled = await supabase.from('enrollments').select('student_id').eq('batch_id', row.batch.id).eq('is_active', true);
      } catch (_) {
        toast.error('Failed to load enrolled students for this batch');
        return;
      }
      final activeStudentIds = students.map((s) => s.id).toSet();
      final activeTutorIds = tutors.map((t) => t.id).toSet();
      final rawStudentIds = enrolled.map((e) => e['student_id'] as String).toList();
      final studentIds = rawStudentIds.where(activeStudentIds.contains).toList();
      final rawTutorIds = row.tutors.map((t) => t.id).toList();
      final tutorIds = rawTutorIds.where(activeTutorIds.contains).toList();
      if (rawStudentIds.length - studentIds.length > 0) toast.info('${rawStudentIds.length - studentIds.length} inactive/missing student(s) were hidden from this edit view');
      if (rawTutorIds.length - tutorIds.length > 0) toast.info('${rawTutorIds.length - tutorIds.length} inactive/missing mentor(s) were hidden from this edit view');
      if (!context.mounted) return;
      await openWizard(
        row,
        _Form(name: row.batch.name, standard: row.batch.subject, description: row.batch.description ?? '', capacity: row.batch.capacity, tutorIds: tutorIds, studentIds: studentIds),
      );
    }

    Future<void> toggleActive(_BatchRow row) async {
      // Deactivating pulls the batch out from under its students; every other destructive action confirms first.
      if (row.batch.isActive) {
        final ok = await confirm(
          context,
          'Deactivate "${row.batch.name}"? Its ${row.studentCount} student(s) lose access to this batch until it is restored.',
          title: 'Deactivate batch',
          confirmLabel: 'Deactivate',
          destructive: true,
        );
        if (!ok) return;
      }
      togglingId.value = row.batch.id;
      try {
        await supabase.from('batches').update({'is_active': !row.batch.isActive}).eq('id', row.batch.id);
      } catch (_) {
        togglingId.value = null;
        toast.error('Failed to update status');
        return;
      }
      togglingId.value = null;
      toast.success('Batch ${!row.batch.isActive ? 'activated' : 'deactivated'}');
      await data.refetch();
    }

    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;

    return AppScreen(
      refreshing: data.refreshing,
      onRefresh: data.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('Batches', variant: TextVariant.title),
                    AppText('Manage standard-based batches, mentors, and student groups', variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
              AppButton(
                title: 'Create Batch',
                size: ButtonSize.sm,
                onPressed: () => openWizard(null, const _Form()),
                icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
              ),
            ],
          ),
          AppInput(
            placeholder: 'Search by batch name or standard...',
            value: search.value,
            onChanged: (v) => search.value = v,
            left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
          ),
          if (search.value != q || data.refreshing) const AppText('Updating batch results...', variant: TextVariant.small, tone: TextTone.muted),
          if (data.loading && data.data == null)
            const SkeletonList(count: 3)
          else if (data.error != null && data.data == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else if (filtered.isEmpty)
            const EmptyState(title: 'No batches found')
          else
            ..._pairUp(layout.isWide, [
            for (final b in rows.visible)
              RepaintBoundary(
                key: ValueKey(b.batch.id),
                child: _dimmed(
                !b.batch.isActive,
                c.background,
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(child: AppText(b.batch.name, variant: TextVariant.heading, maxLines: 1)),
                          AppBadge(label: b.batch.isActive ? 'Active' : 'Inactive', tone: b.batch.isActive ? BadgeTone.success : BadgeTone.destructive),
                        ],
                      ),
                      AppText('Standard: ${b.batch.subject}', variant: TextVariant.caption, color: indigo),
                      if (b.batch.description?.isNotEmpty ?? false)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: AppText(b.batch.description!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: Spacing.sm,
                          runSpacing: Spacing.xs,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 4,
                              children: [
                                Icon(LucideIcons.users, size: 14, color: c.mutedForeground),
                                AppText('${b.studentCount} student(s)', variant: TextVariant.small, tone: TextTone.muted),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 4,
                              children: [
                                Icon(LucideIcons.userCog, size: 14, color: c.mutedForeground),
                                AppText('${b.tutorCount} mentor(s)', variant: TextVariant.small, tone: TextTone.muted),
                              ],
                            ),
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
                                title: 'Students',
                                size: ButtonSize.sm,
                                variant: ButtonVariant.outline,
                                onPressed: () => context.push('/admin/batches/${b.batch.id}/enrollments'),
                                icon: Icon(LucideIcons.users, size: 14, color: c.foreground),
                              ),
                            ),
                            AppIconButton(
                              label: 'Edit batch',
                              size: 44,
                              onPressed: () => openEdit(b),
                              icon: Icon(LucideIcons.pencil, size: 18, color: c.foreground),
                            ),
                            AppIconButton(
                              label: b.batch.isActive ? 'Deactivate batch' : 'Restore batch',
                              size: 44,
                              onPressed: togglingId.value == b.batch.id ? null : () => toggleActive(b),
                              icon: b.batch.isActive ? Icon(LucideIcons.trash2, size: 18, color: Palette.red[600]) : Icon(LucideIcons.rotateCcw, size: 18, color: Palette.emerald[600]),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                ),
              ),
            ]),
          ShowMore(remaining: rows.remaining, pageSize: rows.pageSize, onTap: rows.showMore),
        ],
      ),
    );
  }
}

/// 4-step create/edit wizard. Owns step + form state so the sheet re-renders on its own.
class _BatchWizard extends HookConsumerWidget {
  final _BatchRow? editing;
  final _Form initial;
  final List<Profile> tutors;
  final List<Profile> students;
  final Future<void> Function() onSaved;
  const _BatchWizard({required this.editing, required this.initial, required this.tutors, required this.students, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final step = useState(1);
    final form = useState(initial);
    final studentSearch = useState('');
    final sq = useDebounced(studentSearch.value, const Duration(milliseconds: 300)) ?? studentSearch.value;
    final saving = useState(false);
    final f = form.value;

    final filteredStudents = useMemoized(() {
      final term = sq.trim().toLowerCase();
      return students.where((s) => term.isEmpty || (s.fullName ?? '').toLowerCase().contains(term) || s.email.toLowerCase().contains(term)).toList();
    }, [students, sq]);
    // A batch can hold hundreds of students: page the check rows inside the sheet.
    final studentRows = useWindowed(filteredStudents);

    void next() {
      if (step.value == 1 && (f.name.trim().isEmpty || f.standard.trim().isEmpty)) {
        toast.error('Batch name and standard are required');
        return;
      }
      if (step.value == 2 && f.tutorIds.isEmpty) {
        toast.error('Assign at least one mentor before continuing');
        return;
      }
      step.value = min(4, step.value + 1);
    }

    void toggleId(bool tutor, String id) {
      final list = tutor ? f.tutorIds : f.studentIds;
      final nextList = list.contains(id) ? list.where((x) => x != id).toList() : [...list, id];
      form.value = tutor ? f.copyWith(tutorIds: nextList) : f.copyWith(studentIds: nextList);
    }

    final allFilteredSelected = filteredStudents.isNotEmpty && filteredStudents.every((s) => f.studentIds.contains(s.id));
    void toggleFiltered() {
      final ids = filteredStudents.map((s) => s.id).toList();
      form.value = f.copyWith(studentIds: allFilteredSelected ? f.studentIds.where((id) => !ids.contains(id)).toList() : {...f.studentIds, ...ids}.toList());
    }

    Future<void> submit() async {
      if (f.name.trim().isEmpty || f.standard.trim().isEmpty) {
        toast.error('Batch name and standard are required');
        return;
      }
      final activeTutorIds = tutors.map((t) => t.id).toSet();
      final activeStudentIds = students.map((s) => s.id).toSet();
      final validTutorIds = f.tutorIds.where(activeTutorIds.contains).toList();
      final validStudentIds = f.studentIds.where(activeStudentIds.contains).toList();
      if (validTutorIds.isEmpty) {
        toast.error('Assign at least one active mentor before saving');
        return;
      }
      if (f.tutorIds.length - validTutorIds.length > 0) toast.info('${f.tutorIds.length - validTutorIds.length} missing/inactive mentor(s) were removed before saving');
      if (f.studentIds.length - validStudentIds.length > 0) toast.info('${f.studentIds.length - validStudentIds.length} missing/inactive student(s) were removed before saving');
      saving.value = true;
      try {
        final result = await api<Map<String, dynamic>>(
          '/api/admin/batches/with-links',
          method: editing != null ? 'PATCH' : 'POST',
          body: {
            'id': editing?.batch.id,
            'name': f.name.trim(),
            'standard': f.standard.trim(),
            'description': f.description.trim(),
            'capacity': max(max(f.capacity, validStudentIds.length), 1),
            // The route rewrites `schedule` on every PATCH; send the stored one back so an edit here does not
            // wipe the class days/time the capacity heatmap reads.
            if (editing?.batch.schedule != null) 'schedule': editing!.batch.schedule,
            'tutorIds': validTutorIds,
            'studentIds': validStudentIds,
          },
        );
        final skipped = result['skippedStudentIds'] as List?;
        if (skipped != null && skipped.isNotEmpty) toast.info('${skipped.length} inactive/missing student(s) were skipped during save');
        final message = result['message'] as String?;
        toast.success(message?.isNotEmpty ?? false ? message! : (editing != null ? 'Batch updated successfully' : 'Batch created successfully'));
        if (context.mounted) Navigator.of(context).pop();
        await onSaved();
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to save batch'));
      } finally {
        saving.value = false;
      }
    }

    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final selectedTutors = f.tutorIds.map((id) => tutors.where((t) => t.id == id).firstOrNull).whereType<Profile>().toList();
    final selectedStudents = f.studentIds.map((id) => students.where((s) => s.id == id).firstOrNull).whereType<Profile>().toList();

    Widget reviewBox(List<Widget> children) => Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: children),
    );

    final body = switch (step.value) {
      1 => [
        AppInput(
          label: 'Batch Name',
          required: true,
          placeholder: 'e.g., Class 10 - A',
          value: f.name,
          onChanged: (v) => form.value = form.value.copyWith(name: v),
        ),
        AppInput(
          label: 'Standard',
          required: true,
          placeholder: 'e.g., 10th Standard',
          value: f.standard,
          onChanged: (v) => form.value = form.value.copyWith(standard: v),
        ),
        AppInput(
          label: 'Description',
          placeholder: 'Brief description...',
          value: f.description,
          onChanged: (v) => form.value = form.value.copyWith(description: v),
          multiline: true,
        ),
        AppInput(
          label: 'Capacity',
          keyboardType: TextInputType.number,
          value: '${f.capacity}',
          onChanged: (v) => form.value = form.value.copyWith(capacity: int.tryParse(RegExp(r'^\d+').stringMatch(v.trim()) ?? '') ?? 0),
        ),
      ],
      2 => [
        AppText('${f.tutorIds.length} selected', variant: TextVariant.caption, tone: TextTone.muted),
        if (tutors.isEmpty)
          const AppText('No mentors available', variant: TextVariant.caption, tone: TextTone.muted)
        else
          for (final t in tutors) CheckRow(key: ValueKey(t.id), checked: f.tutorIds.contains(t.id), onToggle: () => toggleId(true, t.id), title: t.displayName, subtitle: t.email),
        const AppText('The first selected mentor is saved as primary mentor for this batch.', variant: TextVariant.small, tone: TextTone.muted),
      ],
      3 => [
        AppInput(
          placeholder: 'Search students by name or email',
          value: studentSearch.value,
          onChanged: (v) => studentSearch.value = v,
          left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
        ),
        if (studentSearch.value != sq) const AppText('Updating student matches...', variant: TextVariant.small, tone: TextTone.muted),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppText('${filteredStudents.length} matching students · ${f.studentIds.length} selected', variant: TextVariant.caption, tone: TextTone.muted),
            ),
            if (filteredStudents.isNotEmpty)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: toggleFiltered,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: AppText(allFilteredSelected ? 'Unselect filtered' : 'Select filtered', variant: TextVariant.label, tone: TextTone.primary),
                ),
              ),
          ],
        ),
        if (filteredStudents.isEmpty)
          const AppText('No students match this search', variant: TextVariant.caption, tone: TextTone.muted)
        else
          for (final s in studentRows.visible) CheckRow(key: ValueKey(s.id), checked: f.studentIds.contains(s.id), onToggle: () => toggleId(false, s.id), title: s.displayName, subtitle: s.email),
        ShowMore(remaining: studentRows.remaining, pageSize: studentRows.pageSize, onTap: studentRows.showMore),
      ],
      _ => [
        reviewBox([
          const AppText('Batch Details', variant: TextVariant.label),
          AppText(f.name, variant: TextVariant.subheading),
          AppText('Standard: ${f.standard}', variant: TextVariant.caption, color: indigo),
          if (f.description.isNotEmpty) AppText(f.description, variant: TextVariant.caption, tone: TextTone.muted),
        ]),
        reviewBox([
          AppText('Mentors (${selectedTutors.length})', variant: TextVariant.label),
          if (selectedTutors.isEmpty)
            const AppText('No mentors selected', variant: TextVariant.caption, tone: TextTone.destructive)
          else
            for (var i = 0; i < selectedTutors.length; i++) AppText('${selectedTutors[i].displayName}${i == 0 ? ' (Primary)' : ''}', variant: TextVariant.caption),
        ]),
        reviewBox([
          AppText('Students (${selectedStudents.length})', variant: TextVariant.label),
          if (selectedStudents.isEmpty)
            const AppText('No students selected', variant: TextVariant.caption, tone: TextTone.muted)
          else
            for (final s in selectedStudents) AppText(s.displayName, variant: TextVariant.caption),
        ]),
        if (selectedTutors.isNotEmpty) AppText('Ready to save this batch configuration.', variant: TextVariant.caption, color: isDark ? Palette.emerald[400] : Palette.emerald[700]),
      ],
    };

    return PopScope(
      canPop: !saving.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(editing != null ? 'Edit Batch' : 'Create New Batch', variant: TextVariant.heading),
                      AppText('Step ${step.value} of 4 · ${_steps[step.value - 1]}', variant: TextVariant.caption, tone: TextTone.muted),
                    ],
                  ),
                ),
                AppIconButton(
                  label: 'Close',
                  size: 40,
                  onPressed: saving.value ? null : () => Navigator.of(context).pop(),
                  icon: Icon(LucideIcons.x, size: 20, color: c.mutedForeground),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    spacing: Spacing.xs,
                    children: [
                      for (var i = 0; i < _steps.length; i++)
                        Expanded(
                          child: Container(
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            decoration: BoxDecoration(
                              color: i + 1 < step.value
                                  ? Palette.emerald[600]
                                  : i + 1 == step.value
                                  ? Palette.indigo[600]
                                  : c.muted,
                              borderRadius: BorderRadius.circular(Radii.full),
                            ),
                            child: AppText(_steps[i], variant: TextVariant.small, color: i + 1 <= step.value ? Palette.white : c.mutedForeground),
                          ),
                        ),
                    ],
                  ),
                  ...body,
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.sm,
              children: [
                AppButton(title: 'Cancel', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
                if (step.value > 1) AppButton(title: 'Back', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => step.value -= 1, disabled: saving.value),
                const Spacer(),
                if (step.value < 4)
                  AppButton(
                    title: 'Next',
                    onPressed: next,
                    rightIcon: const Icon(LucideIcons.arrowRight, size: 16, color: Palette.white),
                  )
                else
                  AppButton(
                    title: saving.value
                        ? 'Saving...'
                        : editing != null
                        ? 'Update Batch'
                        : 'Create Batch',
                    onPressed: submit,
                    loading: saving.value,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
