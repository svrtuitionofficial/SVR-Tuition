import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/retry.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/monitoring.dart';
import '../../models/batch.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/check_row.dart';
import 'components/paged_select.dart';

typedef _Row = Map<String, dynamic>;

class _Enrolled {
  final Profile student;
  final String enrollmentId;
  final String enrolledAt;
  const _Enrolled({required this.student, required this.enrollmentId, required this.enrolledAt});
}

class _Data {
  final Batch batch;
  /// Active batches (move targets).
  final List<Batch> allBatches;
  final List<_Enrolled> enrolled;
  final List<Profile> available;
  /// Student id → names of the OTHER batches they are actively enrolled in (shown next to "Available").
  final Map<String, List<String>> otherBatches;
  const _Data({required this.batch, required this.allBatches, required this.enrolled, required this.available, this.otherBatches = const {}});

  /// Seats are held by active students only: a deactivated student still on the roster does not block an add.
  int get activeCount => enrolled.where((e) => e.student.isActive).length;
  int get seatsLeft => max(batch.capacity - activeCount, 0);
}

const _notFound = 'Batch not found';

String _labelOf(Profile? p) => p == null ? 'Unknown student' : p.displayName;
String _plural(int n) => n == 1 ? '' : 's';
int _byLabel(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

Future<_Data> _load(String batchId) async {
  // Only a genuine no-rows result is "Batch not found" — an offline/timeout/RLS failure must surface as an
  // error with retry instead of bouncing the admin back to the batch list. A failed batch-list query degrades to `[]`.
  // One parallel round (was two sequential): the roster embeds each student's profile instead of
  // downloading every student (active or not) to join client-side; the directory is active students only.
  final res = await Future.wait<Object?>([
    supabase.from('batches').select('id, name, subject, capacity, is_active').eq('id', batchId).single().then<Object?>(
          (r) => r,
          onError: (Object e) {
            if (e is PostgrestException && e.code == 'PGRST116') return null;
            throw e;
          },
        ),
    supabase.from('batches').select('id, name, subject, is_active').order('name', ascending: true).then<Object?>((r) => r, onError: (_) => const <_Row>[]),
    selectAll((f, t) => supabase.from('enrollments').select('id, enrolled_at, student_id, profiles:student_id(id, full_name, email, is_active, role)').eq('batch_id', batchId).eq('is_active', true).order('id').range(f, t))
        .then<Object?>((r) => r, onError: (_) => null),
    selectAll((f, t) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('id').range(f, t)).then<Object?>((r) => r, onError: (_) => null),
    // Where everyone else currently sits, so "Available" can say "already in Class 9 - B" before a double enrolment.
    selectAll((f, t) => supabase.from('enrollments').select('student_id, batch_id').eq('is_active', true).neq('batch_id', batchId).order('id').range(f, t))
        .then<Object?>((r) => r, onError: (_) => const <_Row>[]),
  ]);
  final batchRow = res[0] as _Row?;
  if (batchRow == null) throw Exception(_notFound);
  final batchesRows = res[1] as List<_Row>;
  final enrRows = res[2] as List<_Row>? ?? (throw Exception('Failed to load enrollments'));
  final profRows = res[3] as List<_Row>? ?? (throw Exception('Failed to load available students'));
  final enrolled = <_Enrolled>[];
  for (final row in enrRows) {
    // Same rule as before: only rows whose profile is a student (deactivated ones included, badged in the list).
    final embed = row['profiles'];
    if (embed is! Map || embed['role'] != 'student') continue;
    enrolled.add(_Enrolled(student: Profile.fromJson(_Row.from(embed)), enrollmentId: row['id'] as String, enrolledAt: (row['enrolled_at'] as String?) ?? ''));
  }
  enrolled.sort((a, b) => _byLabel(_labelOf(a.student), _labelOf(b.student)));
  final enrolledIds = enrRows.map((r) => r['student_id'] as String).toSet();
  final available = profRows.map(Profile.fromJson).where((p) => !enrolledIds.contains(p.id)).toList()..sort((a, b) => _byLabel(_labelOf(a), _labelOf(b)));
  final everyBatch = batchesRows.map(Batch.fromJson).toList()..sort((a, b) => _byLabel(a.name, b.name));
  final names = {for (final b in everyBatch) b.id: b.name};
  final otherBatches = <String, List<String>>{};
  for (final r in res[4] as List<_Row>) {
    final name = names[r['batch_id']];
    if (name != null) (otherBatches[r['student_id'] as String] ??= []).add(name);
  }
  return _Data(batch: Batch.fromJson(batchRow), allBatches: [for (final b in everyBatch) if (b.isActive) b], enrolled: enrolled, available: available, otherBatches: otherBatches);
}

/// Activates (stamping enrolled_at, as every reactivation did) or deactivates enrollments, 200 ids per request.
Future<void> _setActive(List<String> ids, bool active) => Future.wait([
      for (final c in idChunks(ids)) supabase.from('enrollments').update({'is_active': active, if (active) 'enrolled_at': DateTime.now().toUtc().toIso8601String()}).inFilter('id', c),
    ]);

/// Existing enrollment rows (any state) of [studentIds] in [batchId], 200 ids per request.
Future<List<_Row>> _existing(String batchId, List<String> studentIds) async =>
    (await Future.wait([for (final c in idChunks(studentIds)) supabase.from('enrollments').select('id, student_id, is_active').eq('batch_id', batchId).inFilter('student_id', c)])).expand((r) => r).toList();

bool _matches(Profile s, String term) {
  final t = term.trim().toLowerCase();
  return t.isEmpty || _labelOf(s).toLowerCase().contains(t) || s.email.toLowerCase().contains(t);
}

List<String> _toggleIn(List<String> list, String id) => list.contains(id) ? list.where((x) => x != id).toList() : [...list, id];

class AdminBatchEnrollmentsScreen extends HookConsumerWidget {
  final String batchId;
  const AdminBatchEnrollmentsScreen({super.key, required this.batchId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    // Latest payload as a Listenable: the Add sheet (its own route) and the async actions read it fresh
    // instead of the values captured when they were opened.
    final latest = useState<_Data?>(null);
    final data = useAsyncData<_Data>(() async {
      final d = await _load(batchId);
      latest.value = d;
      return d;
    }, keys: [batchId]);

    useEffect(() {
      if (data.error != null && errorMessage(data.error) == _notFound) {
        Future.microtask(() {
          toast.error(_notFound);
          if (context.mounted) context.go('/admin/batches');
        });
      }
      return null;
    }, [data.error]);

    final processing = useState(false);
    final selected = useState<List<String>>(const []);
    final targetBatchId = useState('');
    final rosterSearch = useState('');
    final rq = useDebounced(rosterSearch.value, const Duration(milliseconds: 300)) ?? rosterSearch.value;
    final undo = useState<Future<void> Function()?>(null);
    final undoTimer = useRef<Timer?>(null);

    final batch = data.data?.batch;
    final enrolled = data.data?.enrolled ?? const <_Enrolled>[];
    final available = data.data?.available ?? const <Profile>[];
    final activeCount = data.data?.activeCount ?? 0;
    final remainingSeats = data.data?.seatsLeft ?? 0;
    final selectedSet = useMemoized(() => selected.value.toSet(), [selected.value]);

    useEffect(() {
      final d = data.data;
      if (d != null && targetBatchId.value.isEmpty) targetBatchId.value = d.allBatches.where((b) => b.id != d.batch.id).firstOrNull?.id ?? '';
      return null;
    }, [data.data, targetBatchId.value]);

    final filteredEnrolled = useMemoized(() => enrolled.where((s) => _matches(s.student, rq)).toList(), [enrolled, rq]);
    final enrolledRows = useWindowed(filteredEnrolled);

    /// sonner's `action: Undo` replacement: an inline Undo bar for ~6s.
    void offerUndo(Future<void> Function() run) {
      undoTimer.value?.cancel();
      undo.value = run;
      undoTimer.value = Timer(const Duration(seconds: 6), () => undo.value = null);
    }

    useEffect(
      () =>
          () => undoTimer.value?.cancel(),
      const [],
    );

    Future<void> runUndo() async {
      final run = undo.value;
      if (run == null) return;
      undo.value = null;
      processing.value = true;
      try {
        await run();
      } finally {
        processing.value = false;
      }
    }

    final selectedAvailable = useState<List<String>>(const []);
    Future<void> reloadQuiet() async {
      await data.refetch();
      selected.value = const [];
      selectedAvailable.value = const [];
    }

    /// Returns true when students were added (the sheet closes on that).
    Future<bool> enrollStudents(List<String> studentIds) async {
      final d = latest.value;
      if (d == null) return false;
      final unique = studentIds.where((s) => s.isNotEmpty).toSet().toList();
      if (unique.isEmpty) {
        toast.error('Select at least one student');
        return false;
      }
      processing.value = true;
      try {
        final existing = await _existing(batchId, unique);
        final byStudent = {for (final r in existing) r['student_id'] as String: r};
        final reactivate = <String>[];
        final insert = <String>[];
        var alreadyActive = 0;
        for (final id in unique) {
          final ex = byStudent[id];
          if (ex == null) {
            insert.add(id);
          } else if (ex['is_active'] == true) {
            alreadyActive++;
          } else {
            reactivate.add(ex['id'] as String);
          }
        }
        final seatsNeeded = reactivate.length + insert.length;
        if (d.activeCount + seatsNeeded > d.batch.capacity) {
          toast.error('Not enough seats', '$seatsNeeded needed, ${d.seatsLeft} left in ${d.batch.name}. Raise the capacity or pick fewer students.');
          return false;
        }
        if (seatsNeeded == 0) {
          toast.info('All selected students are already enrolled');
          return false;
        }
        // Allowed (a student can attend two batches), but never by accident.
        final elsewhere = unique.where((id) => (d.otherBatches[id] ?? const []).isNotEmpty).length;
        if (elsewhere > 0 && context.mounted) {
          processing.value = false;
          final ok = await confirm(
            context,
            elsewhere == unique.length && unique.length == 1
                ? 'This student is already in ${d.otherBatches[unique.first]!.join(', ')}. Add them to ${d.batch.name} as well? They will attend both batches.'
                : '$elsewhere of the ${unique.length} selected students are already in another batch. Add them here as well? They will attend both. To switch batches instead, use "Move" on their current batch.',
            title: 'Enrol in two batches?',
            confirmLabel: 'Add to both',
          );
          if (!ok || !context.mounted) return false;
          processing.value = true;
        }
        if (reactivate.isNotEmpty) await _setActive(reactivate, true);
        var inserted = <String>[];
        if (insert.isNotEmpty) {
          final rows = await supabase.from('enrollments').insert(insert.map((studentId) => {'student_id': studentId, 'batch_id': batchId, 'is_active': true}).toList()).select('id');
          inserted = rows.map((r) => r['id'] as String).toList();
        }
        await reloadQuiet();
        toast.success('Added $seatsNeeded student${_plural(seatsNeeded)} to ${d.batch.name}', alreadyActive > 0 ? '$alreadyActive already active' : null);
        final undoIds = [...reactivate, ...inserted];
        if (undoIds.isNotEmpty) {
          offerUndo(() async {
            try {
              await _setActive(undoIds, false);
            } catch (_) {
              toast.error('Failed to undo add operation');
              return;
            }
            toast.success('Bulk add reverted');
            await reloadQuiet();
          });
        }
        return true;
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to add selected students');
        return false;
      } finally {
        processing.value = false;
      }
    }

    Future<void> removeEnrollments(List<String> ids) async {
      if (ids.isEmpty) {
        toast.error('Select at least one enrollment');
        return;
      }
      final ok = await confirm(context, ids.length == 1 ? 'Remove this student from the batch?' : 'Remove ${ids.length} selected students from the batch?', confirmLabel: 'Remove', destructive: true);
      if (!ok) return;
      processing.value = true;
      try {
        await _setActive(ids, false);
        await reloadQuiet();
        toast.success('Removed ${ids.length} student${_plural(ids.length)} from ${batch?.name ?? 'the batch'}');
        offerUndo(() async {
          try {
            await _setActive(ids, true);
          } catch (_) {
            toast.error('Failed to undo change');
            return;
          }
          toast.success('Bulk removal reverted');
          await reloadQuiet();
        });
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to remove selected students');
      } finally {
        processing.value = false;
      }
    }

    Future<void> reassignEnrollments(List<String> ids) async {
      final d = latest.value;
      final targetId = targetBatchId.value;
      if (d == null || targetId.isEmpty) {
        toast.error('Select a target batch before moving students');
        return;
      }
      if (targetId == batchId) {
        toast.error('Target batch must be different from the current batch');
        return;
      }
      if (ids.isEmpty) {
        toast.error('Select at least one student to move');
        return;
      }
      final target = d.allBatches.where((b) => b.id == targetId).firstOrNull;
      if (target == null) {
        toast.error('Target batch not available');
        return;
      }
      final ok = await confirm(context, 'Move ${ids.length} selected student(s) to ${target.name}?', confirmLabel: 'Move');
      if (!ok) return;
      final idSet = ids.toSet();
      final rows = d.enrolled.where((s) => idSet.contains(s.enrollmentId)).toList();
      final studentIds = rows.map((s) => s.student.id).toList();
      if (studentIds.isEmpty) {
        toast.error('No valid selected students found for move');
        return;
      }
      processing.value = true;
      try {
        final res = await Future.wait<Object?>([
          supabase.from('enrollments').count().eq('batch_id', targetId).eq('is_active', true),
          _existing(targetId, studentIds),
          supabase.from('batches').select('capacity').eq('id', targetId).maybeSingle(),
        ]);
        final count = res[0] as int;
        final existing = res[1] as List<_Row>;
        final cap = res[2] as _Row?;
        final byStudent = {for (final r in existing) r['student_id'] as String: r};
        final reactivate = <String>[];
        final insert = <String>[];
        var alreadyActive = 0;
        for (final id in studentIds) {
          final ex = byStudent[id];
          if (ex == null) {
            insert.add(id);
          } else if (ex['is_active'] == true) {
            alreadyActive++;
          } else {
            reactivate.add(ex['id'] as String);
          }
        }
        final seatsNeeded = reactivate.length + insert.length;
        final targetCapacity = (cap?['capacity'] as num?)?.toInt() ?? 9007199254740991;
        if (count + seatsNeeded > targetCapacity) {
          toast.error('Target batch does not have enough capacity for this move');
          return;
        }
        final sourceIds = rows.map((s) => s.enrollmentId).toList();
        // Target first: if the insert fails the students stay in the source batch. Deactivating the source
        // first meant a failed insert dropped them out of both batches.
        if (reactivate.isNotEmpty) await _setActive(reactivate, true);
        var inserted = <String>[];
        if (insert.isNotEmpty) {
          final newRows = await supabase.from('enrollments').insert(insert.map((studentId) => {'student_id': studentId, 'batch_id': targetId, 'is_active': true}).toList()).select('id');
          inserted = newRows.map((r) => r['id'] as String).toList();
        }
        try {
          await _setActive(sourceIds, false);
        } catch (e) {
          // Source still active: undo the target side so the students are not enrolled twice.
          final targetUndo = [...reactivate, ...inserted];
          if (targetUndo.isNotEmpty) {
            try {
              await _setActive(targetUndo, false);
            } catch (e2, st2) {
              captureException(e2, stack: st2);
            }
          }
          rethrow;
        }
        await reloadQuiet();
        toast.success('Moved ${sourceIds.length} student${_plural(sourceIds.length)} to ${target.name}${alreadyActive > 0 ? ', $alreadyActive already active in target' : ''}');
        offerUndo(() async {
          try {
            await _setActive(sourceIds, true);
            final targetUndo = [...reactivate, ...inserted];
            if (targetUndo.isNotEmpty) await _setActive(targetUndo, false);
            toast.success('Bulk move reverted');
            await reloadQuiet();
          } catch (e, st) {
            captureException(e, stack: st);
            toast.error('Failed to undo bulk move');
          }
        });
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to move selected students');
      } finally {
        processing.value = false;
      }
    }

    final allFilteredSelected = filteredEnrolled.isNotEmpty && filteredEnrolled.every((s) => selectedSet.contains(s.enrollmentId));

    Widget body;
    if (data.loading && data.data == null) {
      body = const AppScreen(child: SkeletonList(count: 4));
    } else if (data.error != null && data.data == null) {
      body = AppScreen(
        child: ErrorState(error: data.error, onRetry: data.refetch),
      );
    } else if (batch == null) {
      body = const AppScreen(child: EmptyState(title: 'Batch not found'));
    } else {
      body = AppScreen(
        refreshing: data.refreshing,
        onRefresh: data.refresh,
        // The Undo bar sits in the Scaffold's bottom slot, which already shrinks this body.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                title: 'Back to Batches',
                variant: ButtonVariant.ghost,
                size: ButtonSize.sm,
                onPressed: () => context.go('/admin/batches'),
                icon: Icon(LucideIcons.arrowLeft, size: 16, color: c.primary),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppText('Batch Roster Manager', variant: TextVariant.title),
                AppText(
                  '${batch.name} - ${batch.subject} - Capacity $activeCount/${batch.capacity}${enrolled.length > activeCount ? ' · ${enrolled.length - activeCount} deactivated (no seat)' : ''}',
                  variant: TextVariant.caption,
                  tone: TextTone.muted,
                ),
              ],
            ),
            StatGrid(
              children: [
                StatTile(label: 'Enrolled', value: activeCount, color: Palette.indigo[600]),
                StatTile(label: 'Available', value: available.length, color: Palette.emerald[600]),
                StatTile(label: 'Remaining Seats', value: remainingSeats, color: Palette.amber[600]),
                StatTile(label: 'Selected', value: selected.value.length, color: Palette.blue[600]),
              ],
            ),
            AppInput(
              placeholder: 'Search enrolled students...',
              value: rosterSearch.value,
              onChanged: (v) => rosterSearch.value = v,
              left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            ),
            if (rosterSearch.value != rq) const AppText('Updating roster results...', variant: TextVariant.small, tone: TextTone.muted),
            AppButton(
              title: 'Add Students',
              fullWidth: true,
              disabled: processing.value || remainingSeats == 0,
              icon: const Icon(LucideIcons.userPlus, size: 16, color: Palette.white),
              onPressed: () {
                selectedAvailable.value = const [];
                showAppSheet<void>(
                  context,
                  header: const SizedBox.shrink(),
                  maxHeightFraction: 0.85,
                  scroll: false,
                  builder: (_) => _AddStudentsSheet(latest: latest, processing: processing, selectedAvailable: selectedAvailable, enroll: enrollStudents),
                );
              },
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppText('Enrolled Students (${enrolled.length})', variant: TextVariant.heading),
                  Container(
                    margin: const EdgeInsets.symmetric(vertical: Spacing.sm),
                    padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                    decoration: BoxDecoration(
                      border: Border.symmetric(
                        horizontal: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Spacing.sm,
                      children: [
                        Wrap(
                          spacing: Spacing.sm,
                          runSpacing: Spacing.sm,
                          children: [
                            AppButton(
                              title: allFilteredSelected ? 'Unselect Filtered' : 'Select Filtered',
                              size: ButtonSize.sm,
                              variant: ButtonVariant.outline,
                              disabled: processing.value || filteredEnrolled.isEmpty,
                              onPressed: () {
                                final filteredIds = {for (final s in filteredEnrolled) s.enrollmentId};
                                selected.value = allFilteredSelected ? selected.value.where((id) => !filteredIds.contains(id)).toList() : {...selected.value, ...filteredIds}.toList();
                              },
                            ),
                            AppButton(
                              title: 'Remove Selected',
                              size: ButtonSize.sm,
                              variant: ButtonVariant.destructive,
                              onPressed: () => removeEnrollments(selected.value),
                              disabled: processing.value || selected.value.isEmpty,
                            ),
                          ],
                        ),
                        AppSelect<String>(
                          placeholder: 'Select target batch for move',
                          value: targetBatchId.value.isEmpty ? null : targetBatchId.value,
                          onChanged: (v) => targetBatchId.value = v,
                          searchable: true,
                          options: [
                            for (final b in (data.data?.allBatches ?? const <Batch>[]).where((b) => b.id != batchId))
                              SelectOption(value: b.id, label: '${b.name}${b.subject.isNotEmpty ? ' - ${b.subject}' : ''}'),
                          ],
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: AppButton(
                            title: 'Move Selected',
                            size: ButtonSize.sm,
                            onPressed: () => reassignEnrollments(selected.value),
                            disabled: processing.value || selected.value.isEmpty || targetBatchId.value.isEmpty,
                            icon: const Icon(LucideIcons.users, size: 14, color: Palette.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (filteredEnrolled.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: Spacing.lg),
                      child: AppText('No students found for this search', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                    )
                  else
                    for (final s in enrolledRows.visible)
                      CheckRow(
                        key: ValueKey(s.enrollmentId),
                        checked: selectedSet.contains(s.enrollmentId),
                        onToggle: () => selected.value = _toggleIn(selected.value, s.enrollmentId),
                        title: (s.student.fullName?.isNotEmpty ?? false) ? s.student.fullName! : 'No name',
                        subtitle: '${s.student.email} · Enrolled: ${_localDate(s.enrolledAt)}',
                        // The batch card counts only active students and the edit wizard drops these silently:
                        // mark them here so one batch stops showing three different numbers.
                        // Short label on purpose: AppBadge does not shrink its text, and anything longer
                        // overflows this row next to "Remove" at 320 dp / 1.6x.
                        badge: s.student.isActive ? null : const AppBadge(label: 'Deactivated', tone: BadgeTone.destructive),
                        disabled: processing.value,
                        right: AppButton(
                          title: 'Remove',
                          size: ButtonSize.sm,
                          variant: ButtonVariant.ghost,
                          onPressed: () => removeEnrollments([s.enrollmentId]),
                          disabled: processing.value,
                          padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
                        ),
                      ),
                  ShowMore(remaining: enrolledRows.remaining, pageSize: enrolledRows.pageSize, onTap: enrolledRows.showMore),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // The Undo bar lives in the Scaffold's bottom slot: inside the scroll body it sat under the fold.
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Batch Roster'),
      body: body,
      bottomNavigationBar: undo.value == null
          ? null
          : SafeArea(
              top: false,
              child: Container(
                margin: const EdgeInsets.fromLTRB(Spacing.md, 0, Spacing.md, Spacing.sm),
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                decoration: BoxDecoration(color: isDark ? Palette.slate[800] : Palette.slate[900], borderRadius: BorderRadius.circular(Radii.lg)),
                child: Row(
                  spacing: Spacing.md,
                  children: [
                    const Expanded(child: AppText('Change applied', variant: TextVariant.label, tone: TextTone.inverse, maxLines: 2)),
                    AppButton(title: 'Undo', size: ButtonSize.sm, variant: ButtonVariant.secondary, onPressed: runUndo, disabled: processing.value),
                  ],
                ),
              ),
            ),
    );
  }
}

/// `new Date(v).toLocaleDateString()` (device locale).
String _localDate(String v) {
  final d = DateTime.tryParse(v);
  return d == null ? v : DateFormat.yMd().format(d.toLocal());
}

/// "Add Students to Batch" sheet. Reads the parent's live notifiers so it stays in sync after each add.
class _AddStudentsSheet extends HookConsumerWidget {
  final ValueNotifier<_Data?> latest;
  final ValueNotifier<bool> processing;
  final ValueNotifier<List<String>> selectedAvailable;
  final Future<bool> Function(List<String> ids) enroll;
  const _AddStudentsSheet({required this.latest, required this.processing, required this.selectedAvailable, required this.enroll});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final d = useValueListenable(latest);
    final busy = useValueListenable(processing);
    final sel = useValueListenable(selectedAvailable);
    final addSearch = useState('');
    final aq = useDebounced(addSearch.value, const Duration(milliseconds: 300)) ?? addSearch.value;
    final available = d?.available ?? const <Profile>[];
    final remainingSeats = d?.seatsLeft ?? 0;
    final other = d?.otherBatches ?? const <String, List<String>>{};
    final filteredAvailable = useMemoized(() => available.where((s) => _matches(s, aq)).toList(), [available, aq]);
    final availableRows = useWindowed(filteredAvailable);
    final selSet = useMemoized(() => sel.toSet(), [sel]);
    final allAvailSelected = filteredAvailable.isNotEmpty && filteredAvailable.every((s) => selSet.contains(s.id));

    return Column(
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
                    const AppText('Add Students to Batch', variant: TextVariant.heading),
                    AppText('Remaining seats: $remainingSeats', variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
              AppIconButton(
                label: 'Close',
                size: 40,
                onPressed: () => Navigator.of(context).pop(),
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
                AppInput(
                  placeholder: 'Search available students...',
                  value: addSearch.value,
                  onChanged: (v) => addSearch.value = v,
                  left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
                ),
                if (addSearch.value != aq) const AppText('Updating available student matches...', variant: TextVariant.small, tone: TextTone.muted),
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: Spacing.sm,
                  children: [
                    AppButton(
                      title: allAvailSelected ? 'Unselect Filtered' : 'Select Filtered',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      disabled: busy || filteredAvailable.isEmpty,
                      onPressed: () {
                        final ids = {for (final s in filteredAvailable) s.id};
                        selectedAvailable.value = allAvailSelected ? sel.where((id) => !ids.contains(id)).toList() : {...sel, ...ids}.toList();
                      },
                    ),
                    AppButton(
                      title: 'Add Selected (${sel.length})',
                      size: ButtonSize.sm,
                      disabled: busy || sel.isEmpty,
                      loading: busy,
                      onPressed: () async {
                        final ok = await enroll(sel);
                        if (ok && context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ],
                ),
                if (filteredAvailable.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: Spacing.lg),
                    child: AppText('No available students', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                  )
                else
                  for (final s in availableRows.visible)
                    CheckRow(
                      key: ValueKey(s.id),
                      checked: selSet.contains(s.id),
                      onToggle: () => selectedAvailable.value = _toggleIn(sel, s.id),
                      title: _labelOf(s),
                      subtitle: s.email,
                      badge: (other[s.id] ?? const []).isEmpty ? const AppBadge(label: 'No batch', tone: BadgeTone.success) : AppBadge(label: 'In ${other[s.id]!.join(', ')}', tone: BadgeTone.warning),

                      disabled: busy,
                      right: AppButton(
                        title: 'Add',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.ghost,
                        onPressed: () => enroll([s.id]),
                        disabled: busy,
                        padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
                      ),
                    ),
                ShowMore(remaining: availableRows.remaining, pageSize: availableRows.pageSize, onTap: availableRows.showMore),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: AppButton(title: 'Close', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), fullWidth: true),
        ),
      ],
    );
  }
}
