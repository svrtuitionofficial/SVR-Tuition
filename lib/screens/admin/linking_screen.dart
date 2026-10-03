import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/admin_scope.dart';
import '../../core/retry.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/monitoring.dart';
import '../../models/batch.dart';
import '../../models/batch_tutor.dart';
import '../../models/enrollment.dart';
import '../../models/parent_student.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/check_row.dart';
import 'components/paged_select.dart';

typedef _Row = Map<String, dynamic>;

class _Data {
  final List<Profile> students, tutors, parents;
  final List<Batch> batches;
  final List<Enrollment> enrollments;
  final List<BatchTutor> batchTutors;
  final List<ParentStudent> parentLinks;
  final List<String> warnings;
  final bool parentLinkingAvailable;
  const _Data({required this.students, required this.tutors, required this.parents, required this.batches, required this.enrollments, required this.batchTutors, required this.parentLinks, required this.warnings, required this.parentLinkingAvailable});

  static List<T> _list<T>(Object? v, T Function(_Row) f) => ((v as List?) ?? const []).map((e) => f(_Row.from(e as Map))).toList();

  factory _Data.fromJson(_Row j) => _Data(
        students: _list(j['students'], Profile.fromJson),
        tutors: _list(j['tutors'], Profile.fromJson),
        parents: _list(j['parents'], Profile.fromJson),
        batches: _list(j['batches'], Batch.fromJson),
        enrollments: _list(j['enrollments'], Enrollment.fromJson),
        batchTutors: _list(j['batchTutors'], BatchTutor.fromJson),
        parentLinks: _list(j['parentLinks'], ParentStudent.fromJson),
        warnings: ((j['warnings'] as List?) ?? const []).map((e) => e.toString()).toList(),
        parentLinkingAvailable: (j['parentLinkingAvailable'] as bool?) ?? true,
      );

  _Row toJson() => {
        'students': students.map(_slim).toList(),
        'tutors': tutors.map(_slim).toList(),
        'parents': parents.map(_slim).toList(),
        'batches': batches.map((b) => b.toJson()).toList(),
        'enrollments': enrollments.map((e) => e.toJson()).toList(),
        'batchTutors': batchTutors.map((b) => b.toJson()).toList(),
        'parentLinks': parentLinks.map((p) => p.toJson()).toList(),
        'warnings': warnings,
        'parentLinkingAvailable': parentLinkingAvailable,
      };
}

/// Cache only what this screen renders (Profile.toJson carries ~25 mostly-null keys per person).
_Row _slim(Profile p) => {'id': p.id, 'full_name': p.fullName, 'email': p.email, 'role': p.role.name};

String _profileLabel(Profile? p) => p == null ? 'Unknown' : p.displayName;

typedef _Res = ({List<_Row>? data, Object? error});

Future<_Res> _try(Future<List<_Row>> f) async {
  try {
    return (data: await f, error: null);
  } catch (e) {
    return (data: null, error: e);
  }
}

Future<_Data> _loadLinking() async {
  // One round trip, 5 requests (was 7): the three per-role profile lists are one `role in (...)` select,
  // split client-side. Only rendered columns; growing tables page past PostgREST's 1000-row cap.
  final res = await Future.wait([
    _try(selectAll((f, t) => supabase.from('profiles').select('id, full_name, email, role').inFilter('role', const ['student', 'tutor', 'parent']).eq('is_active', true).order('full_name', ascending: true).order('id').range(f, t))),
    _try(supabase.from('batches').select('id, name, subject').eq('is_active', true).order('name', ascending: true)),
    _try(selectAll((f, t) => supabase.from('enrollments').select('id, student_id, batch_id').eq('is_active', true).order('enrolled_at', ascending: false).order('id').range(f, t))),
    _try(selectAll((f, t) => supabase.from('batch_tutors').select('id, batch_id, tutor_id, is_primary').order('assigned_at', ascending: false).order('id').range(f, t))),
    _try(selectAll((f, t) => supabase.from('parent_student').select('id, parent_id, student_id, relationship, is_primary').order('created_at', ascending: false).order('id').range(f, t))),
  ]);
  final profileRes = res[0], batchRes = res[1], enrollmentRes = res[2], batchTutorRes = res[3], parentLinkRes = res[4];
  final required = [('Profiles', profileRes.error), ('Batches', batchRes.error), ('Enrollments', enrollmentRes.error), ('Batch tutors', batchTutorRes.error)];
  final failed = required.where((e) => e.$2 != null).toList();
  if (failed.isNotEmpty) throw Exception('Failed to load linking data: ${failed.map((e) => '${e.$1}: ${errorMessage(e.$2, 'unknown error')}').join(' | ')}');
  final warnings = <String>[];
  var parentLinkingAvailable = true;
  if (parentLinkRes.error != null) {
    warnings.add('Parent links unavailable: ${errorMessage(parentLinkRes.error)}');
    parentLinkingAvailable = false;
  }
  final profiles = (profileRes.data ?? const <_Row>[]).map(Profile.fromJson).toList();
  List<Profile> ofRole(UserRole r) => profiles.where((p) => p.role == r).toList();
  return _Data(
    students: ofRole(UserRole.student),
    tutors: ofRole(UserRole.tutor),
    parents: ofRole(UserRole.parent),
    batches: (batchRes.data ?? const []).map(Batch.fromJson).toList(),
    enrollments: (enrollmentRes.data ?? const []).map(Enrollment.fromJson).toList(),
    batchTutors: (batchTutorRes.data ?? const []).map(BatchTutor.fromJson).toList(),
    parentLinks: parentLinkRes.error != null ? const [] : (parentLinkRes.data ?? const []).map(ParentStudent.fromJson).toList(),
    warnings: warnings,
    parentLinkingAvailable: parentLinkingAvailable,
  );
}

String _nowIso() => DateTime.now().toUtc().toIso8601String();

class AdminLinkingScreen extends HookConsumerWidget {
  const AdminLinkingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final data = useAsyncData<_Data>(_loadLinking, cacheKey: 'admin-linking', decode: (j) => _Data.fromJson(_Row.from(j as Map)), encode: (v) => v.toJson());
    final d = data.data;

    final repairMode = useState(false);
    final submitting = useState(false);
    // The field owns keystrokes; three audit lists re-filter only after the typing pause.
    final searchCtl = useTextEditingController();
    final search = useDebouncedText(searchCtl);
    final layout = useLayout();
    final enrollStudent = useState('');
    final enrollBatch = useState('');
    final tutor = useState('');
    final tutorBatch = useState('');
    final isPrimaryTutor = useState(false);
    final parent = useState('');
    final parentStudent = useState('');
    final relationship = useState('parent');
    final isPrimaryParent = useState(false);

    // Deliberately unseeded, and "primary" defaults off: pre-filling these selects with the first
    // student / tutor / parent / batch meant one stray tap on Apply linked the wrong people and
    // demoted a real guardian. The admin picks every value explicitly.

    final maps = useMemoized(
      () => (
        student: {for (final s in d?.students ?? const <Profile>[]) s.id: s},
        tutor: {for (final t in d?.tutors ?? const <Profile>[]) t.id: t},
        parent: {for (final p in d?.parents ?? const <Profile>[]) p.id: p},
        batch: {for (final b in d?.batches ?? const <Batch>[]) b.id: b},
      ),
      [d],
    );

    final q = search.trim().toLowerCase();
    String batchText(String id) => '${maps.batch[id]?.name ?? ''} ${maps.batch[id]?.subject ?? ''}'.toLowerCase();
    // Memoized so useWindowed only resets when the data or search actually changes.
    final filteredEnrollments = useMemoized(() => (d?.enrollments ?? const <Enrollment>[]).where((i) => q.isEmpty || _profileLabel(maps.student[i.studentId]).toLowerCase().contains(q) || batchText(i.batchId).contains(q)).toList(), [d, maps, q]);
    final filteredTutorLinks = useMemoized(() => (d?.batchTutors ?? const <BatchTutor>[]).where((i) => q.isEmpty || _profileLabel(maps.tutor[i.tutorId]).toLowerCase().contains(q) || batchText(i.batchId).contains(q)).toList(), [d, maps, q]);
    final filteredParentLinks = useMemoized(
      () => (d?.parentLinks ?? const <ParentStudent>[]).where((i) => q.isEmpty || _profileLabel(maps.parent[i.parentId]).toLowerCase().contains(q) || _profileLabel(maps.student[i.studentId]).toLowerCase().contains(q) || i.relationship.toLowerCase().contains(q)).toList(),
      [d, maps, q],
    );
    final enrollmentRows = useWindowed(filteredEnrollments);
    final parentRows = useWindowed(filteredParentLinks);
    final tutorRows = useWindowed(filteredTutorLinks);

    final audit = useMemoized(() {
      final enrollments = d?.enrollments ?? const <Enrollment>[];
      final batchTutors = d?.batchTutors ?? const <BatchTutor>[];
      final parentLinks = d?.parentLinks ?? const <ParentStudent>[];
      final batches = d?.batches ?? const <Batch>[];
      final enrollmentReferenceIssues = enrollments.where((i) => !maps.student.containsKey(i.studentId) || !maps.batch.containsKey(i.batchId)).length;
      final tutorReferenceIssues = batchTutors.where((i) => !maps.tutor.containsKey(i.tutorId) || !maps.batch.containsKey(i.batchId)).length;
      final parentReferenceIssues = parentLinks.where((i) => !maps.parent.containsKey(i.parentId) || !maps.student.containsKey(i.studentId)).length;
      final linkCount = <String, int>{};
      final primaryCount = <String, int>{};
      for (final bt in batchTutors) {
        linkCount[bt.batchId] = (linkCount[bt.batchId] ?? 0) + 1;
        if (bt.isPrimary) primaryCount[bt.batchId] = (primaryCount[bt.batchId] ?? 0) + 1;
      }
      final batchesWithoutTutorLinks = batches.where((b) => (linkCount[b.id] ?? 0) == 0).length;
      final batchesWithMultiplePrimaryTutors = batches.where((b) => (primaryCount[b.id] ?? 0) > 1).length;
      return (
        enrollmentReferenceIssues: enrollmentReferenceIssues,
        tutorReferenceIssues: tutorReferenceIssues,
        parentReferenceIssues: parentReferenceIssues,
        batchesWithoutTutorLinks: batchesWithoutTutorLinks,
        batchesWithMultiplePrimaryTutors: batchesWithMultiplePrimaryTutors,
        total: enrollmentReferenceIssues + tutorReferenceIssues + parentReferenceIssues + batchesWithoutTutorLinks + batchesWithMultiplePrimaryTutors,
      );
    }, [d, maps]);

    bool guard() {
      if (!repairMode.value) {
        toast.error('Enable Repair Mode before making manual link changes');
        return false;
      }
      return true;
    }

    Future<void> run(Future<void> Function() fn, String failMsg) async {
      submitting.value = true;
      try {
        await fn();
        await data.refetch();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error(failMsg);
      } finally {
        submitting.value = false;
      }
    }

    void addEnrollment() {
      if (!guard()) return;
      if (enrollStudent.value.isEmpty || enrollBatch.value.isEmpty) {
        toast.error('Select student and batch');
        return;
      }
      run(() async {
        final existing = await supabase.from('enrollments').select('id, is_active').eq('student_id', enrollStudent.value).eq('batch_id', enrollBatch.value).maybeSingle();
        if (existing?['is_active'] == true) {
          toast.info('Student is already enrolled in this batch');
          return;
        }
        if (existing != null) {
          await supabase.from('enrollments').update({'is_active': true, 'enrolled_at': _nowIso()}).eq('id', existing['id'] as String);
          toast.success('Enrollment reactivated');
        } else {
          await supabase.from('enrollments').insert({'student_id': enrollStudent.value, 'batch_id': enrollBatch.value, 'is_active': true});
          toast.success('Student enrolled successfully');
        }
      }, 'Failed to save enrollment link');
    }

    Future<void> removeEnrollment(String id) async {
      if (!guard() || !(await confirm(context, 'Remove this enrollment? The student loses access to the batch.', confirmLabel: 'Remove', destructive: true))) return;
      run(() async {
        await supabase.from('enrollments').update({'is_active': false}).eq('id', id);
        toast.success('Enrollment removed');
      }, 'Failed to remove enrollment');
    }

    void addTutorLink() {
      if (!guard()) return;
      if (tutor.value.isEmpty || tutorBatch.value.isEmpty) {
        toast.error('Select tutor and batch');
        return;
      }
      run(() async {
        _Row? existing;
        try {
          existing = await supabase.from('batch_tutors').select('id').eq('tutor_id', tutor.value).eq('batch_id', tutorBatch.value).maybeSingle();
        } catch (_) {}
        if (existing?['id'] != null) {
          await supabase.from('batch_tutors').update({'is_primary': isPrimaryTutor.value}).eq('id', existing!['id'] as String);
        } else {
          await supabase.from('batch_tutors').insert({'tutor_id': tutor.value, 'batch_id': tutorBatch.value, 'is_primary': isPrimaryTutor.value});
        }
        // Demote the other tutors only after the new primary is on record: clearing first left the batch
        // with no primary at all when the write that followed failed.
        if (isPrimaryTutor.value) {
          try {
            await supabase.from('batch_tutors').update({'is_primary': false}).eq('batch_id', tutorBatch.value).neq('tutor_id', tutor.value);
          } catch (_) {}
        }
        toast.success(existing?['id'] != null ? 'Tutor link updated' : 'Tutor linked to batch');
      }, 'Failed to save tutor-batch link');
    }

    Future<void> removeTutorLink(String id) async {
      if (!guard() || !(await confirm(context, 'Remove this tutor from the batch? This cannot be undone.', confirmLabel: 'Remove', destructive: true))) return;
      run(() async {
        await supabase.from('batch_tutors').delete().eq('id', id);
        toast.success('Tutor link removed');
      }, 'Failed to remove tutor-batch link');
    }

    void addParentLink() {
      if (!guard()) return;
      if (!(d?.parentLinkingAvailable ?? false)) {
        toast.error('Parent linking is unavailable in this database setup');
        return;
      }
      if (parent.value.isEmpty || parentStudent.value.isEmpty) {
        toast.error('Select parent and student');
        return;
      }
      run(() async {
        _Row? existing;
        try {
          existing = await supabase.from('parent_student').select('id').eq('parent_id', parent.value).eq('student_id', parentStudent.value).maybeSingle();
        } catch (_) {}
        final rel = relationship.value.trim().isEmpty ? 'parent' : relationship.value.trim();
        if (existing?['id'] != null) {
          await supabase.from('parent_student').update({'relationship': rel, 'is_primary': isPrimaryParent.value}).eq('id', existing!['id'] as String);
        } else {
          await supabase.from('parent_student').insert({'parent_id': parent.value, 'student_id': parentStudent.value, 'relationship': rel, 'is_primary': isPrimaryParent.value});
        }
        // Demote the other guardians only after the new primary is on record (see addTutorLink).
        if (isPrimaryParent.value) {
          try {
            await supabase.from('parent_student').update({'is_primary': false}).eq('student_id', parentStudent.value).neq('parent_id', parent.value);
          } catch (_) {}
        }
        toast.success(existing?['id'] != null ? 'Parent-student link updated' : 'Parent linked to student');
      }, 'Failed to save parent-student link');
    }

    Future<void> removeParentLink(String id) async {
      if (!guard() || !(await confirm(context, 'Unlink this parent from the student? The parent loses access to the child records.', confirmLabel: 'Unlink', destructive: true))) return;
      run(() async {
        await supabase.from('parent_student').delete().eq('id', id);
        toast.success('Parent-student link removed');
      }, 'Failed to remove parent-student link');
    }

    final studentOpts = [for (final s in d?.students ?? const <Profile>[]) SelectOption(value: s.id, label: _profileLabel(s))];
    final tutorOpts = [for (final t in d?.tutors ?? const <Profile>[]) SelectOption(value: t.id, label: _profileLabel(t))];
    final parentOpts = [for (final p in d?.parents ?? const <Profile>[]) SelectOption(value: p.id, label: _profileLabel(p))];
    final batchOpts = [for (final b in d?.batches ?? const <Batch>[]) SelectOption(value: b.id, label: '${b.name} - ${b.subject}')];
    final amber = isDark ? Palette.amber[400]! : Palette.amber[700]!;
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[700]!;
    String? sel(String v) => v.isEmpty ? null : v;

    Widget tile(String label, int value) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
              AppText('$value', variant: TextVariant.heading, color: value > 0 ? amber : emerald),
            ],
          ),
        );
    // 3 + 2 tiles across; 320 dp phones get two per row so "Batches without tutors" is not broken mid-word.
    Widget tileRow(List<Widget> tiles) => Row(spacing: Spacing.sm, crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final t in tiles) Expanded(child: t)]);

    Widget auditRow(String key, String title, String subtitle, String? extra, VoidCallback onRemove) => RepaintBoundary(
          key: ValueKey(key),
          child: Container(
          padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(title, variant: TextVariant.label),
                    AppText(subtitle, variant: TextVariant.small, tone: TextTone.muted),
                    if (extra != null) AppText(extra, variant: TextVariant.small, color: emerald),
                  ],
                ),
              ),
              // Dimmed through the glyph's alpha, not an Opacity layer per row.
              AppIconButton(label: 'Remove link', size: 40, onPressed: !repairMode.value || submitting.value ? null : onRemove, icon: Icon(LucideIcons.trash2, size: 16, color: Palette.red[600]!.withValues(alpha: repairMode.value ? 1 : 0.4))),
            ],
          ),
          ),
        );

    Widget repairCard(String title, List<Widget> children) => AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(title: title),
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: children),
            ],
          ),
        );

    Widget recordsCard(String title, List<Widget> rows, String emptyText, Windowed<Object> w) => AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(title: title),
              if (rows.isEmpty) AppText(emptyText, variant: TextVariant.caption, tone: TextTone.muted) else ...rows,
              ShowMore(remaining: w.remaining, pageSize: w.pageSize, onTap: w.showMore),
            ],
          ),
        );

    // Width >= 900: card lists pair up two per row instead of one long column.
    Widget grid(List<Widget> cards) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: layout.isWide
              ? [
                  for (var i = 0; i < cards.length; i += 2)
                    Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.md, children: [Expanded(child: cards[i]), Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink())]),
                ]
              : cards,
        );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Link Audit'),
      body: AppScreen(
        refreshing: data.refreshing,
        onRefresh: data.refresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText('Link Audit & Repair Center', variant: TextVariant.title),
                AppText('This page is for exceptional repair cases only. Use the Batch Wizard for standard onboarding and assignment flows.', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                if (adminCanOpen(ref.watch(adminScopeProvider), '/admin/batches')) AppButton(title: 'Open Batch Wizard', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => context.go('/admin/batches')),
                AppButton(
                  title: repairMode.value ? 'Disable Repair Mode' : 'Enable Repair Mode',
                  variant: repairMode.value ? ButtonVariant.destructive : ButtonVariant.secondary,
                  size: ButtonSize.sm,
                  onPressed: () => repairMode.value = !repairMode.value,
                  icon: Icon(LucideIcons.wrench, size: 14, color: repairMode.value ? Palette.white : c.secondaryForeground),
                ),
              ],
            ),
            if (data.loading && d == null)
              const SkeletonList(count: 3)
            else if (data.error != null && d == null)
              ErrorState(error: data.error, onRetry: data.refetch)
            else if (d != null) ...[
              if (d.warnings.isNotEmpty)
                AppCard(
                  borderColor: Palette.amber[200],
                  color: isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : Palette.amber[50],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Icon(LucideIcons.triangleAlert, size: 18, color: amber),
                          Expanded(child: AppText('Some optional linking data could not be loaded', variant: TextVariant.subheading, color: amber)),
                        ],
                      ),
                      for (final w in d.warnings) AppText('• $w', variant: TextVariant.small, color: amber),
                    ],
                  ),
                ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(title: 'Audit Snapshot', subtitle: 'Review these signals first. Manual repairs should only be used when records are inconsistent.'),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: Spacing.md),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: audit.total > 0 ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : Palette.amber[100]) : (isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[100]),
                          borderRadius: BorderRadius.circular(Radii.full),
                        ),
                        child: AppText(audit.total > 0 ? '${audit.total} issue signals detected' : 'No immediate issue signals', variant: TextVariant.small, color: audit.total > 0 ? amber : emerald),
                      ),
                    ),
                    Column(
                      spacing: Spacing.sm,
                      children: layout.isSmall
                          ? [
                              tileRow([tile('Enrollment refs', audit.enrollmentReferenceIssues), tile('Tutor refs', audit.tutorReferenceIssues)]),
                              tileRow([tile('Parent refs', audit.parentReferenceIssues), tile('Batches without tutors', audit.batchesWithoutTutorLinks)]),
                              tileRow([tile('Multi-primary tutors', audit.batchesWithMultiplePrimaryTutors)]),
                            ]
                          : [
                              tileRow([tile('Enrollment refs', audit.enrollmentReferenceIssues), tile('Tutor refs', audit.tutorReferenceIssues), tile('Parent refs', audit.parentReferenceIssues)]),
                              tileRow([tile('Batches without tutors', audit.batchesWithoutTutorLinks), tile('Multi-primary tutors', audit.batchesWithMultiplePrimaryTutors)]),
                            ],
                    ),
                  ],
                ),
              ),
              AppInput(placeholder: 'Search audit records by name, batch, subject...', controller: searchCtl, left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground)),
              if (repairMode.value)
                grid([
                repairCard('Repair Student-Batch Link', [
                  AppSelect<String>(label: 'Student', value: sel(enrollStudent.value), onChanged: (v) => enrollStudent.value = v, options: studentOpts, searchable: true),
                  AppSelect<String>(label: 'Batch', value: sel(enrollBatch.value), onChanged: (v) => enrollBatch.value = v, options: batchOpts, searchable: true),
                  AppButton(title: 'Apply Enrollment Repair', onPressed: addEnrollment, loading: submitting.value),
                ]),
                repairCard('Repair Tutor-Batch Link', [
                  AppSelect<String>(label: 'Tutor', value: sel(tutor.value), onChanged: (v) => tutor.value = v, options: tutorOpts, searchable: true),
                  AppSelect<String>(label: 'Batch', value: sel(tutorBatch.value), onChanged: (v) => tutorBatch.value = v, options: batchOpts, searchable: true),
                  CheckRow(compact: true, checked: isPrimaryTutor.value, onToggle: () => isPrimaryTutor.value = !isPrimaryTutor.value, title: 'Set as primary tutor for this batch'),
                  AppButton(title: 'Apply Tutor Link Repair', onPressed: addTutorLink, loading: submitting.value),
                ]),
                repairCard('Repair Parent-Student Link', [
                  AppSelect<String>(
                    label: 'Parent',
                    placeholder: parentOpts.isEmpty ? 'No parent profiles found' : 'Select parent',
                    value: sel(parent.value),
                    onChanged: (v) => parent.value = v,
                    options: parentOpts,
                    searchable: true,
                    disabled: !d.parentLinkingAvailable,
                  ),
                  AppSelect<String>(label: 'Student', value: sel(parentStudent.value), onChanged: (v) => parentStudent.value = v, options: studentOpts, searchable: true),
                  AppInput(placeholder: 'Relationship (parent, guardian...)', value: relationship.value, onChanged: (v) => relationship.value = v),
                  CheckRow(compact: true, checked: isPrimaryParent.value, onToggle: () => isPrimaryParent.value = !isPrimaryParent.value, title: 'Set as primary guardian'),
                  AppButton(title: 'Apply Parent Link Repair', onPressed: addParentLink, loading: submitting.value, disabled: !d.parentLinkingAvailable),
                ]),
                ])
              else
                AppCard(
                  borderColor: isDark ? const Color.fromRGBO(59, 130, 246, 0.4) : Palette.blue[200],
                  color: isDark ? const Color.fromRGBO(59, 130, 246, 0.08) : Palette.blue[50],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Icon(LucideIcons.lock, size: 18, color: Palette.blue[600]),
                          const Expanded(child: AppText('Repair mode is currently locked', variant: TextVariant.subheading)),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: AppText('Keep manual mutation controls disabled during normal operations. Enable Repair Mode only when resolving data inconsistencies.', variant: TextVariant.caption, tone: TextTone.muted),
                      ),
                    ],
                  ),
                ),
              grid([
              recordsCard(
                'Enrollment Audit Records (${filteredEnrollments.length})',
                [for (final l in enrollmentRows.visible) auditRow(l.id, _profileLabel(maps.student[l.studentId]), '${maps.batch[l.batchId]?.name ?? 'Unknown batch'} - ${maps.batch[l.batchId]?.subject ?? ''}', null, () => removeEnrollment(l.id))],
                'No enrollment links',
                enrollmentRows,
              ),
              recordsCard(
                'Tutor Audit Records (${filteredTutorLinks.length})',
                [for (final l in tutorRows.visible) auditRow(l.id, _profileLabel(maps.tutor[l.tutorId]), '${maps.batch[l.batchId]?.name ?? 'Unknown batch'} - ${maps.batch[l.batchId]?.subject ?? ''}', l.isPrimary ? 'Primary tutor' : null, () => removeTutorLink(l.id))],
                'No tutor links',
                tutorRows,
              ),
              recordsCard(
                'Parent Audit Records (${filteredParentLinks.length})',
                [for (final l in parentRows.visible) auditRow(l.id, _profileLabel(maps.parent[l.parentId]), '${_profileLabel(maps.student[l.studentId])} · ${l.relationship}${l.isPrimary ? ' - Primary' : ''}', null, () => removeParentLink(l.id))],
                'No parent links',
                parentRows,
              ),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}
