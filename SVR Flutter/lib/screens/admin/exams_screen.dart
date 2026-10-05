import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/retry.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getTodayIST;
import '../../models/batch.dart';
import '../../models/exam.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../learning/chapter_picker.dart' show ChapterPickerField;
import '../../ui/ui.dart';
import 'components/paged_select.dart';

class _Data {
  final List<Batch> batches;
  final List<Exam> exams;
  const _Data({required this.batches, required this.exams});

  factory _Data.fromJson(Object? j) {
    final m = j as Map;
    return _Data(
      batches: ((m['batches'] as List?) ?? const []).map((e) => Batch.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      exams: ((m['exams'] as List?) ?? const []).map((e) => Exam.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
    );
  }
  Map<String, dynamic> toJson() => {'batches': batches.map((b) => b.toJson()).toList(), 'exams': exams.map((e) => e.toJson()).toList()};
}

enum ExamWhen { upcoming, past, all }

/// `HH:mm` of a Postgres TIME (`09:00:00`) or an already-short value; empty stays empty.
String examHhmm(String? t) => t == null || t.length < 5 ? (t ?? '') : t.substring(0, 5);

/// Exam dates (YYYY-MM-DD) in display order: today onwards ascending (next exam first), then past dates
/// newest first. [when] keeps only one side.
List<String> orderExamDates(Iterable<String> dates, String today, ExamWhen when) {
  final unique = dates.toSet();
  final up = [for (final d in unique) if (d.compareTo(today) >= 0) d]..sort();
  final past = [for (final d in unique) if (d.compareTo(today) < 0) d]..sort((a, b) => b.compareTo(a));
  return switch (when) {
    ExamWhen.upcoming => up,
    ExamWhen.past => past,
    ExamWhen.all => [...up, ...past],
  };
}

/// Field errors of the exam form (empty = valid). Times are `HH:mm`.
Map<String, String> validateExamForm({required String name, required String batchId, required String date, required String start, required String end, required String totalMarks}) {
  final e = <String, String>{};
  if (name.trim().isEmpty) e['name'] = 'Exam name is required';
  if (batchId.isEmpty) e['batch'] = 'Pick a batch';
  if (date.isEmpty) e['date'] = 'Pick the exam date';
  if (start.isEmpty) e['start'] = 'Pick a start time';
  if (end.isEmpty) {
    e['end'] = 'Pick an end time';
  } else if (start.isNotEmpty && examHhmm(end).compareTo(examHhmm(start)) <= 0) {
    e['end'] = 'End time must be after the start time';
  }
  final marks = int.tryParse(totalMarks.trim());
  if (marks == null || marks <= 0) e['marks'] = 'Enter total marks greater than 0';
  return e;
}

/// Port of `screens/admin/ExamsScreen.tsx`.
class AdminExamsScreen extends HookConsumerWidget {
  const AdminExamsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);

    final data = useAsyncData<_Data>(
      () async {
        // All batches, not just active ones: an exam on a deactivated batch used to render "Unknown batch"
        // and open with an empty Batch select while still submitting the hidden id. New exams are still
        // restricted to active batches (see _ExamSheet).
        // Only the rendered columns; exams page past PostgREST's 1000-row cap (ascending, so the newest were the ones dropped).
        final results = await Future.wait([
          supabase.from('batches').select('id, name, subject, is_active').order('name'),
          selectAll((f, t) => supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time, total_marks').order('exam_date', ascending: true).order('id').range(f, t)),
        ]);
        return _Data(batches: results[0].map(Batch.fromJson).toList(), exams: results[1].map(Exam.fromJson).toList());
      },
      cacheKey: 'admin-exams',
      decode: _Data.fromJson,
      encode: (v) => v.toJson(),
    );
    final d = data.data;
    final batches = d?.batches ?? const <Batch>[];
    final batchMap = useMemoized(() => {for (final b in batches) b.id: b}, [d]);

    final filter = useState('all');
    final when = useState(ExamWhen.upcoming);
    final today = getTodayIST();
    final groups = useMemoized(() {
      final list = (d?.exams ?? const <Exam>[]).where((e) => filter.value == 'all' || e.category == filter.value);
      final map = <String, List<Exam>>{};
      for (final e in list) {
        map.putIfAbsent(e.examDate, () => []).add(e);
      }
      for (final l in map.values) {
        l.sort((a, b) => examHhmm(a.startTime).compareTo(examHhmm(b.startTime)));
      }
      return [for (final k in orderExamDates(map.keys, today, when.value)) MapEntry(k, map[k]!)];
    }, [d, filter.value, when.value, today]);
    final groupRows = useWindowed(groups, pageSize: 15);

    Future<void> openSheet(Exam? editing) async {
      final saved = await showAppSheet<bool>(
        context,
        title: editing != null ? 'Edit Exam' : 'Add New Exam',
        scroll: false,
        builder: (_) => _ExamSheet(batches: batches, editing: editing),
      );
      // Refetch on every close: a swipe-down while the save was in flight must not hide the new exam.
      if (saved == true || context.mounted) await data.refetch();
    }

    Future<void> remove(String id) async {
      final ok = await confirm(context, 'Are you sure you want to delete this exam? This will also delete all associated marks.', confirmLabel: 'Delete', destructive: true);
      if (!ok) return;
      try {
        await supabase.from('exams').delete().eq('id', id);
      } catch (e) {
        toast.error('Failed to delete exam', errorMessage(e, 'Unknown error'));
        return;
      }
      toast.success('Exam deleted', 'Its marks were removed too');
      await data.refetch();
    }

    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final green = isDark ? Palette.emerald[400]! : Palette.green[600]!;
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);
    final wide = useLayout().isWide;
    // Width >= 900: date cards two per row.
    List<Widget> pairUp(List<Widget> cards) => !wide
        ? cards
        : [
            for (var i = 0; i < cards.length; i += 2)
              Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.md, children: [Expanded(child: cards[i]), Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink())]),
          ];

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Exam Timetable'),
      body: AppScreen(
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
                      AppText('Exam Timetable', variant: TextVariant.title),
                      AppText('Manage exam schedules for all batches', variant: TextVariant.caption, tone: TextTone.muted),
                    ],
                  ),
                ),
                AppButton(
                  title: 'Add Exam',
                  size: ButtonSize.sm,
                  onPressed: () => openSheet(null),
                  icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
                ),
              ],
            ),
            Segmented<ExamWhen>(
              value: when.value,
              onChanged: (v) => when.value = v,
              options: const [
                SegmentOption(value: ExamWhen.upcoming, label: 'Upcoming'),
                SegmentOption(value: ExamWhen.past, label: 'Past'),
                SegmentOption(value: ExamWhen.all, label: 'All'),
              ],
            ),
            Segmented<String>(
              scrollable: true,
              value: filter.value,
              onChanged: (v) => filter.value = v,
              options: const [
                SegmentOption(value: 'all', label: 'All Exams'),
                SegmentOption(value: 'tuition', label: 'Tuition Exams'),
                SegmentOption(value: 'school', label: 'School Exams'),
              ],
            ),
            if (data.loading && d == null)
              const SkeletonList(count: 3)
            else if (data.error != null && d == null)
              ErrorState(error: data.error, onRetry: data.refetch)
            else if (groups.isEmpty)
              EmptyState(
                title: when.value == ExamWhen.past ? 'No past exams' : when.value == ExamWhen.upcoming ? 'No upcoming exams' : 'No exams scheduled',
                description: when.value == ExamWhen.upcoming && (d?.exams.isNotEmpty ?? false) ? 'Every exam on record is in the past. Switch to Past to see them.' : null,
                icon: Icon(LucideIcons.calendar, size: 26, color: c.mutedForeground),
                action: () => openSheet(null),
                actionLabel: 'Schedule First Exam',
              )
            else
              ...pairUp([
              for (final group in groupRows.visible)
                RepaintBoundary(
                  key: ValueKey(group.key),
                  child: AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.only(bottom: Spacing.sm),
                        margin: const EdgeInsets.only(bottom: Spacing.xs),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: c.border, width: hairline),
                          ),
                        ),
                        child: Row(
                          spacing: Spacing.sm,
                          children: [
                            Icon(LucideIcons.calendar, size: 16, color: indigo),
                            Expanded(child: AppText(DateFormat('EEEE, MMMM d, y').format(DateTime.parse('${group.key}T12:00:00')), variant: TextVariant.subheading)),
                            if (group.key == today) const AppBadge(label: 'Today', tone: BadgeTone.warning) else if (group.key.compareTo(today) < 0) const AppBadge(label: 'Done', tone: BadgeTone.neutral),
                          ],
                        ),
                      ),
                      for (var i = 0; i < group.value.length; i++)
                        () {
                          final e = group.value[i];
                          final school = e.category == 'school';
                          return Container(
                            padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                            decoration: i < group.value.length - 1
                                ? BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(color: c.border, width: hairline),
                                    ),
                                  )
                                : null,
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: school ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.green[100]) : (isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100]),
                                    borderRadius: BorderRadius.circular(Radii.md),
                                  ),
                                  child: Center(
                                    child: school ? Icon(LucideIcons.school, size: 18, color: green) : Icon(LucideIcons.bookOpen, size: 18, color: indigo),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText(e.name, variant: TextVariant.subheading, maxLines: 2),
                                      MediaQuery.withClampedTextScaling(
                                        maxScaleFactor: kMaxFontScale,
                                        child: Text.rich(
                                          TextSpan(
                                            style: textStyleFor(TextVariant.small, c, TextTone.muted),
                                            text: '${examHhmm(e.startTime)} - ${examHhmm(e.endTime)} · ${e.totalMarks} marks · ',
                                            children: [
                                              TextSpan(
                                                text: batchMap[e.batchId]?.name ?? 'Unknown batch',
                                                style: TextStyle(color: indigo),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      if (e.description?.trim().isNotEmpty ?? false) AppText(e.description!.trim(), variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: AppBadge(label: school ? 'School' : 'Tuition', tone: school ? BadgeTone.success : BadgeTone.violet),
                                      ),
                                    ],
                                  ),
                                ),
                                AppIconButton(
                                  label: 'Edit exam',
                                  size: 40,
                                  onPressed: () => openSheet(e),
                                  icon: Icon(LucideIcons.pencil, size: 16, color: c.foreground),
                                ),
                                AppIconButton(
                                  label: 'Delete exam',
                                  size: 40,
                                  onPressed: () => remove(e.id),
                                  icon: Icon(LucideIcons.trash2, size: 16, color: Palette.red[600]),
                                ),
                              ],
                            ),
                          );
                        }(),
                    ],
                  ),
                  ),
                ),
              ]),
            ShowMore(remaining: groupRows.remaining, pageSize: groupRows.pageSize, onTap: groupRows.showMore),
          ],
        ),
      ),
    );
  }
}

/// Add / edit exam sheet body; pops `true` after a successful save.
class _ExamSheet extends HookConsumerWidget {
  final List<Batch> batches;
  final Exam? editing;
  const _ExamSheet({required this.batches, required this.editing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final e = editing;
    final name = useTextEditingController(text: e?.name ?? '');
    final description = useTextEditingController(text: e?.description ?? '');
    final errors = useState<Map<String, String>>(const {});
    final batchId = useState(e?.batchId ?? '');
    final category = useState((e?.category?.isNotEmpty == true ? e!.category! : 'tuition'));
    final examDate = useState(e?.examDate ?? getTodayIST());
    final startTime = useState(e?.startTime?.isNotEmpty == true ? examHhmm(e!.startTime) : '09:00');
    final endTime = useState(e?.endTime?.isNotEmpty == true ? examHhmm(e!.endTime) : '12:00');
    final totalMarks = useTextEditingController(text: e != null ? '${e.totalMarks}' : '100');
    final saving = useState(false);
    // Chapter tag (syllabus tracker / topic mastery). Loaded separately: the column only exists after
    // 20261006_learning.sql, and the exam list must keep working before that.
    final chapterId = useState<String?>(null);
    final chapterLoaded = useRef<String?>(null);
    useEffect(() {
      if (e == null) return null;
      supabase.from('exams').select('chapter_id').eq('id', e.id).maybeSingle().then((r) {
        if (!context.mounted) return;
        chapterLoaded.value = r?['chapter_id'] as String?;
        chapterId.value = chapterLoaded.value;
      }).catchError((_) {});
      return null;
    }, [e?.id]);
    useListenable(name);

    Future<void> submit() async {
      final v = validateExamForm(name: name.text, batchId: batchId.value, date: examDate.value, start: startTime.value, end: endTime.value, totalMarks: totalMarks.text);
      errors.value = v;
      if (v.isNotEmpty) {
        toast.error('Please fix the highlighted fields');
        return;
      }
      saving.value = true;
      final payload = {
        'name': name.text.trim(),
        'description': description.text.trim().isEmpty ? null : description.text.trim(),
        'batch_id': batchId.value,
        'exam_date': examDate.value,
        'start_time': startTime.value,
        'end_time': endTime.value,
        'total_marks': int.parse(totalMarks.text.trim()),
        'category': category.value,
      };
      try {
        final String id;
        if (e != null) {
          await supabase.from('exams').update(payload).eq('id', e.id);
          id = e.id;
        } else {
          id = (await supabase.from('exams').insert(payload).select('id').single())['id'] as String;
        }
        if (chapterId.value != chapterLoaded.value) {
          try {
            await supabase.from('exams').update({'chapter_id': chapterId.value}).eq('id', id);
          } catch (err) {
            toast.info('Exam saved without the chapter tag', isMissingSchema(err) ? 'Chapter tags need the learning database update.' : errorMessage(err));
          }
        }
      } catch (err) {
        if (context.mounted) saving.value = false;
        toast.error('Failed to save exam', errorMessage(err, 'Unknown error'));
        return;
      }
      if (context.mounted) saving.value = false;
      toast.success(e != null ? 'Exam updated' : 'Exam created', '${name.text.trim()} on ${DateFormat('d MMM y').format(DateTime.parse('${examDate.value}T12:00:00'))}');
      if (context.mounted) Navigator.of(context).pop(true);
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
                  AppInput(label: 'Exam Name', required: true, placeholder: 'e.g., Mid-Term Mathematics', controller: name, error: errors.value['name']),
                  AppInput(label: 'Description', placeholder: 'Syllabus, chapters, instructions (optional)', controller: description, multiline: true),
                  AppSelect<String>(
                    label: 'Batch',
                    required: true,
                    placeholder: 'Select batch',
                    value: batchId.value.isEmpty ? null : batchId.value,
                    onChanged: (v) {
                      if (v != batchId.value) chapterId.value = null; // chapters belong to one batch
                      batchId.value = v;
                    },
                    error: errors.value['batch'],
                    // Only active batches can be chosen; an exam already on a deactivated batch keeps it
                    // (flagged) so editing the exam does not silently resubmit an id the admin cannot see.
                    options: [
                      for (final b in batches)
                        if (b.isActive || b.id == e?.batchId) SelectOption(value: b.id, label: '${b.name} - ${b.subject}${b.isActive ? '' : ' (inactive)'}'),
                    ],
                    searchable: true,
                  ),
                  if (batchId.value.isNotEmpty)
                    ChapterPickerField(
                      key: ValueKey(batchId.value),
                      batchId: batchId.value,
                      value: chapterId.value,
                      label: 'Chapter (optional)',
                      onChanged: (v) => chapterId.value = v,
                    ),
                  AppSelect<String>(
                    label: 'Category',
                    required: true,
                    value: category.value,
                    onChanged: (v) => category.value = v,
                    options: const [
                      SelectOption(value: 'tuition', label: 'Tuition Exam'),
                      SelectOption(value: 'school', label: 'School Exam'),
                    ],
                  ),
                  DateField(label: 'Exam Date', required: true, value: examDate.value, onChanged: (v) => examDate.value = v, error: errors.value['date']),
                  Row(
                    spacing: Spacing.md,
                    children: [
                      Expanded(
                        child: DateField(label: 'Start Time', required: true, mode: DateFieldMode.time, value: startTime.value, onChanged: (v) => startTime.value = v, error: errors.value['start']),
                      ),
                      Expanded(
                        child: DateField(label: 'End Time', required: true, mode: DateFieldMode.time, value: endTime.value, onChanged: (v) => endTime.value = v, error: errors.value['end']),
                      ),
                    ],
                  ),
                  AppInput(label: 'Total Marks', required: true, keyboardType: TextInputType.number, controller: totalMarks, error: errors.value['marks']),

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
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
                ),
                Expanded(
                  child: AppButton(title: e != null ? 'Update Exam' : 'Create Exam', onPressed: submit, loading: saving.value),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
