import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgresChangeEvent;

import '../../core/api.dart' show api, errorMessage;
import '../../core/supabase.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getTodayIST, monthNames;
import '../../lib/monitoring.dart';
import '../../lib/work_done.dart';
import '../../models/work_done_entry.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'work_done_entry_sheet.dart';

const _weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

enum _ViewMode { calendar, list }
enum _VisFilter { all, shared, hidden }

class WorkDoneWorkspace extends HookConsumerWidget {
  final String currentUserId;
  final List<WorkDoneBatchOption> batches;
  final List<WorkDonePersonOption> students;
  final List<WorkDonePersonOption> tutors;
  final String? initialBatchId;
  final String? initialStudentId;

  const WorkDoneWorkspace({
    super.key,
    required this.currentUserId,
    required this.batches,
    required this.students,
    required this.tutors,
    this.initialBatchId,
    this.initialStudentId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final todayIso = useMemoized(getTodayIST);

    final scope = useState(initialStudentId != null && initialBatchId == null ? 'student' : 'batch');
    final selectedBatchId = useState<String?>(
      initialBatchId != null && batches.any((b) => b.id == initialBatchId)
          ? initialBatchId
          : batches.firstOrNull?.id,
    );
    final selectedStudentId = useState<String?>(
      initialStudentId != null && students.any((s) => s.id == initialStudentId)
          ? initialStudentId
          : students.firstOrNull?.id,
    );
    final monthCursor = useState(DateTime(int.parse(todayIso.substring(0, 4)), int.parse(todayIso.substring(5, 7))));
    final viewMode = useState(_ViewMode.calendar);
    final visFilter = useState(_VisFilter.all);
    final entries = useState<List<WorkDoneEntry>>(const []);
    final loading = useState(true);
    final copying = useState(false);

    final year = monthCursor.value.year;
    final month = monthCursor.value.month;
    final mm = month.toString().padLeft(2, '0');
    final totalDays = DateTime.utc(year, month + 1, 0).day;
    final monthStart = '$year-$mm-01';
    final monthEnd = '$year-$mm-${totalDays.toString().padLeft(2, '0')}';
    final targetId = scope.value == 'batch' ? selectedBatchId.value : selectedStudentId.value;
    final runId = useRef(0);

    final fetchEntries = useCallback(() async {
      final run = ++runId.value;
      if (targetId == null || targetId.isEmpty) {
        entries.value = const [];
        loading.value = false;
        return;
      }
      loading.value = true;
      try {
        final base = supabase
            .from('work_done_entries')
            .select()
            .eq('scope_type', scope.value)
            .gte('entry_date', monthStart)
            .lte('entry_date', monthEnd);
        final scoped = scope.value == 'batch' ? base.eq('batch_id', targetId) : base.eq('student_id', targetId);
        final rows = await scoped
            .order('entry_date', ascending: true)
            .order('start_time', ascending: true, nullsFirst: false)
            .order('created_at', ascending: true);
        if (!context.mounted || run != runId.value) return;
        entries.value = rows.map(WorkDoneEntry.fromJson).toList();
      } catch (err, st) {
        captureException(err, stack: st);
        if (!context.mounted || run != runId.value) return;
        toast.error('Could not load schedule entries', errorMessage(err, ''));
        entries.value = const [];
      } finally {
        if (context.mounted && run == runId.value) loading.value = false;
      }
    }, [scope.value, targetId, monthStart, monthEnd]);

    useEffect(() {
      fetchEntries();
      return null;
    }, [fetchEntries]);

    useEffect(() {
      if (targetId == null) return null;
      final channel = supabase
          .channel('wd-flutter-${scope.value}-$targetId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'work_done_entries',
            callback: (_) => fetchEntries(),
          )
          .subscribe();
      return () => supabase.removeChannel(channel);
    }, [scope.value, targetId, fetchEntries]);

    final filtered = useMemoized(() {
      return switch (visFilter.value) {
        _VisFilter.shared => entries.value.where((e) => e.showToStudent).toList(),
        _VisFilter.hidden => entries.value.where((e) => !e.showToStudent).toList(),
        _VisFilter.all => entries.value,
      };
    }, [entries.value, visFilter.value]);

    final byDate = useMemoized(() {
      final map = <String, List<WorkDoneEntry>>{};
      for (final e in filtered) {
        (map[e.entryDate] ??= []).add(e);
      }
      return map;
    }, [filtered]);

    final recentSubjects = useMemoized(
      () => entries.value.map((e) => e.subject.trim()).where((s) => s.isNotEmpty).toSet().toList(),
      [entries.value],
    );
    final sharedCount = useMemoized(() => entries.value.where((e) => e.showToStudent).length, [entries.value]);
    final firstOffset = DateTime.utc(year, month, 1).weekday % 7;

    Future<void> saveEntry(WorkDoneSaveResult res) async {
      if (res.existingId != null) {
        await supabase.from('work_done_entries').update(res.row).eq('id', res.existingId!);
        toast.success('Updated schedule entry');
      } else {
        final dateStr = res.row['entry_date'] as String;
        final ay = int.parse(dateStr.substring(0, 4));
        final am = int.parse(dateStr.substring(5, 7));
        final dates = expandBulkDates(
          year: ay,
          month: am,
          anchorDate: dateStr,
          bulkMode: res.bulkMode,
          selectedWeekdays: res.selectedWeekdays,
        );
        final rows = [for (final d in dates) {...res.row, 'entry_date': d}];
        await supabase.from('work_done_entries').insert(rows);
        toast.success(rows.length == 1 ? 'Saved entry for ${dates.first}' : 'Added ${rows.length} entries');
      }
      await fetchEntries();
    }

    Future<void> deleteEntry(String id) async {
      await supabase.from('work_done_entries').delete().eq('id', id);
      toast.success('Entry deleted');
      await fetchEntries();
    }

    Future<void> toggleShare(WorkDoneEntry entry, bool nextShow) async {
      entries.value = [for (final e in entries.value) e.id == entry.id ? e.copyWith(showToStudent: nextShow) : e];
      try {
        await supabase.from('work_done_entries').update({'show_to_student': nextShow}).eq('id', entry.id);
        toast.success(nextShow ? 'Shared with student & parent' : 'Hidden from student & parent');
      } catch (e) {
        entries.value = [for (final x in entries.value) x.id == entry.id ? entry : x];
        toast.error('Could not update visibility', errorMessage(e, ''));
      }
    }

    void openEntrySheet({required String date, WorkDoneEntry? existing}) {
      showAppSheet<void>(
        context,
        title: existing != null ? 'Edit Schedule / Work Done' : 'Add Schedule / Work Done',
        subtitle: existing != null ? existing.entryDate : 'Plan subject, timing, portions, pages & privacy',
        builder: (_) => WorkDoneEntrySheet(
          initialDate: date,
          initialScope: scope.value,
          initialBatchId: selectedBatchId.value,
          initialStudentId: selectedStudentId.value,
          currentUserId: currentUserId,
          batches: batches,
          students: students,
          tutors: tutors,
          recentSubjects: recentSubjects,
          existingEntry: existing,
          onSave: saveEntry,
          onDelete: deleteEntry,
        ),
      );
    }

    void openDaySheet(String dateStr) async {
      final list = byDate[dateStr] ?? const [];
      var absentees = <String>[];
      if (scope.value == 'batch' && selectedBatchId.value != null) {
        try {
          final rows = await supabase
              .from('attendance')
              .select('student_id, profiles:student_id(full_name, email)')
              .eq('batch_id', selectedBatchId.value!)
              .eq('date', dateStr)
              .eq('status', 'absent');
          for (final row in rows) {
            final raw = row['profiles'];
            final p = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
            final n = (p?['full_name'] as String?)?.isNotEmpty == true ? p!['full_name'] as String : p?['email'] as String?;
            if (n != null && n.isNotEmpty) absentees.add(n);
          }
        } catch (_) {}
      }
      if (!context.mounted) return;
      final scopeLabel = scope.value == 'batch'
          ? (batches.where((b) => b.id == selectedBatchId.value).firstOrNull?.name ?? 'Batch')
          : (students.where((s) => s.id == selectedStudentId.value).firstOrNull?.name ?? 'Student');
      showAppSheet<void>(
        context,
        title: dateStr,
        subtitle: '${list.length} session${list.length == 1 ? '' : 's'}',
        builder: (sheetCtx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                AppButton(
                  title: 'Add Session',
                  size: ButtonSize.sm,
                  icon: Icon(LucideIcons.plus, size: 15, color: c.primaryForeground),
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    openEntrySheet(date: dateStr);
                  },
                ),
                AppButton(
                  title: 'Copy Yesterday',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  icon: Icon(LucideIcons.copy, size: 15, color: c.foreground),
                  onPressed: () async {
                    if (targetId == null) return;
                    final srcDate = previousDayIso(dateStr);
                    try {
                      final base = supabase
                          .from('work_done_entries')
                          .select('scope_type, batch_id, student_id, chapter_id, start_time, end_time, subject, topic, tutor_id, show_subject, show_timing, show_topic, show_portions, show_pages, show_tutor, show_notes')
                          .eq('scope_type', scope.value)
                          .eq('entry_date', srcDate);
                      final rows = await (scope.value == 'batch' ? base.eq('batch_id', targetId) : base.eq('student_id', targetId));
                      if (rows.isEmpty) {
                        toast.info('No entries found on $srcDate');
                        return;
                      }
                      final inserts = [
                        for (final r in rows)
                          {
                            ...r,
                            'entry_date': dateStr,
                            'portions_completed': null,
                            'pages_completed': null,
                            'notes': null,
                            'show_to_student': false,
                          },
                      ];
                      await supabase.from('work_done_entries').insert(inserts);
                      toast.success('Copied ${inserts.length} draft${inserts.length == 1 ? '' : 's'} from $srcDate');
                      await fetchEntries();
                      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                    } catch (e) {
                      toast.error('Copy failed', errorMessage(e, ''));
                    }
                  },
                ),
                if (list.isNotEmpty)
                  AppButton(
                    title: 'WhatsApp Copy',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    icon: Icon(LucideIcons.messageCircle, size: 15, color: Palette.emerald[600]),
                    onPressed: () async {
                      final msg = formatWorkDoneWhatsAppMessage(list, scopeLabel, dateStr);
                      if (msg.isEmpty) {
                        toast.info('Share at least one entry first');
                        return;
                      }
                      await Clipboard.setData(ClipboardData(text: msg));
                      toast.success('Copied student-safe summary');
                    },
                  ),
                if (list.any((e) => e.showToStudent) && targetId != null)
                  AppButton(
                    title: 'Notify',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    icon: Icon(LucideIcons.bell, size: 15, color: Palette.blue[600]),
                    onPressed: () async {
                      final n = list.where((e) => e.showToStudent).length;
                      try {
                        await api<Map<String, dynamic>>('/api/notifications/send', body: {
                          'title': 'Work Done Updated ($dateStr)',
                          'message': '$n class update${n == 1 ? '' : 's'} shared for $scopeLabel.',
                          'type': 'class',
                          'link': '/student/work-done',
                          'recipients': scope.value == 'batch' ? ['batch:$targetId'] : [targetId],
                        });
                        toast.success('Notification sent');
                      } catch (e) {
                        toast.error('Notification failed', errorMessage(e, ''));
                      }
                    },
                  ),
              ],
            ),
            if (absentees.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(Spacing.sm),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(color: Palette.amber[300]!),
                ),
                child: AppText('Absent (${absentees.length}): ${absentees.join(', ')}', variant: TextVariant.small),
              ),
            for (final entry in list)
              _WorkDoneRowCard(
                entry: entry,
                onToggleShare: (v) async {
                  await toggleShare(entry, v);
                  if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                },
                onEdit: () {
                  Navigator.of(sheetCtx).pop();
                  openEntrySheet(date: entry.entryDate, existing: entry);
                },
                onDelete: () async {
                  final ok = await confirm(sheetCtx, 'Delete this entry?', title: 'Delete entry', confirmLabel: 'Delete', destructive: true);
                  if (!ok) return;
                  await deleteEntry(entry.id);
                  if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                },
              ),
          ],
        ),
      );
    }

    Future<void> copyLastWeekToMonth() async {
      if (targetId == null) return;
      final srcMonday = previousWeekMonday(todayIso);
      final ok = await confirm(
        context,
        'Copy the week starting $srcMonday onto every matching weekday in ${monthNames[month - 1]} $year as hidden drafts? Portions and page numbers are cleared.',
        title: 'Copy Week to Month',
        confirmLabel: 'Copy',
      );
      if (!ok) return;
      copying.value = true;
      try {
        final count = await supabase.rpc('copy_work_done_week_to_month', params: {
          'p_scope_type': scope.value,
          'p_batch_id': scope.value == 'batch' ? targetId : null,
          'p_student_id': scope.value == 'student' ? targetId : null,
          'p_source_week_start': srcMonday,
          'p_target_month': monthStart,
        });
        toast.success('Copied ${count ?? 0} weekday-aligned entries as hidden drafts');
        await fetchEntries();
      } catch (e) {
        toast.error('Copy failed', errorMessage(e, ''));
      } finally {
        if (context.mounted) copying.value = false;
      }
    }

    Future<void> copyPrevMonth() async {
      if (targetId == null) return;
      final prev = DateTime.utc(year, month - 1, 1);
      final ok = await confirm(
        context,
        'Copy entries from ${monthNames[prev.month - 1]} ${prev.year} into ${monthNames[month - 1]} $year as hidden drafts? Portions and page numbers are cleared.',
        title: 'Copy Previous Month',
        confirmLabel: 'Copy',
      );
      if (!ok) return;
      copying.value = true;
      try {
        final fromStart = '${prev.year}-${prev.month.toString().padLeft(2, '0')}-01';
        final count = await supabase.rpc('copy_work_done_month', params: {
          'p_scope_type': scope.value,
          'p_batch_id': scope.value == 'batch' ? targetId : null,
          'p_student_id': scope.value == 'student' ? targetId : null,
          'p_from_month': fromStart,
          'p_to_month': monthStart,
        });
        toast.success('Copied ${count ?? 0} entries as hidden drafts');
        await fetchEntries();
      } catch (e) {
        toast.error('Copy failed', errorMessage(e, ''));
      } finally {
        if (context.mounted) copying.value = false;
      }
    }

    Future<void> bulkVisibility(bool show) async {
      if (entries.value.isEmpty) return;
      final ok = await confirm(
        context,
        show
            ? 'Share all ${entries.value.length} entries in ${monthNames[month - 1]} with students & parents?'
            : 'Hide all ${entries.value.length} entries in ${monthNames[month - 1]} from students & parents?',
        title: show ? 'Share Month' : 'Hide Month',
        confirmLabel: show ? 'Share All' : 'Hide All',
      );
      if (!ok) return;
      try {
        final ids = entries.value.map((e) => e.id).toList();
        await supabase.from('work_done_entries').update({'show_to_student': show}).inFilter('id', ids);
        toast.success(show ? 'Shared ${ids.length} entries' : 'Hid ${ids.length} entries');
        await fetchEntries();
      } catch (e) {
        toast.error('Bulk update failed', errorMessage(e, ''));
      }
    }

    final sortedDates = byDate.keys.toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppButton(
              title: 'Add Entry',
              size: ButtonSize.sm,
              disabled: targetId == null,
              icon: Icon(LucideIcons.plus, size: 16, color: c.primaryForeground),
              onPressed: () => openEntrySheet(date: todayIso),
            ),
            AppButton(
              title: 'Copy Week → Month',
              size: ButtonSize.sm,
              variant: ButtonVariant.outline,
              loading: copying.value,
              disabled: targetId == null,
              icon: Icon(LucideIcons.copy, size: 15, color: c.foreground),
              onPressed: copyLastWeekToMonth,
            ),
            AppButton(
              title: 'Copy Prev. Month',
              size: ButtonSize.sm,
              variant: ButtonVariant.outline,
              loading: copying.value,
              disabled: targetId == null,
              icon: Icon(LucideIcons.copy, size: 15, color: c.foreground),
              onPressed: copyPrevMonth,
            ),
            AppButton(
              title: 'Monthly WhatsApp',
              size: ButtonSize.sm,
              variant: ButtonVariant.outline,
              disabled: entries.value.isEmpty,
              icon: Icon(LucideIcons.messageCircle, size: 15, color: Palette.emerald[600]),
              onPressed: () async {
                final scopeLabel = scope.value == 'batch'
                    ? (batches.where((b) => b.id == selectedBatchId.value).firstOrNull?.name ?? 'Batch')
                    : (students.where((s) => s.id == selectedStudentId.value).firstOrNull?.name ?? 'Student');
                final msg = formatWorkDoneWhatsAppMonthlyMessage(entries.value, scopeLabel, '${monthNames[month - 1]} $year');
                if (msg.isEmpty) {
                  toast.info('Share at least one entry this month first');
                  return;
                }
                await Clipboard.setData(ClipboardData(text: msg));
                toast.success('Copied monthly student-safe summary');
              },
            ),
          ],
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Segmented<String>(
                value: scope.value,
                onChanged: (v) => scope.value = v,
                options: const [
                  SegmentOption(value: 'batch', label: 'Batch'),
                  SegmentOption(value: 'student', label: 'Student'),
                ],
              ),
              if (scope.value == 'batch')
                AppSelect<String>(
                  label: 'Batch',
                  value: selectedBatchId.value,
                  placeholder: 'No batches available',
                  options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} — ${b.subject}')],
                  onChanged: (v) => selectedBatchId.value = v,
                )
              else
                AppSelect<String>(
                  label: 'Student',
                  value: selectedStudentId.value,
                  placeholder: 'No students available',
                  searchable: students.length > 8,
                  options: [for (final s in students) SelectOption(value: s.id, label: s.name)],
                  onChanged: (v) => selectedStudentId.value = v,
                ),
              Row(
                children: [
                  AppIconButton(
                    label: 'Previous month',
                    onPressed: () => monthCursor.value = DateTime(year, month - 1),
                    icon: Icon(LucideIcons.chevronLeft, size: 18, color: c.foreground),
                  ),
                  Expanded(
                    child: Center(
                      child: AppText('${monthNames[month - 1]} $year', variant: TextVariant.heading),
                    ),
                  ),
                  AppIconButton(
                    label: 'Next month',
                    onPressed: () => monthCursor.value = DateTime(year, month + 1),
                    icon: Icon(LucideIcons.chevronRight, size: 18, color: c.foreground),
                  ),
                ],
              ),
              Segmented<_ViewMode>(
                value: viewMode.value,
                onChanged: (v) => viewMode.value = v,
                options: const [
                  SegmentOption(value: _ViewMode.calendar, label: 'Calendar'),
                  SegmentOption(value: _ViewMode.list, label: 'List'),
                ],
              ),
              Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: [
                  AppChip(label: 'All (${entries.value.length})', selected: visFilter.value == _VisFilter.all, onTap: () => visFilter.value = _VisFilter.all),
                  AppChip(label: 'Shared ($sharedCount)', selected: visFilter.value == _VisFilter.shared, onTap: () => visFilter.value = _VisFilter.shared),
                  AppChip(label: 'Hidden (${entries.value.length - sharedCount})', selected: visFilter.value == _VisFilter.hidden, onTap: () => visFilter.value = _VisFilter.hidden),
                ],
              ),
              if (entries.value.isNotEmpty)
                Wrap(
                  spacing: Spacing.xs,
                  runSpacing: Spacing.xs,
                  children: [
                    AppButton(
                      title: 'Share Month',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: () => bulkVisibility(true),
                    ),
                    AppButton(
                      title: 'Hide Month',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: () => bulkVisibility(false),
                    ),
                  ],
                ),
            ],
          ),
        ),
        StatGrid(
          children: [
            StatTile(label: 'Sessions', value: '${entries.value.length}', color: Palette.blue[600]),
            StatTile(label: 'Shared', value: '$sharedCount', color: Palette.emerald[600]),
            StatTile(label: 'Hidden', value: '${entries.value.length - sharedCount}', color: Palette.amber[600]),
            StatTile(label: 'Subjects', value: '${recentSubjects.length}', color: Palette.indigo[600]),
          ],
        ),
        if (targetId == null)
          EmptyState(
            title: scope.value == 'batch' ? 'No batches assigned' : 'No students available',
            description: 'Add or assign a batch/student to start scheduling.',
          )
        else if (loading.value && entries.value.isEmpty)
          const SkeletonList(count: 3)
        else if (viewMode.value == _ViewMode.calendar)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.xs,
              children: [
                Row(
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: Center(
                          child: AppText(
                            _weekdays[i],
                            variant: TextVariant.small,
                            color: i == 0 ? Palette.rose[500] : c.mutedForeground,
                          ),
                        ),
                      ),
                  ],
                ),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: firstOffset + totalDays,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    childAspectRatio: 0.78,
                  ),
                  itemBuilder: (_, index) {
                    if (index < firstOffset) return const SizedBox.shrink();
                    final day = index - firstOffset + 1;
                    final dateStr = '$year-$mm-${day.toString().padLeft(2, '0')}';
                    final items = byDate[dateStr] ?? const [];
                    final isToday = dateStr == todayIso;
                    final hasShared = items.any((e) => e.showToStudent);
                    final hasHidden = items.any((e) => !e.showToStudent);

                    return RepaintBoundary(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(Radii.md),
                        onTap: () => items.isNotEmpty ? openDaySheet(dateStr) : openEntrySheet(date: dateStr),
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: isToday
                                ? (isDark ? const Color.fromRGBO(2, 132, 199, 0.22) : Palette.blue[50])
                                : (items.isNotEmpty ? c.card : c.muted.withValues(alpha: 0.35)),
                            borderRadius: BorderRadius.circular(Radii.md),
                            border: Border.all(
                              color: isToday ? Palette.blue[500]! : c.border,
                              width: isToday ? 1.5 : 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Align(
                                alignment: Alignment.topLeft,
                                child: AppText(
                                  '$day',
                                  variant: TextVariant.small,
                                  color: isToday ? Palette.blue[600] : c.foreground,
                                ),
                              ),
                              if (items.isNotEmpty)
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  spacing: 2,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: hasShared ? Palette.emerald[100] : Palette.amber[100],
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: AppText(
                                        items.first.subject,
                                        variant: TextVariant.small,
                                        maxLines: 1,
                                        color: hasShared ? Palette.emerald[800] : Palette.amber[800],
                                      ),
                                    ),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          spacing: 2,
                                          children: [
                                            if (hasShared) Container(width: 5, height: 5, decoration: BoxDecoration(color: Palette.emerald[500], shape: BoxShape.circle)),
                                            if (hasHidden) Container(width: 5, height: 5, decoration: BoxDecoration(color: Palette.amber[500], shape: BoxShape.circle)),
                                          ],
                                        ),
                                        if (items.length > 1)
                                          AppText('+${items.length - 1}', variant: TextVariant.small, tone: TextTone.muted),
                                      ],
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          )
        else if (sortedDates.isEmpty)
          const EmptyState(
            title: 'No entries this month',
            description: 'Tap Add Entry to log subjects, timings, portions, and page numbers.',
          )
        else
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            addAutomaticKeepAlives: false,
            itemCount: sortedDates.length,
            itemBuilder: (_, idx) {
              final d = sortedDates[idx];
              final items = byDate[d] ?? const [];
              return Padding(
                padding: const EdgeInsets.only(bottom: Spacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.xs,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        AppText(d, variant: TextVariant.label, tone: TextTone.muted),
                        TextButton.icon(
                          onPressed: () => openEntrySheet(date: d),
                          icon: const Icon(LucideIcons.plus, size: 14),
                          label: const Text('Add'),
                        ),
                      ],
                    ),
                    for (final entry in items)
                      _WorkDoneRowCard(
                        entry: entry,
                        onToggleShare: (v) => toggleShare(entry, v),
                        onEdit: () => openEntrySheet(date: entry.entryDate, existing: entry),
                        onDelete: () async {
                          final ok = await confirm(context, 'Delete this entry?', title: 'Delete entry', confirmLabel: 'Delete', destructive: true);
                          if (ok) await deleteEntry(entry.id);
                        },
                      ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

class _WorkDoneRowCard extends ConsumerWidget {
  final WorkDoneEntry entry;
  final ValueChanged<bool> onToggleShare;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _WorkDoneRowCard({
    required this.entry,
    required this.onToggleShare,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final time = formatWorkDoneTimeRange(entry.startTime, entry.endTime);
    final visCount = countVisibleFields(WorkDonePrivacyFlags.fromEntry(entry));

    return RepaintBoundary(
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: Spacing.xs,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AppText(entry.subject, variant: TextVariant.heading),
                      if (time.isNotEmpty) AppBadge(label: time, tone: BadgeTone.neutral),
                      AppBadge(
                        label: entry.showToStudent ? 'Shared · $visCount/$totalWorkDonePrivacyFields' : 'Hidden',
                        tone: entry.showToStudent ? BadgeTone.success : BadgeTone.warning,
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(value: entry.showToStudent, onChanged: onToggleShare),
              ],
            ),
            if ((entry.topic ?? '').isNotEmpty) AppText(entry.topic!, variant: TextVariant.label, tone: TextTone.primary),
            if ((entry.portionsCompleted ?? '').isNotEmpty) AppText(entry.portionsCompleted!, variant: TextVariant.caption),
            if ((entry.pagesCompleted ?? '').isNotEmpty || (entry.tutorNameSnapshot ?? '').isNotEmpty)
              Wrap(
                spacing: Spacing.md,
                children: [
                  if ((entry.pagesCompleted ?? '').isNotEmpty) AppText('Pages: ${entry.pagesCompleted}', variant: TextVariant.small, tone: TextTone.muted),
                  if ((entry.tutorNameSnapshot ?? '').isNotEmpty) AppText('Tutor: ${entry.tutorNameSnapshot}', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            if ((entry.notes ?? '').isNotEmpty) AppText('Note: ${entry.notes}', variant: TextVariant.small, tone: TextTone.muted),
            if (entry.updatedAt.isNotEmpty) AppText('Updated ${entry.updatedAt.length >= 16 ? entry.updatedAt.substring(0, 16).replaceFirst('T', ' ') : entry.updatedAt}', variant: TextVariant.small, tone: TextTone.muted),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: Spacing.xs,
              children: [
                AppButton(title: 'Edit', size: ButtonSize.sm, variant: ButtonVariant.ghost, icon: Icon(LucideIcons.pencil, size: 14, color: c.foreground), onPressed: onEdit),
                AppButton(title: 'Delete', size: ButtonSize.sm, variant: ButtonVariant.ghost, icon: Icon(LucideIcons.trash2, size: 14, color: Palette.red[600]), onPressed: onDelete),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
