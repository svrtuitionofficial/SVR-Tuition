import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../lib/confirm.dart';
import '../../lib/device_profile.dart';
import '../../lib/date_utils.dart';
import '../../lib/haptics.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'chapter_picker.dart' show useBatchChapters;
import 'learning_data.dart';
import 'learning_logic.dart';
import 'learning_widgets.dart';
import 'tag_tests_screen.dart';

/// One batch's syllabus: progress, behind-schedule flags, drag to reorder, tap to edit, tick to mark covered.
class BatchSyllabusScreen extends HookConsumerWidget {
  final BatchLite batch;
  /// Other batches the user can copy a syllabus from.
  final List<BatchLite> otherBatches;
  const BatchSyllabusScreen({super.key, required this.batch, this.otherBatches = const []});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final data = useBatchChapters(batch.id);
    final busy = useState<Set<String>>(const {});
    final today = todayIST();
    final list = data.data ?? const <SyllabusChapter>[];

    void setBusy(String id, bool on) => busy.value = on ? {...busy.value, id} : ({...busy.value}..remove(id));

    Future<bool> update(SyllabusChapter ch, Map<String, dynamic> patch, {String? done}) async {
      setBusy(ch.id, true);
      try {
        final row = await supabase.from('syllabus_chapters').update(patch).eq('id', ch.id).select(chapterColumns).maybeSingle();
        if (!context.mounted) return false;
        if (row == null) {
          toast.error('Could not save', 'Only tutors of this batch can edit its syllabus.');
          return false;
        }
        final next = SyllabusChapter.fromJson(row);
        data.setData((prev) => [for (final x in prev ?? const <SyllabusChapter>[]) x.id == ch.id ? next : x]);
        if (done != null) toast.success(done);
        return true;
      } catch (e) {
        if (context.mounted) toast.error('Could not save', errorMessage(e));
        return false;
      } finally {
        if (context.mounted) setBusy(ch.id, false);
      }
    }

    Future<void> toggleCovered(SyllabusChapter ch) async {
      if (ch.covered) {
        if (!await confirm(context, 'Mark "${ch.title}" as not covered?', confirmLabel: 'Not covered')) return;
        await update(ch, {'covered_at': null}, done: 'Marked not covered');
      } else {
        haptics.successPattern();
        await update(ch, {'covered_at': getTodayIST()}, done: '"${ch.title}" covered today');
      }
    }

    Future<void> reorder(int from, int to) async {
      final before = list;
      final next = [...before];
      final item = next.removeAt(from);
      next.insert(to.clamp(0, next.length), item);
      data.setData((_) => [for (var i = 0; i < next.length; i++) SyllabusChapter.fromJson({...next[i].toJson(), 'sort': i})]);
      try {
        await supabase.rpc('syllabus_reorder', params: {'p_batch_id': batch.id, 'p_ids': [for (final x in next) x.id]});
      } catch (e) {
        if (!context.mounted) return;
        data.setData((_) => before);
        toast.error('Could not reorder', errorMessage(e));
      }
    }

    Future<void> remove(SyllabusChapter ch) async {
      if (!await confirm(context, 'Delete "${ch.title}"? Exams and questions tagged with it become untagged.', destructive: true, confirmLabel: 'Delete')) return;
      try {
        final gone = await supabase.from('syllabus_chapters').delete().eq('id', ch.id).select('id');
        if (!context.mounted) return;
        if (gone.isEmpty) {
          toast.error('Could not delete', 'Only tutors of this batch can edit its syllabus.');
          return;
        }
        data.setData((prev) => [for (final x in prev ?? const <SyllabusChapter>[]) if (x.id != ch.id) x]);
        toast.success('Chapter deleted');
      } catch (e) {
        if (context.mounted) toast.error('Could not delete', errorMessage(e));
      }
    }

    Future<void> openEdit(SyllabusChapter ch) async {
      final idx = list.indexWhere((x) => x.id == ch.id);
      await showAppSheet<void>(
        context,
        title: 'Edit chapter',
        subtitle: batch.name,
        builder: (_) => _ChapterEditSheet(
          chapter: ch,
          canMoveUp: idx > 0,
          canMoveDown: idx >= 0 && idx < list.length - 1,
          onSave: (patch) => update(ch, patch, done: 'Chapter saved'),
          onDelete: () => remove(ch),
          onMove: (delta) => reorder(idx, idx + delta),
        ),
      );
    }

    Future<void> openAdd() => showAppSheet<void>(
          context,
          title: 'Add chapters',
          subtitle: batch.name,
          builder: (_) => _AddChaptersSheet(
            batch: batch,
            otherBatches: [for (final b in otherBatches) if (b.id != batch.id) b],
            nextSort: list.isEmpty ? 0 : list.map((x) => x.sort).reduce((a, b) => a > b ? a : b) + 1,
            onAdded: (n) async {
              toast.success('$n chapter${n == 1 ? '' : 's'} added');
              await data.refetch();
            },
          ),
        );

    Future<void> openTagging() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TagTestsScreen(batch: batch)));

    final Widget body;
    if (data.error != null && data.data == null) {
      body = Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: isMissingSchema(data.error)
            ? SetupNeededState(migration: kLearningMigration, feature: 'Syllabus Tracker', onRetry: data.refetch)
            : ErrorState(error: data.error, onRetry: data.refetch),
      );
    } else if (data.data == null) {
      body = const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 5));
    } else {
      body = RefreshIndicator(
        onRefresh: data.refetch,
        child: BatchSyllabusView(
          chapters: list,
          today: today,
          busy: busy.value,
          onToggle: toggleCovered,
          onEdit: openEdit,
          onReorder: reorder,
          onAdd: openAdd,
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, batch.name, actions: [
        AppIconButton(label: 'Tag tests with chapters', onPressed: openTagging, icon: Icon(LucideIcons.tags, size: 20, color: c.foreground)),
        AppIconButton(label: 'Add chapters', onPressed: openAdd, icon: Icon(LucideIcons.plus, size: 22, color: c.foreground)),
      ]),
      body: body,
    );
  }
}

class BatchSyllabusView extends ConsumerWidget {
  final List<SyllabusChapter> chapters;
  final DateTime today;
  final Set<String> busy;
  final ValueChanged<SyllabusChapter> onToggle;
  final ValueChanged<SyllabusChapter> onEdit;
  final void Function(int from, int to) onReorder;
  final VoidCallback onAdd;
  const BatchSyllabusView({super.key, required this.chapters, required this.today, this.busy = const {}, required this.onToggle, required this.onEdit, required this.onReorder, required this.onAdd});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final cacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));
    final s = summarizeSyllabus(chapters, today);
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    final header = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          SyllabusCoverageCard(
            title: 'Coverage',
            subtitle: s.total == 0 ? null : 'Expected by today: ${s.expectedByToday} of ${s.total}',
            summary: s,
          ),
          if (chapters.isNotEmpty)
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.gripVertical, size: 14, color: c.mutedForeground),
                const Expanded(child: AppText('Drag to reorder · tap the circle to mark covered · tap a chapter to plan dates', variant: TextVariant.small, tone: TextTone.muted)),
              ],
            ),
        ],
      ),
    );

    if (chapters.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: [
          header,
          EmptyState(
            title: 'No syllabus yet',
            description: 'Paste the chapter list (one per line) or copy it from another batch.',
            icon: Icon(LucideIcons.listTodo, size: 26, color: c.mutedForeground),
            action: onAdd,
            actionLabel: 'Add chapters',
          ),
        ],
      );
    }

    return ReorderableListView.builder(
      padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + safeBottom),
      header: header,
      buildDefaultDragHandles: false,
      scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
      itemCount: chapters.length,
      onReorderItem: onReorder,
      itemBuilder: (context, i) {
        final ch = chapters[i];
        return _ChapterRow(key: ValueKey(ch.id), index: i, chapter: ch, today: today, busy: busy.contains(ch.id), onToggle: () => onToggle(ch), onTap: () => onEdit(ch));
      },
    );
  }
}

class _ChapterRow extends ConsumerWidget {
  final int index;
  final SyllabusChapter chapter;
  final DateTime today;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onTap;
  const _ChapterRow({super.key, required this.index, required this.chapter, required this.today, required this.busy, required this.onToggle, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ch = chapter;
    final planned = ch.plannedStart != null || ch.plannedEnd != null
        ? '${shortDate(ch.plannedStart)}${ch.plannedStart != null && ch.plannedEnd != null ? ' – ' : ''}${shortDate(ch.plannedEnd)}'
        : null;
    final done = ch.covered;
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: RepaintBoundary(
        child: Material(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.lg),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.lg),
            onTap: onTap,
            child: Container(
              decoration: BoxDecoration(border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg)),
              padding: const EdgeInsets.fromLTRB(Spacing.xs, Spacing.sm, Spacing.xs, Spacing.sm),
              child: Row(
                spacing: Spacing.xs,
                children: [
                  Semantics(
                    button: true,
                    checked: done,
                    label: done ? 'Covered. Mark not covered' : 'Mark covered',
                    child: InkResponse(
                      onTap: busy ? null : onToggle,
                      radius: 24,
                      child: SizedBox(
                        width: kTouchTarget,
                        height: kTouchTarget,
                        child: Center(
                          child: busy
                              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.primary))
                              : Icon(done ? LucideIcons.circleCheck : LucideIcons.circle, size: 24, color: done ? Palette.emerald[600] : c.mutedForeground),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        AppText(
                          '${ch.chapterNo ?? index + 1}. ${ch.title}',
                          variant: TextVariant.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: done ? TextStyle(decoration: TextDecoration.lineThrough, decorationColor: c.mutedForeground) : null,
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            chapterBadge(ch, today),
                            if (planned != null) AppText(planned, variant: TextVariant.small, tone: TextTone.muted),
                            if (ch.subject?.isNotEmpty == true) AppText(ch.subject!, variant: TextVariant.small, tone: TextTone.muted),
                          ],
                        ),
                      ],
                    ),
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: Semantics(
                      label: 'Drag to reorder',
                      child: SizedBox(width: 40, height: kTouchTarget, child: Icon(LucideIcons.gripVertical, size: 18, color: c.mutedForeground)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChapterEditSheet extends HookConsumerWidget {
  final SyllabusChapter chapter;
  final bool canMoveUp;
  final bool canMoveDown;
  final Future<bool> Function(Map<String, dynamic> patch) onSave;
  final Future<void> Function() onDelete;
  final Future<void> Function(int delta) onMove;
  const _ChapterEditSheet({required this.chapter, required this.canMoveUp, required this.canMoveDown, required this.onSave, required this.onDelete, required this.onMove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final ch = chapter;
    final title = useState(ch.title);
    final subject = useState(ch.subject ?? '');
    final no = useState(ch.chapterNo?.toString() ?? '');
    final start = useState(ch.plannedStart);
    final end = useState(ch.plannedEnd);
    final covered = useState(ch.coveredAt);
    final notes = useState(ch.notes ?? '');
    final saving = useState(false);

    Future<void> save() async {
      final t = title.value.trim();
      if (t.isEmpty) {
        toast.error('Enter a chapter title');
        return;
      }
      final n = no.value.trim().isEmpty ? null : int.tryParse(no.value.trim());
      if (no.value.trim().isNotEmpty && (n == null || n < 0 || n > 9999)) {
        toast.error('Chapter number must be 0–9999');
        return;
      }
      final s = parseDay(start.value), e = parseDay(end.value);
      if (s != null && e != null && e.isBefore(s)) {
        toast.error('Planned end is before the start');
        return;
      }
      saving.value = true;
      final ok = await onSave({
        'title': t.length > 200 ? t.substring(0, 200) : t,
        'subject': subject.value.trim().isEmpty ? null : subject.value.trim(),
        'chapter_no': n,
        'planned_start': start.value,
        'planned_end': end.value,
        'covered_at': covered.value,
        'notes': notes.value.trim().isEmpty ? null : notes.value.trim(),
      });
      if (!context.mounted) return;
      saving.value = false;
      if (ok) Navigator.of(context).pop();
    }

    Widget clearable(Widget field, String? value, VoidCallback onClear) => Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: Spacing.xs,
          children: [
            Expanded(child: field),
            if (value != null) AppIconButton(label: 'Clear date', size: 44, onPressed: onClear, icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Title', value: title.value, onChanged: (v) => title.value = v, required: true, maxLength: 200),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [
            Expanded(flex: 2, child: AppInput(label: 'Subject', value: subject.value, onChanged: (v) => subject.value = v)),
            Expanded(child: AppInput(label: 'Ch no.', value: no.value, onChanged: (v) => no.value = v, keyboardType: TextInputType.number)),
          ],
        ),
        clearable(DateField(label: 'Planned start', value: start.value, onChanged: (v) => start.value = v), start.value, () => start.value = null),
        clearable(DateField(label: 'Planned end', value: end.value, onChanged: (v) => end.value = v), end.value, () => end.value = null),
        clearable(DateField(label: 'Covered on', placeholder: 'Not covered yet', value: covered.value, onChanged: (v) => covered.value = v), covered.value, () => covered.value = null),
        AppInput(label: 'Notes', value: notes.value, onChanged: (v) => notes.value = v, multiline: true, maxLength: 2000),
        AppButton(title: saving.value ? 'Saving…' : 'Save', onPressed: saving.value ? null : save, loading: saving.value, fullWidth: true),
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppButton(
                title: 'Up',
                variant: ButtonVariant.outline,
                disabled: !canMoveUp || saving.value,
                icon: Icon(LucideIcons.arrowUp, size: 16, color: c.foreground),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await onMove(-1);
                },
              ),
            ),
            Expanded(
              child: AppButton(
                title: 'Down',
                variant: ButtonVariant.outline,
                disabled: !canMoveDown || saving.value,
                icon: Icon(LucideIcons.arrowDown, size: 16, color: c.foreground),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await onMove(1);
                },
              ),
            ),
            Expanded(
              child: AppButton(
                title: 'Delete',
                variant: ButtonVariant.destructive,
                disabled: saving.value,
                icon: const Icon(LucideIcons.trash2, size: 16, color: Palette.white),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await onDelete();
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

enum _AddMode { paste, copy }

class _AddChaptersSheet extends HookConsumerWidget {
  final BatchLite batch;
  final List<BatchLite> otherBatches;
  final int nextSort;
  final Future<void> Function(int count) onAdded;
  const _AddChaptersSheet({required this.batch, required this.otherBatches, required this.nextSort, required this.onAdded});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final mode = useState(_AddMode.paste);
    final text = useState('');
    final subject = useState(batch.subject);
    final plan = useState(false);
    final planStart = useState<String?>(getTodayIST());
    final days = useState('7');
    final source = useState<String?>(otherBatches.firstOrNull?.id);
    final copyDates = useState(false);
    final saving = useState(false);

    final parsed = useMemoized(() => parseChapterLines(text.value), [text.value]);
    final sourceChapters = useMemoized<Future<List<SyllabusChapter>>?>(() => source.value == null ? null : fetchChapters(source.value!), [source.value]);
    final sourceSnap = useFuture(sourceChapters);

    Future<void> insert(List<Map<String, dynamic>> rows) async {
      if (rows.isEmpty) return;
      saving.value = true;
      try {
        await supabase.from('syllabus_chapters').insert(rows);
        if (!context.mounted) return;
        Navigator.of(context).pop();
        await onAdded(rows.length);
      } catch (e) {
        if (context.mounted) toast.error('Could not add chapters', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Future<void> addPasted() async {
      if (parsed.isEmpty) {
        toast.error('Paste at least one chapter title');
        return;
      }
      final d = int.tryParse(days.value.trim());
      final startDay = parseDay(planStart.value);
      if (plan.value && (d == null || d < 1 || d > 365 || startDay == null)) {
        toast.error('Pick a start date and 1–365 days per chapter');
        return;
      }
      final windows = plan.value ? planWindows(parsed.length, startDay!, d!) : null;
      final subj = subject.value.trim();
      await insert([
        for (var i = 0; i < parsed.length; i++)
          {
            'batch_id': batch.id,
            'title': parsed[i].title,
            'chapter_no': parsed[i].no,
            'subject': subj.isEmpty ? null : subj,
            'planned_start': windows?[i].start,
            'planned_end': windows?[i].end,
            'sort': nextSort + i,
          },
      ]);
    }

    Future<void> copy() async {
      final src = sourceSnap.data ?? const <SyllabusChapter>[];
      if (src.isEmpty) {
        toast.error('That batch has no chapters to copy');
        return;
      }
      await insert([
        for (var i = 0; i < src.length; i++)
          {
            'batch_id': batch.id,
            'title': src[i].title,
            'chapter_no': src[i].chapterNo,
            'subject': src[i].subject,
            'notes': src[i].notes,
            'planned_start': copyDates.value ? src[i].plannedStart : null,
            'planned_end': copyDates.value ? src[i].plannedEnd : null,
            'sort': nextSort + i,
          },
      ]);
    }

    Widget toggleRow(String label, bool value, ValueChanged<bool> onChanged) => Row(
          spacing: Spacing.sm,
          children: [
            Expanded(child: AppText(label, variant: TextVariant.label)),
            Switch(value: value, onChanged: saving.value ? null : onChanged, activeThumbColor: c.primary),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (otherBatches.isNotEmpty)
          Segmented<_AddMode>(
            value: mode.value,
            onChanged: (v) => mode.value = v,
            options: const [SegmentOption(value: _AddMode.paste, label: 'Paste list'), SegmentOption(value: _AddMode.copy, label: 'Copy batch')],
          ),
        if (mode.value == _AddMode.paste) ...[
          AppInput(
            label: 'Chapters (one per line)',
            placeholder: '1. Kinematics\n2. Laws of Motion\n3. Work, Energy & Power',
            value: text.value,
            onChanged: (v) => text.value = v,
            multiline: true,
            minLines: 6,
          ),
          AppInput(label: 'Subject (optional)', value: subject.value, onChanged: (v) => subject.value = v),
          toggleRow('Plan dates automatically', plan.value, (v) => plan.value = v),
          if (plan.value)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Expanded(flex: 3, child: DateField(label: 'First chapter starts', value: planStart.value, onChanged: (v) => planStart.value = v)),
                Expanded(flex: 2, child: AppInput(label: 'Days each', value: days.value, onChanged: (v) => days.value = v, keyboardType: TextInputType.number)),
              ],
            ),
          AppButton(
            title: parsed.isEmpty ? 'Add chapters' : 'Add ${parsed.length} chapter${parsed.length == 1 ? '' : 's'}',
            onPressed: saving.value || parsed.isEmpty ? null : addPasted,
            loading: saving.value,
            fullWidth: true,
            icon: const Icon(LucideIcons.clipboardPaste, size: 16, color: Palette.white),
          ),
        ] else ...[
          AppSelect<String>(
            label: 'Copy from',
            value: source.value,
            options: [for (final b in otherBatches) SelectOption(value: b.id, label: b.label)],
            onChanged: (v) => source.value = v,
            searchable: otherBatches.length > 8,
          ),
          if (sourceSnap.connectionState == ConnectionState.waiting)
            const SkeletonList(count: 1, lines: 1)
          else if (sourceSnap.hasError)
            AppText(errorMessage(sourceSnap.error!), variant: TextVariant.small, tone: TextTone.destructive)
          else
            () {
              final chapters = sourceSnap.data ?? const [];
              return AppText(
                chapters.isEmpty
                    ? 'No chapters in that batch yet.'
                    : '${chapters.length} chapters: ${chapters.take(4).map((x) => x.title).join(', ')}${chapters.length > 4 ? '…' : ''}',
                variant: TextVariant.small,
                tone: TextTone.muted,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              );
            }(),
          toggleRow('Also copy planned dates', copyDates.value, (v) => copyDates.value = v),
          AppButton(
            title: 'Copy ${(sourceSnap.data ?? const []).length} chapters',
            onPressed: saving.value || (sourceSnap.data ?? const []).isEmpty ? null : copy,
            loading: saving.value,
            fullWidth: true,
            icon: const Icon(LucideIcons.copy, size: 16, color: Palette.white),
          ),
        ],
      ],
    );
  }
}
