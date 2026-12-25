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
import '../../lib/haptics.dart';
import '../../models/batch.dart';
import '../../models/profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/check_row.dart';
import 'components/paged_select.dart';

typedef _Row = Map<String, dynamic>;

// ---- Schedule (pure; covered by test/admin_batches_schedule_test.dart) ----

/// `batches.schedule` day names, in week order. Same lowercase full names the API route accepts and the
/// student / tutor calendars (lib/lib/calendar_events.dart) and capacity heatmap read.
const kWeekdays = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];

String _short(String day) => '${day[0].toUpperCase()}${day.substring(1, 3)}';

final _hhmmRe = RegExp(r'(\d{1,2}):(\d{2})');

/// `{days: [...], time: 'HH:mm-HH:mm'}` → editable parts. Unknown day spellings (`mon`, `Wed`) are mapped by
/// their first three letters; a time without a second part leaves [end] empty.
({Set<String> days, String start, String end}) parseBatchSchedule(Object? schedule) {
  if (schedule is! Map) return (days: <String>{}, start: '', end: '');
  final days = <String>{};
  final raw = schedule['days'];
  if (raw is List) {
    for (final d in raw) {
      final k = d.toString().trim().toLowerCase();
      if (k.length < 3) continue;
      final hit = kWeekdays.where((w) => w.startsWith(k.substring(0, 3))).firstOrNull;
      if (hit != null) days.add(hit);
    }
  }
  final time = schedule['time'] is String ? schedule['time'] as String : '';
  String pad(RegExpMatch m) => '${m[1]!.padLeft(2, '0')}:${m[2]}';
  final ms = _hhmmRe.allMatches(time).toList();
  return (days: days, start: ms.isNotEmpty ? pad(ms[0]) : '', end: ms.length > 1 ? pad(ms[1]) : '');
}

/// Editable parts → the stored JSON (days in week order; time `HH:mm-HH:mm`, or just the start).
Map<String, Object> buildBatchSchedule(Set<String> days, String start, String end) => {
      'days': [for (final d in kWeekdays) if (days.contains(d)) d],
      'time': start.isEmpty ? '' : (end.isEmpty ? start : '$start-$end'),
    };

/// "Mon, Wed, Fri · 16:00-17:30" for the batch card; empty when no schedule is set.
String scheduleLabel(Object? schedule) {
  final s = parseBatchSchedule(schedule);
  final days = [for (final d in kWeekdays) if (s.days.contains(d)) _short(d)].join(', ');
  final time = s.start.isEmpty ? '' : (s.end.isEmpty ? s.start : '${s.start}-${s.end}');
  return [days, time].where((x) => x.isNotEmpty).join(' · ');
}

class _BatchRow {
  final Batch batch;
  final int studentCount;
  final int tutorCount;
  /// Primary tutor first.
  final List<Profile> tutors;
  final String? primaryTutorId;
  const _BatchRow({required this.batch, required this.studentCount, required this.tutorCount, required this.tutors, this.primaryTutorId});

  factory _BatchRow.fromJson(_Row j) => _BatchRow(
    batch: Batch.fromJson(_Row.from(j['batch'] as Map)),
    studentCount: (j['student_count'] as num?)?.toInt() ?? 0,
    tutorCount: (j['tutor_count'] as num?)?.toInt() ?? 0,
    tutors: _profiles(j['tutors']),
    primaryTutorId: j['primary_tutor_id'] as String?,
  );
  _Row toJson() => {
    'batch': batch.toJson(),
    'student_count': studentCount,
    'tutor_count': tutorCount,
    'tutors': tutors.map((t) => {'id': t.id, 'full_name': t.fullName, 'email': t.email}).toList(),
    'primary_tutor_id': primaryTutorId,
  };
}

List<Profile> _profiles(Object? v) => ((v as List?) ?? const []).map((e) => Profile.fromJson(_Row.from(e as Map))).toList();

class _Data {
  final List<_BatchRow> batches;
  final List<Profile> tutors;
  final List<Profile> students;
  const _Data({required this.batches, required this.tutors, required this.students});

  factory _Data.fromJson(_Row j) =>
      _Data(batches: ((j['batches'] as List?) ?? const []).map((e) => _BatchRow.fromJson(_Row.from(e as Map))).toList(), tutors: _profiles(j['tutors']), students: _profiles(j['students']));
  _Row toJson() => {
    'batches': batches.map((b) => b.toJson()).toList(),
    'tutors': tutors.map((t) => {'id': t.id, 'full_name': t.fullName, 'email': t.email}).toList(),
    'students': students.map((s) => {'id': s.id, 'full_name': s.fullName, 'email': s.email}).toList(),
  };
}

class _Form {
  final String name, standard, description, capacity, start, end;
  final Set<String> days;
  /// Order matters: the first id is saved as the primary mentor.
  final List<String> tutorIds;
  final List<String> studentIds;
  /// Deactivated students already enrolled: not selectable, but sent back so an edit does not unenrol them.
  final List<String> keptInactiveIds;
  const _Form({
    this.name = '',
    this.standard = '',
    this.description = '',
    this.capacity = '30',
    this.days = const {},
    this.start = '',
    this.end = '',
    this.tutorIds = const [],
    this.studentIds = const [],
    this.keptInactiveIds = const [],
  });
  _Form copyWith({String? name, String? standard, String? description, String? capacity, Set<String>? days, String? start, String? end, List<String>? tutorIds, List<String>? studentIds}) => _Form(
    name: name ?? this.name,
    standard: standard ?? this.standard,
    description: description ?? this.description,
    capacity: capacity ?? this.capacity,
    days: days ?? this.days,
    start: start ?? this.start,
    end: end ?? this.end,
    tutorIds: tutorIds ?? this.tutorIds,
    studentIds: studentIds ?? this.studentIds,
    keptInactiveIds: keptInactiveIds,
  );
}

/// Step-1 field errors (empty = valid).
Map<String, String> _detailErrors(_Form f) {
  final e = <String, String>{};
  if (f.name.trim().isEmpty) e['name'] = 'Batch name is required';
  if (f.standard.trim().isEmpty) e['standard'] = 'Standard is required';
  final cap = int.tryParse(f.capacity.trim());
  if (cap == null || cap < 1 || cap > 500) e['capacity'] = 'Enter a capacity between 1 and 500';
  if (f.end.isNotEmpty && f.start.isEmpty) e['start'] = 'Pick a start time';
  if (f.start.isNotEmpty && f.end.isNotEmpty && f.end.compareTo(f.start) <= 0) e['end'] = 'End time must be after the start time';
  return e;
}

const _steps = ['Details', 'Mentor', 'Students', 'Review'];

/// Starts [f] now; a failure resolves to null instead of surfacing as an unhandled async error before it is awaited.
Future<List<_Row>?> _settle(Future<List<_Row>> f) => f.then<List<_Row>?>((v) => v, onError: (_) => null);

Future<_Data> _loadData() async {
  // One parallel round. Tutor names come embedded on the link rows; growing tables page past PostgREST's cap.
  final tutorsF = _settle(supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').eq('is_active', true));
  final studentsF = _settle(selectAll((f, t) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('id').range(f, t)));
  final batchesF = _settle(supabase.from('batches').select('id, name, subject, description, capacity, schedule, is_active').order('created_at', ascending: false));
  final enrollmentsF = _settle(selectAll((f, t) => supabase.from('enrollments').select('batch_id, student_id').eq('is_active', true).order('id').range(f, t)));
  final linksF = _settle(selectAll((f, t) => supabase.from('batch_tutors').select('batch_id, tutor_id, is_primary, profiles:tutor_id(id, full_name, email)').order('id').range(f, t)));
  final batchRows = await batchesF ?? (throw Exception('Failed to fetch batches'));
  final enrollmentRows = await enrollmentsF;
  final tutorLinks = await linksF;
  if (batchRows.isNotEmpty && (enrollmentRows == null || tutorLinks == null)) throw Exception('Failed to fetch batches');
  final tutorsRes = await tutorsF ?? (throw Exception('Failed to fetch tutors'));
  final studentsRes = await studentsF ?? (throw Exception('Failed to fetch students'));
  // Count only enrollments of students who still have an active profile: they are the ones holding a seat.
  final activeStudentIds = studentsRes.map((s) => s['id'] as String).toSet();
  final studentCount = <String, int>{};
  for (final e in enrollmentRows ?? const <_Row>[]) {
    if (!activeStudentIds.contains(e['student_id'])) continue;
    final batchId = e['batch_id'] as String;
    studentCount[batchId] = (studentCount[batchId] ?? 0) + 1;
  }
  final linksByBatch = <String, List<_Row>>{};
  for (final l in tutorLinks ?? const <_Row>[]) {
    if (l['profiles'] is Map) (linksByBatch[l['batch_id'] as String] ??= []).add(l);
  }
  final batches = batchRows.map((raw) {
    final b = Batch.fromJson(raw);
    // Primary first: the wizard saves the first mentor as primary, so the edit view must start from that order.
    final links = [...?linksByBatch[b.id]]..sort((x, y) => (y['is_primary'] == true ? 1 : 0) - (x['is_primary'] == true ? 1 : 0));
    final tutors = [for (final l in links) Profile.fromJson(_Row.from(l['profiles'] as Map))];
    final primary = links.where((l) => l['is_primary'] == true).firstOrNull?['tutor_id'] as String?;
    return _BatchRow(batch: b, studentCount: studentCount[b.id] ?? 0, tutorCount: tutors.length, tutors: tutors, primaryTutorId: primary);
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

String? _createParam(BuildContext context) {
  try {
    return GoRouterState.of(context).uri.queryParameters['create'];
  } catch (_) {
    return null; // not under a GoRouter (tests / previews)
  }
}

enum _Status { active, inactive, all }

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
    final status = useState(_Status.active);
    final togglingId = useState<String?>(null);

    final batches = data.data?.batches ?? const <_BatchRow>[];
    final tutors = data.data?.tutors ?? const <Profile>[];
    final students = data.data?.students ?? const <Profile>[];
    final activeCount = useMemoized(() => batches.where((b) => b.batch.isActive).length, [batches]);

    final filtered = useMemoized(() {
      final term = q.trim().toLowerCase();
      return batches
          .where((b) => status.value == _Status.all || b.batch.isActive == (status.value == _Status.active))
          .where((b) => term.isEmpty || b.batch.name.toLowerCase().contains(term) || b.batch.subject.toLowerCase().contains(term))
          .toList();
    }, [batches, q, status.value]);
    final rows = useWindowed(filtered);

    Future<void> openWizard(_BatchRow? editing, _Form initial) => showAppSheet<void>(
      context,
      header: const SizedBox.shrink(),
      scroll: false,
      builder: (_) => _BatchWizard(editing: editing, initial: initial, tutors: tutors, students: students, onSaved: data.refetch),
    );

    // `/admin/batches?create=<nonce>` (Link Audit's "New batch" button) opens the create wizard once per nonce.
    final createParam = _createParam(context);
    final handledCreate = useRef<String?>(null);
    useEffect(() {
      if (createParam == null || createParam == handledCreate.value || data.data == null) return null;
      handledCreate.value = createParam;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) openWizard(null, const _Form());
      });
      return null;
    }, [createParam, data.data == null]);

    Future<void> openEdit(_BatchRow row) async {
      List<_Row> enrolled;
      try {
        enrolled = await supabase.from('enrollments').select('student_id').eq('batch_id', row.batch.id).eq('is_active', true);
      } catch (e) {
        toast.error('Failed to load enrolled students for this batch', errorMessage(e, ''));
        return;
      }
      final activeStudentIds = students.map((s) => s.id).toSet();
      final activeTutorIds = tutors.map((t) => t.id).toSet();
      final rawStudentIds = enrolled.map((e) => e['student_id'] as String).toList();
      final studentIds = rawStudentIds.where(activeStudentIds.contains).toList();
      final inactiveIds = rawStudentIds.where((id) => !activeStudentIds.contains(id)).toList();
      final rawTutorIds = row.tutors.map((t) => t.id).toList();
      final tutorIds = rawTutorIds.where(activeTutorIds.contains).toList();
      if (rawTutorIds.length - tutorIds.length > 0) toast.info('${rawTutorIds.length - tutorIds.length} deactivated mentor(s) will be removed from this batch on save');
      if (!context.mounted) return;
      final s = parseBatchSchedule(row.batch.schedule);
      await openWizard(
        row,
        _Form(
          name: row.batch.name,
          standard: row.batch.subject,
          description: row.batch.description ?? '',
          capacity: '${row.batch.capacity}',
          days: s.days,
          start: s.start,
          end: s.end,
          tutorIds: tutorIds,
          studentIds: studentIds,
          keptInactiveIds: inactiveIds,
        ),
      );
    }

    Future<void> toggleActive(_BatchRow row) async {
      // Deactivating pulls the batch out from under its students; every other destructive action confirms first.
      if (row.batch.isActive) {
        final ok = await confirm(
          context,
          'Deactivate "${row.batch.name}"? Its ${row.studentCount} student(s) lose access to this batch until it is reactivated. Nothing is deleted.',
          title: 'Deactivate batch',
          confirmLabel: 'Deactivate',
          destructive: true,
        );
        if (!ok) return;
      }
      togglingId.value = row.batch.id;
      try {
        await supabase.from('batches').update({'is_active': !row.batch.isActive}).eq('id', row.batch.id);
      } catch (e) {
        if (context.mounted) togglingId.value = null;
        toast.error('Failed to update status', errorMessage(e, ''));
        return;
      }
      if (context.mounted) togglingId.value = null;
      haptics.lightClick();
      toast.success(row.batch.isActive ? 'Batch deactivated' : 'Batch reactivated', row.batch.isActive ? '"${row.batch.name}" moved to Inactive' : '"${row.batch.name}" is active again');
      await data.refetch();
    }

    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;

    Widget meta(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 14, color: c.mutedForeground),
        Flexible(child: AppText(text, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2)),
      ],
    );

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
                    AppText('Manage standard-based batches, mentors, timings and student groups', variant: TextVariant.caption, tone: TextTone.muted),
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
          Segmented<_Status>(
            value: status.value,
            onChanged: (v) => status.value = v,
            options: [
              SegmentOption(value: _Status.active, label: 'Active', count: activeCount),
              SegmentOption(value: _Status.inactive, label: 'Inactive', count: batches.length - activeCount),
              SegmentOption(value: _Status.all, label: 'All', count: batches.length),
            ],
          ),
          if (search.value != q || data.refreshing) const AppText('Updating batch results...', variant: TextVariant.small, tone: TextTone.muted),
          if (data.loading && data.data == null)
            const SkeletonList(count: 3)
          else if (data.error != null && data.data == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else if (filtered.isEmpty)
            q.trim().isNotEmpty
                ? EmptyState(title: 'No batches match "${q.trim()}"', action: () => search.value = '', actionLabel: 'Clear search')
                : status.value == _Status.inactive
                ? const EmptyState(title: 'No inactive batches', description: 'Deactivated batches show up here and can be reactivated.')
                : EmptyState(title: 'No batches yet', description: 'Create the first batch: name, timings, mentor and students in four steps.', action: () => openWizard(null, const _Form()), actionLabel: 'Create Batch')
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
                              Expanded(child: AppText(b.batch.name, variant: TextVariant.heading, maxLines: 2)),
                              AppBadge(label: b.batch.isActive ? 'Active' : 'Inactive', tone: b.batch.isActive ? BadgeTone.success : BadgeTone.neutral),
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
                              spacing: Spacing.md,
                              runSpacing: Spacing.xs,
                              children: [
                                meta(LucideIcons.users, '${b.studentCount}/${b.batch.capacity} students'),
                                meta(LucideIcons.userCog, b.tutors.isEmpty ? 'No mentor' : '${b.tutors.first.displayName}${b.primaryTutorId == b.tutors.first.id ? ' (primary)' : ''}${b.tutors.length > 1 ? ' +${b.tutors.length - 1}' : ''}'),
                                meta(LucideIcons.calendarDays, scheduleLabel(b.batch.schedule).isEmpty ? 'No timings set' : scheduleLabel(b.batch.schedule)),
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
                                  label: 'Schedule & Work Done',
                                  size: 44,
                                  onPressed: () => context.push('/admin/work-done?batchId=${b.batch.id}'),
                                  icon: Icon(LucideIcons.calendarCheck2, size: 18, color: Palette.blue[600]),
                                ),
                                AppIconButton(
                                  label: 'Edit batch',
                                  size: 44,
                                  onPressed: () => openEdit(b),
                                  icon: Icon(LucideIcons.pencil, size: 18, color: c.foreground),
                                ),
                                AppIconButton(
                                  label: b.batch.isActive ? 'Deactivate batch' : 'Reactivate batch',
                                  size: 44,
                                  onPressed: togglingId.value == b.batch.id ? null : () => toggleActive(b),
                                  icon: b.batch.isActive ? Icon(LucideIcons.archive, size: 18, color: Palette.amber[600]) : Icon(LucideIcons.archiveRestore, size: 18, color: Palette.emerald[600]),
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
    final errors = useState<Map<String, String>>(const {});
    final studentSearch = useState('');
    final sq = useDebounced(studentSearch.value, const Duration(milliseconds: 300)) ?? studentSearch.value;
    final saving = useState(false);
    final f = form.value;

    // Sets / maps instead of list scans: a 500-student roster made every tap O(n²) and froze the sheet.
    final tutorById = useMemoized(() => {for (final t in tutors) t.id: t}, [tutors]);
    final studentById = useMemoized(() => {for (final s in students) s.id: s}, [students]);
    final tutorSet = useMemoized(() => f.tutorIds.toSet(), [f.tutorIds]);
    final studentSet = useMemoized(() => f.studentIds.toSet(), [f.studentIds]);

    final filteredStudents = useMemoized(() {
      final term = sq.trim().toLowerCase();
      return students.where((s) => term.isEmpty || (s.fullName ?? '').toLowerCase().contains(term) || s.email.toLowerCase().contains(term)).toList();
    }, [students, sq]);
    // A batch can hold hundreds of students: page the check rows inside the sheet.
    final studentRows = useWindowed(filteredStudents);

    void next() {
      if (step.value == 1) {
        final e = _detailErrors(f);
        errors.value = e;
        if (e.isNotEmpty) {
          toast.error('Please fix the highlighted fields');
          return;
        }
      }
      if (step.value == 2 && f.tutorIds.isEmpty) {
        toast.error('Assign at least one mentor before continuing');
        return;
      }
      step.value = min(4, step.value + 1);
    }

    void toggleId(bool tutor, String id) {
      final list = tutor ? f.tutorIds : f.studentIds;
      final has = tutor ? tutorSet.contains(id) : studentSet.contains(id);
      final nextList = has ? list.where((x) => x != id).toList() : [...list, id];
      form.value = tutor ? f.copyWith(tutorIds: nextList) : f.copyWith(studentIds: nextList);
    }

    void makePrimary(String id) {
      haptics.selection();
      form.value = f.copyWith(tutorIds: [id, ...f.tutorIds.where((x) => x != id)]);
    }

    final allFilteredSelected = filteredStudents.isNotEmpty && filteredStudents.every((s) => studentSet.contains(s.id));
    void toggleFiltered() {
      final ids = {for (final s in filteredStudents) s.id};
      form.value = f.copyWith(studentIds: allFilteredSelected ? f.studentIds.where((id) => !ids.contains(id)).toList() : {...f.studentIds, ...ids}.toList());
    }

    Future<void> submit() async {
      final e = _detailErrors(f);
      if (e.isNotEmpty) {
        errors.value = e;
        step.value = 1;
        toast.error('Please fix the batch details first');
        return;
      }
      final validTutorIds = f.tutorIds.where(tutorById.containsKey).toList();
      final validStudentIds = f.studentIds.where(studentById.containsKey).toList();
      if (validTutorIds.isEmpty) {
        toast.error('Assign at least one active mentor before saving');
        return;
      }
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
            'capacity': max(max(int.parse(f.capacity.trim()), validStudentIds.length), 1),
            'schedule': buildBatchSchedule(f.days, f.start, f.end),
            'tutorIds': validTutorIds,
            // The server keeps the existing primary unless told otherwise: send the wizard's choice (first id).
            'primaryTutorId': ?validTutorIds.firstOrNull,
            // The route ends every enrollment missing from this list, so deactivated students already in the
            // batch are sent back too: an edit must not silently unenrol them.
            'studentIds': [...validStudentIds, ...f.keptInactiveIds],
          },
        );
        final skipped = result['skippedStudentIds'] as List?;
        if (skipped != null && skipped.isNotEmpty) toast.info('${skipped.length} deactivated student(s) were skipped by the server', 'Reactivate them to keep them in this batch.');
        toast.success(editing != null ? 'Batch updated' : 'Batch created', '${f.name.trim()} · ${validTutorIds.length} mentor(s) · ${validStudentIds.length} student(s)');
        if (context.mounted) Navigator.of(context).pop();
        await onSaved();
      } catch (e) {
        toast.error('Failed to save batch', errorMessage(e, 'Unknown error'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final selectedTutors = [for (final id in f.tutorIds) ?tutorById[id]];
    final selectedStudents = [for (final id in f.studentIds) ?studentById[id]];
    const reviewCap = 20;

    Widget reviewBox(List<Widget> children) => Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: children),
    );

    final keptNote = f.keptInactiveIds.isEmpty
        ? null
        : AppText('${f.keptInactiveIds.length} deactivated student(s) already in this batch stay enrolled (not listed here).', variant: TextVariant.small, tone: TextTone.muted);

    final body = switch (step.value) {
      1 => [
        AppInput(
          label: 'Batch Name',
          required: true,
          placeholder: 'e.g., Class 10 - A',
          value: f.name,
          error: errors.value['name'],
          onChanged: (v) => form.value = form.value.copyWith(name: v),
        ),
        AppInput(
          label: 'Standard',
          required: true,
          placeholder: 'e.g., 10th Standard',
          value: f.standard,
          error: errors.value['standard'],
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
          // Raw text: clearing the field to type a new number must leave it empty, not snap back to 0.
          value: f.capacity,
          error: errors.value['capacity'],
          hint: 'Seats in this batch (1-500)',
          onChanged: (v) => form.value = form.value.copyWith(capacity: v.replaceAll(RegExp(r'\D'), '')),
        ),
        const FieldLabel('Class days'),
        Wrap(
          spacing: Spacing.xs,
          runSpacing: Spacing.xs,
          children: [
            for (final d in kWeekdays)
              AppChip(
                label: _short(d),
                selected: f.days.contains(d),
                onTap: () => form.value = form.value.copyWith(days: f.days.contains(d) ? ({...f.days}..remove(d)) : {...f.days, d}),
              ),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.md,
          children: [
            Expanded(
              child: DateField(label: 'Starts', mode: DateFieldMode.time, value: f.start, error: errors.value['start'], placeholder: 'Start', onChanged: (v) => form.value = form.value.copyWith(start: v)),
            ),
            Expanded(
              child: DateField(label: 'Ends', mode: DateFieldMode.time, value: f.end, error: errors.value['end'], placeholder: 'End', onChanged: (v) => form.value = form.value.copyWith(end: v)),
            ),
          ],
        ),
        if (f.start.isNotEmpty || f.end.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(title: 'Clear timings', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => form.value = form.value.copyWith(start: '', end: '')),
          ),
        const AppText('Timings show on the student and tutor calendars and the capacity heatmap.', variant: TextVariant.small, tone: TextTone.muted),
      ],
      2 => [
        AppText('${f.tutorIds.length} selected · the primary mentor leads the batch', variant: TextVariant.caption, tone: TextTone.muted),
        if (tutors.isEmpty)
          const EmptyState(title: 'No mentors available', description: 'Add a tutor account first.')
        else
          for (final t in tutors)
            CheckRow(
              key: ValueKey(t.id),
              checked: tutorSet.contains(t.id),
              onToggle: () => toggleId(true, t.id),
              title: t.displayName,
              subtitle: t.email,
              badge: f.tutorIds.isNotEmpty && f.tutorIds.first == t.id ? const AppBadge(label: 'Primary mentor', tone: BadgeTone.indigo) : null,
              right: tutorSet.contains(t.id) && f.tutorIds.first != t.id
                  ? AppButton(title: 'Make primary', size: ButtonSize.sm, variant: ButtonVariant.ghost, padding: const EdgeInsets.symmetric(horizontal: Spacing.sm), onPressed: () => makePrimary(t.id))
                  : null,
            ),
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
        ?keptNote,
        if (filteredStudents.isEmpty)
          const AppText('No students match this search', variant: TextVariant.caption, tone: TextTone.muted)
        else
          for (final s in studentRows.visible) CheckRow(key: ValueKey(s.id), checked: studentSet.contains(s.id), onToggle: () => toggleId(false, s.id), title: s.displayName, subtitle: s.email),
        ShowMore(remaining: studentRows.remaining, pageSize: studentRows.pageSize, onTap: studentRows.showMore),
      ],
      _ => [
        reviewBox([
          const AppText('Batch Details', variant: TextVariant.label),
          AppText(f.name, variant: TextVariant.subheading),
          AppText('Standard: ${f.standard} · ${f.capacity.isEmpty ? '30' : f.capacity} seats', variant: TextVariant.caption, color: indigo),
          AppText(scheduleLabel(buildBatchSchedule(f.days, f.start, f.end)).isEmpty ? 'No class days / timings set' : scheduleLabel(buildBatchSchedule(f.days, f.start, f.end)), variant: TextVariant.caption, tone: TextTone.muted),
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
          else ...[
            for (final s in selectedStudents.take(reviewCap)) AppText(s.displayName, variant: TextVariant.caption),
            if (selectedStudents.length > reviewCap) AppText('+${selectedStudents.length - reviewCap} more', variant: TextVariant.caption, tone: TextTone.primary),
          ],
          ?keptNote,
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
                            child: AppText(_steps[i], variant: TextVariant.small, color: i + 1 <= step.value ? Palette.white : c.mutedForeground, maxLines: 1),
                          ),
                        ),
                    ],
                  ),
                  ...body,
                ],
              ),
            ),
          ),
          // Back is an icon and the main action takes the rest: Cancel + Back + Update Batch overflowed 320 dp.
          // Closing lives on the X above.
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.sm,
              children: [
                if (step.value > 1)
                  AppIconButton(
                    label: 'Back',
                    size: 44,
                    variant: ButtonVariant.outline,
                    onPressed: saving.value ? null : () => step.value -= 1,
                    icon: Icon(LucideIcons.arrowLeft, size: 18, color: c.foreground),
                  ),
                Expanded(
                  child: step.value < 4
                      ? AppButton(
                          title: 'Next: ${_steps[step.value]}',
                          fullWidth: true,
                          onPressed: next,
                          rightIcon: const Icon(LucideIcons.arrowRight, size: 16, color: Palette.white),
                        )
                      : AppButton(
                          title: saving.value
                              ? 'Saving...'
                              : editing != null
                              ? 'Update Batch'
                              : 'Create Batch',
                          fullWidth: true,
                          onPressed: submit,
                          loading: saving.value,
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
