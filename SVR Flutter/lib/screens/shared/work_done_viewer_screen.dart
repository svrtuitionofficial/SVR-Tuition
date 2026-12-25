import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart' show getTodayIST, monthNames;
import '../../lib/work_done.dart';
import '../../models/work_done_entry.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../parent/components/student_selector.dart';
import '../parent/hooks/use_linked_students.dart';

enum _ViewerMode { list, calendar }

class WorkDoneViewerScreen extends HookConsumerWidget {
  final bool isParent;
  const WorkDoneViewerScreen({super.key, this.isParent = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Work Done Log'),
      body: isParent ? const _ParentWorkDoneBody() : const _WorkDoneFeedBody(studentId: null),
    );
  }
}

class _ParentWorkDoneBody extends HookConsumerWidget {
  const _ParentWorkDoneBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final family = useLinkedStudents(ref);
    if (family.loading && family.students.isEmpty) {
      return const AppScreen(child: SkeletonList(count: 3));
    }
    if (family.error != null && family.students.isEmpty) {
      return AppScreen(child: ErrorState(error: family.error, onRetry: family.refetch));
    }
    if (family.selectedId == null) {
      return const AppScreen(
        child: EmptyState(
          title: 'No linked students',
          description: 'Link a student account to view their shared class log.',
        ),
      );
    }
    return _WorkDoneFeedBody(
      studentId: family.selectedId,
      header: StudentSelector(
        students: family.students,
        value: family.selectedId,
        onChange: family.select,
      ),
    );
  }
}

class _WorkDoneFeedBody extends HookConsumerWidget {
  final String? studentId;
  final Widget? header;
  const _WorkDoneFeedBody({required this.studentId, this.header});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final todayIso = useMemoized(getTodayIST);
    final monthCursor = useState(DateTime(int.parse(todayIso.substring(0, 4)), int.parse(todayIso.substring(5, 7))));
    final mode = useState(_ViewerMode.list);

    final year = monthCursor.value.year;
    final month = monthCursor.value.month;
    final mm = month.toString().padLeft(2, '0');
    final totalDays = DateTime.utc(year, month + 1, 0).day;
    final monthStart = '$year-$mm-01';
    final monthEnd = '$year-$mm-${totalDays.toString().padLeft(2, '0')}';

    final q = useAsyncData<List<SharedWorkDoneEntry>>(
      () async {
        final raw = await supabase.rpc('get_shared_work_done', params: {
          'p_month_start': monthStart,
          'p_month_end': monthEnd,
          'p_student_id': studentId,
        });
        return (raw as List? ?? const [])
            .whereType<Map>()
            .map((m) => SharedWorkDoneEntry.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      },
      cacheKey: 'work-done-shared:${studentId ?? 'self'}:$year-$mm',
      keys: [studentId ?? 'self', year, month],
      encode: (list) => [for (final e in list) e.toJson()],
      decode: (j) => (j as List).whereType<Map>().map((m) => SharedWorkDoneEntry.fromJson(Map<String, dynamic>.from(m))).toList(),
    );

    final entries = q.data ?? const <SharedWorkDoneEntry>[];
    final byDate = useMemoized(() {
      final map = <String, List<SharedWorkDoneEntry>>{};
      for (final e in entries) {
        (map[e.entryDate] ??= []).add(e);
      }
      return map;
    }, [entries]);
    final dates = useMemoized(() => byDate.keys.toList()..sort((a, b) => b.compareTo(a)), [byDate]);
    final firstOffset = DateTime.utc(year, month, 1).weekday % 7;

    return AppScreen(
      onRefresh: q.refresh,
      refreshing: q.refreshing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          ?header,
          AppCard(
            child: Column(
              spacing: Spacing.sm,
              children: [
                Row(
                  children: [
                    AppIconButton(
                      label: 'Previous month',
                      onPressed: () => monthCursor.value = DateTime(year, month - 1),
                      icon: Icon(LucideIcons.chevronLeft, size: 18, color: c.foreground),
                    ),
                    Expanded(child: Center(child: AppText('${monthNames[month - 1]} $year', variant: TextVariant.heading))),
                    AppIconButton(
                      label: 'Next month',
                      onPressed: () => monthCursor.value = DateTime(year, month + 1),
                      icon: Icon(LucideIcons.chevronRight, size: 18, color: c.foreground),
                    ),
                  ],
                ),
                Segmented<_ViewerMode>(
                  value: mode.value,
                  onChanged: (v) => mode.value = v,
                  options: const [
                    SegmentOption(value: _ViewerMode.list, label: 'List'),
                    SegmentOption(value: _ViewerMode.calendar, label: 'Calendar'),
                  ],
                ),
              ],
            ),
          ),
          if (q.loading && q.data == null)
            const SkeletonList(count: 3)
          else if (q.error != null && q.data == null)
            ErrorState(error: q.error, onRetry: q.refetch)
          else if (entries.isEmpty)
            EmptyState(
              title: 'No updates shared for ${monthNames[month - 1]}',
              description: 'Shared class work and portions appear here when your tutor enables them.',
              icon: Icon(LucideIcons.bookOpen, size: 26, color: c.mutedForeground),
            )
          else if (mode.value == _ViewerMode.calendar)
            AppCard(
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: firstOffset + totalDays,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                  childAspectRatio: 0.82,
                ),
                itemBuilder: (_, index) {
                  if (index < firstOffset) return const SizedBox.shrink();
                  final day = index - firstOffset + 1;
                  final dateStr = '$year-$mm-${day.toString().padLeft(2, '0')}';
                  final items = byDate[dateStr] ?? const [];
                  final isToday = dateStr == todayIso;
                  return RepaintBoundary(
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: isToday ? (isDark ? const Color.fromRGBO(79, 70, 229, 0.22) : Palette.indigo[50]) : c.card,
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(color: isToday ? Palette.indigo[500]! : c.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          AppText('$day', variant: TextVariant.small, color: isToday ? Palette.indigo[600] : c.foreground),
                          if (items.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                              decoration: BoxDecoration(color: Palette.indigo[100], borderRadius: BorderRadius.circular(4)),
                              child: AppText(
                                items.first.subject ?? items.first.topic ?? 'Class',
                                variant: TextVariant.small,
                                maxLines: 1,
                                color: Palette.indigo[800],
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              addAutomaticKeepAlives: false,
              itemCount: dates.length,
              itemBuilder: (_, idx) {
                final dateStr = dates[idx];
                final items = byDate[dateStr] ?? const [];
                return Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.xs,
                    children: [
                      AppText(dateStr, variant: TextVariant.label, tone: TextTone.muted),
                      for (final e in items) _SharedEntryCard(entry: e),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _SharedEntryCard extends StatelessWidget {
  final SharedWorkDoneEntry entry;
  const _SharedEntryCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final time = formatWorkDoneTimeRange(entry.startTime, entry.endTime);
    return RepaintBoundary(
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Wrap(
              spacing: Spacing.xs,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if ((entry.subject ?? '').isNotEmpty) AppText(entry.subject!, variant: TextVariant.heading),
                if (time.isNotEmpty) AppBadge(label: time, tone: BadgeTone.neutral),
                AppBadge(
                  label: entry.scopeType == 'student' ? 'Personal' : (entry.batchName ?? 'Class'),
                  tone: BadgeTone.indigo,
                ),
              ],
            ),
            if ((entry.topic ?? '').isNotEmpty) AppText(entry.topic!, variant: TextVariant.label, tone: TextTone.primary),
            if ((entry.portionsCompleted ?? '').isNotEmpty) AppText(entry.portionsCompleted!, variant: TextVariant.body),
            if ((entry.pagesCompleted ?? '').isNotEmpty || (entry.tutorName ?? '').isNotEmpty)
              Wrap(
                spacing: Spacing.md,
                children: [
                  if ((entry.pagesCompleted ?? '').isNotEmpty) AppText('Pages: ${entry.pagesCompleted}', variant: TextVariant.small, tone: TextTone.muted),
                  if ((entry.tutorName ?? '').isNotEmpty) AppText('Tutor: ${entry.tutorName}', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            if ((entry.notes ?? '').isNotEmpty) AppText(entry.notes!, variant: TextVariant.caption, tone: TextTone.muted),
          ],
        ),
      ),
    );
  }
}
