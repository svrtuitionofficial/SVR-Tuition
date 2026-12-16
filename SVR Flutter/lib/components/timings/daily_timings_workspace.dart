import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getEndOfMonthIST, getStartOfMonthIST, getTodayIST, monthNames;
import '../../lib/monitoring.dart';
import '../../models/timings.dart';
import '../../models/tuition_timing.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'timing_entry_dialog.dart';

const _weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const _center = '__center__';

enum _ViewMode { calendar, list }

/// Dashed 1px border box (RN `borderStyle: 'dashed'`). Shared by the timings grid, attendance and materials screens.
class DashedBox extends StatelessWidget {
  final Widget child;
  final Color color;
  final double radius;
  final double strokeWidth;
  final EdgeInsets padding;
  final Color? background;
  const DashedBox({super.key, required this.child, required this.color, this.radius = Radii.lg, this.strokeWidth = 1, this.padding = EdgeInsets.zero, this.background});

  @override
  // Own layer: the dash path (computeMetrics) is only re-run when this box itself changes.
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: _DashedPainter(color, radius, strokeWidth),
          child: Container(
            padding: padding,
            decoration: background == null ? null : BoxDecoration(color: background, borderRadius: BorderRadius.circular(radius)),
            child: child,
          ),
        ),
      );
}

class _DashedPainter extends CustomPainter {
  final Color color;
  final double radius, strokeWidth;
  const _DashedPainter(this.color, this.radius, this.strokeWidth);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(strokeWidth / 2));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 5), paint);
        d += 9;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedPainter old) => old.color != color || old.radius != radius || old.strokeWidth != strokeWidth;
}

/// Port of `src/components/timings/DailyTimingsWorkspace.tsx` (admin + tutor Tuition Timings screens).
class DailyTimingsWorkspace extends HookConsumerWidget {
  final List<BatchOption> batches;
  final String createdBy;
  final String? initialBatchId;
  /// Tutors: start on their own batch and warn before writing the centre-wide schedule, which is the
  /// admin's. Admin passes false and keeps landing on Center-Wide.
  final bool preferBatchScope;
  const DailyTimingsWorkspace({super.key, required this.batches, required this.createdBy, this.initialBatchId, this.preferBatchScope = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final currentDate = useState(DateTime.now());
    final selectedBatchId = useState<String?>(initialBatchId);
    final viewMode = useState(_ViewMode.calendar);
    // Set once the user deliberately picks Center-Wide, so the default below does not snap back.
    final centerChosen = useRef(false);
    final timings = useState<List<TuitionTiming>>(const []);
    final loading = useState(true);

    final selectedYear = currentDate.value.year;
    final selectedMonth = currentDate.value.month; // 1-based
    final monthStartIso = useMemoized(() => getStartOfMonthIST(DateTime(selectedYear, selectedMonth, 1)), [selectedYear, selectedMonth]);
    final monthEndIso = useMemoized(() => getEndOfMonthIST(DateTime(selectedYear, selectedMonth, 1)), [selectedYear, selectedMonth]);
    final batch = selectedBatchId.value;

    // Flicking months fires overlapping fetches: only the latest one may write the grid.
    final runId = useRef(0);
    final fetchMonthlyTimings = useCallback(() async {
      final run = ++runId.value;
      loading.value = true;
      try {
        final base = supabase.from('tuition_timings').select().gte('date', monthStartIso).lte('date', monthEndIso);
        final query = batch != null ? base.eq('batch_id', batch) : base.isFilter('batch_id', null);
        final data = await query.order('date', ascending: true);
        if (!context.mounted || run != runId.value) return;
        timings.value = data.map(TuitionTiming.fromJson).toList();
      } catch (err, st) {
        captureException(err, stack: st);
        if (!context.mounted || run != runId.value) return;
        timings.value = const [];
      } finally {
        if (context.mounted && run == runId.value) loading.value = false;
      }
    }, [monthStartIso, monthEndIso, batch]);

    useEffect(() {
      if (preferBatchScope && !centerChosen.value && selectedBatchId.value == null && batches.isNotEmpty) selectedBatchId.value = batches.first.id;
      return null;
    }, [batches, preferBatchScope]);

    useEffect(() {
      fetchMonthlyTimings();
      return null;
    }, [fetchMonthlyTimings]);

    final timingsMap = useMemoized(() => {for (final t in timings.value) t.date: t}, [timings.value]);

    List<({String dateStr, int dayOfWeek})> monthDates([bool Function(int dayOfWeek)? filter]) {
      final totalDays = DateTime(selectedYear, selectedMonth + 1, 0).day;
      final out = <({String dateStr, int dayOfWeek})>[];
      for (var day = 1; day <= totalDays; day++) {
        final dayOfWeek = DateTime(selectedYear, selectedMonth, day).weekday % 7; // JS getDay(): Sunday = 0
        if (filter != null && !filter(dayOfWeek)) continue;
        out.add((dateStr: '$selectedYear-${selectedMonth.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}', dayOfWeek: dayOfWeek));
      }
      return out;
    }

    final calendarDays = useMemoized(() {
      final todayIso = getTodayIST();
      final dates = monthDates();
      return [
        for (var i = 0; i < dates.length; i++)
          DayTimingData(
            date: dates[i].dateStr,
            dayNumber: i + 1,
            dayName: _weekdays[dates[i].dayOfWeek],
            isToday: dates[i].dateStr == todayIso,
            isPast: dates[i].dateStr.compareTo(todayIso) < 0,
            isWeekend: dates[i].dayOfWeek == 0 || dates[i].dayOfWeek == 6,
            timing: timingsMap[dates[i].dateStr],
          ),
      ];
    }, [selectedYear, selectedMonth, timingsMap]);

    final firstDayWeekdayOffset = DateTime(selectedYear, selectedMonth, 1).weekday % 7;

    final stats = useMemoized(() {
      var morningCount = 0, eveningCount = 0, holidayCount = 0;
      for (final day in calendarDays) {
        final t = day.timing;
        if (t == null) continue;
        if (t.isHoliday) {
          holidayCount++;
        } else {
          if (t.morningActive && (t.morningStartTime ?? '').isNotEmpty) morningCount++;
          if (t.eveningActive && (t.eveningStartTime ?? '').isNotEmpty) eveningCount++;
        }
      }
      return (morningCount: morningCount, eveningCount: eveningCount, holidayCount: holidayCount, totalDays: calendarDays.length);
    }, [calendarDays]);

    /// Split rows into upsert-by-id (existing) and insert (new) for the given batch scope.
    Future<void> persistRows(List<Map<String, dynamic>> rows, String? batchId) async {
      final base = supabase.from('tuition_timings').select('id, date').inFilter('date', rows.map((r) => r['date'] as String).toList());
      final existingRecords = await (batchId != null ? base.eq('batch_id', batchId) : base.isFilter('batch_id', null));
      final existingMap = {for (final r in existingRecords) r['date'] as String: r['id'] as String};
      final updates = <Map<String, dynamic>>[];
      final inserts = <Map<String, dynamic>>[];
      for (final row in rows) {
        final existingId = existingMap[row['date']];
        if (existingId != null) {
          updates.add({...row, 'id': existingId});
        } else {
          inserts.add(row);
        }
      }
      if (updates.isNotEmpty) await supabase.from('tuition_timings').upsert(updates, onConflict: 'id');
      if (inserts.isNotEmpty) await supabase.from('tuition_timings').insert(inserts);
    }

    Future<void> handleSaveTiming(TimingPayload payload, BulkOption bulkOption, String activeDialogDate) async {
      final datesToUpdate = bulkOption == BulkOption.single
          ? [(payload['date'] as String?) ?? activeDialogDate]
          : monthDates((d) => bulkOption == BulkOption.weekdays ? d >= 1 && d <= 5 : bulkOption == BulkOption.saturdays ? d == 6 : true).map((x) => x.dateStr).toList();
      final rows = [
        for (final d in datesToUpdate) {...payload, 'date': d, 'created_by': createdBy, 'updated_by': createdBy, 'updated_at': DateTime.now().toUtc().toIso8601String()},
      ];
      final savedScope = payload['batch_id'] as String?;
      await persistRows(rows, savedScope);
      toast.success(bulkOption == BulkOption.single ? 'Saved tuition timings for ${payload['date']}' : 'Applied tuition timings to ${datesToUpdate.length} days in ${monthNames[selectedMonth - 1]}');
      // The dialog can save under a different scope than the calendar is showing. Follow it, or the day
      // still reads "+ Set time" and "Remove Entry" would delete the other scope's row.
      if (savedScope != selectedBatchId.value) {
        centerChosen.value = savedScope == null;
        selectedBatchId.value = savedScope; // the scope change refetches
        return;
      }
      await fetchMonthlyTimings();
    }

    Future<void> handleDeleteTiming(String id) async {
      await supabase.from('tuition_timings').delete().eq('id', id);
      toast.success('Removed tuition timings for date');
      await fetchMonthlyTimings();
    }

    void handleOpenDayModal(String dateStr, [TuitionTiming? existing]) {
      showTimingEntryDialog(
        context,
        date: dateStr,
        batches: batches,
        selectedBatchId: selectedBatchId.value,
        existingTiming: existing ?? timingsMap[dateStr],
        onSave: (payload, bulk) => handleSaveTiming(payload, bulk, dateStr),
        onDelete: handleDeleteTiming,
        allowCenterWide: !preferBatchScope,
      );
    }

    Future<void> handleApplyDefaultMonthTimings() async {
      final centerWide = selectedBatchId.value == null;
      const centerWideWarning = '\n\nThis writes the CENTRE-WIDE schedule every batch falls back to, not just your batch. Pick your batch above first if you only meant your own.';
      final scopeWarning = centerWide && preferBatchScope ? centerWideWarning : '';
      final ok = await confirm(
        context,
        'Apply standard SVR tuition timings (Morning 06:00-08:00, Evening 17:30-20:30, Sunday Holidays) to all of ${monthNames[selectedMonth - 1]} $selectedYear?$scopeWarning',
        confirmLabel: centerWide && preferBatchScope ? 'Overwrite centre-wide' : 'Apply',
        destructive: centerWide && preferBatchScope,
      );
      if (!ok) return;
      loading.value = true;
      try {
        final rows = [
          for (final d in monthDates())
            () {
              final isSunday = d.dayOfWeek == 0;
              return <String, dynamic>{
                'batch_id': selectedBatchId.value,
                'date': d.dateStr,
                'is_holiday': isSunday,
                'holiday_reason': isSunday ? 'Sunday Holiday' : null,
                'morning_active': !isSunday,
                'morning_start_time': !isSunday ? '06:00' : null,
                'morning_end_time': !isSunday ? '08:00' : null,
                'evening_active': !isSunday,
                'evening_start_time': !isSunday ? '17:30' : null,
                'evening_end_time': !isSunday ? '20:30' : null,
                'created_by': createdBy,
                'updated_by': createdBy,
                'updated_at': DateTime.now().toUtc().toIso8601String(),
              };
            }(),
        ];
        await persistRows(rows, selectedBatchId.value);
        toast.success('Standard timings configured for all ${rows.length} days of ${monthNames[selectedMonth - 1]}');
        await fetchMonthlyTimings();
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to apply default month schedule'));
      } finally {
        if (context.mounted) loading.value = false;
      }
    }

    final todayIso = getTodayIST();
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;
    final rose = isDark ? Palette.rose[400]! : Palette.rose[600]!;
    final amberSoft = isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : Palette.amber[100]!;
    final indigoSoft = isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100]!;
    final roseSoft = isDark ? const Color.fromRGBO(244, 63, 94, 0.18) : Palette.rose[100]!;
    final emeraldSoft = isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50]!;
    const miniText = TextStyle(fontSize: 9, fontWeight: FontWeight.w600, height: 12 / 9);

    Widget statCard(String label, int value, String unit, Widget icon, Color accent) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(border: Border.all(color: accent.withValues(alpha: 0.4)), borderRadius: BorderRadius.circular(Radii.lg), color: c.card),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(child: AppText(label.toUpperCase(), variant: TextVariant.small, color: accent, fontWeight: FontWeight.w700, style: const TextStyle(letterSpacing: 0.6))),
                  Container(width: 26, height: 26, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(8)), child: Center(child: icon)),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text.rich(TextSpan(
                  text: '$value ',
                  style: textStyleFor(TextVariant.title, c),
                  children: [TextSpan(text: unit, style: textStyleFor(TextVariant.small, c, TextTone.muted))],
                )),
              ),
            ],
          ),
        );

    Widget miniPill(Color bg, Widget child) => Container(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5)), child: child);

    Widget dayTile(DayTimingData day, double width) {
      final t = day.timing;
      final hasHoliday = t != null && t.isHoliday;
      final hasMorning = t != null && !hasHoliday && t.morningActive && (t.morningStartTime ?? '').isNotEmpty;
      final hasEvening = t != null && !hasHoliday && t.eveningActive && (t.eveningStartTime ?? '').isNotEmpty;
      final isConfigured = t != null;
      final borderColor = day.isToday ? Palette.emerald[500]! : hasHoliday ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.4) : Palette.rose[200]!) : c.border;
      final bg = day.isToday ? emeraldSoft : hasHoliday ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.08) : Palette.rose[50]!) : isConfigured ? c.card : c.surface;
      final solid = isConfigured || day.isToday;
      final inner = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: day.isToday ? Palette.emerald[600] : null),
            child: AppText('${day.dayNumber}', variant: TextVariant.small, fontWeight: FontWeight.w700, color: day.isToday ? Palette.white : day.isWeekend ? rose : c.foreground),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 2,
            children: [
              if (hasHoliday)
                miniPill(roseSoft, Text((t.holidayReason ?? '').isNotEmpty ? t.holidayReason! : 'Holiday', maxLines: 2, overflow: TextOverflow.ellipsis, style: miniText.copyWith(color: rose)))
              else ...[
                if (hasMorning)
                  miniPill(amberSoft, Text('☀ ${formatTimeRange(t.morningStartTime, t.morningEndTime)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: miniText.copyWith(color: isDark ? Palette.amber[400] : Palette.amber[700])))
                else if (isConfigured && !t.morningActive)
                  Text('☀️ M: Off', style: miniText.copyWith(color: c.mutedForeground, fontStyle: FontStyle.italic)),
                if (hasEvening)
                  miniPill(indigoSoft, Text('☾ ${formatTimeRange(t.eveningStartTime, t.eveningEndTime)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: miniText.copyWith(color: isDark ? Palette.indigo[400] : Palette.indigo[700])))
                else if (isConfigured && !t.eveningActive)
                  Text('🌙 E: Off', style: miniText.copyWith(color: c.mutedForeground, fontStyle: FontStyle.italic)),
                if (!isConfigured) Text('+ Set time', textAlign: TextAlign.center, style: miniText.copyWith(color: c.mutedForeground, fontStyle: FontStyle.italic)),
                if (!hasHoliday && ((t?.morningSubject ?? '').isNotEmpty || (t?.eveningSubject ?? '').isNotEmpty))
                  Text(
                    [t?.morningSubject, t?.eveningSubject].whereType<String>().where((v) => v.isNotEmpty).join(' / '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: miniText.copyWith(color: c.foreground, fontWeight: FontWeight.w600),
                  ),
              ],
            ],
          ),
        ],
      );
      final box = solid
          ? Container(
              constraints: const BoxConstraints(minHeight: 84),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: bg, border: Border.all(color: borderColor), borderRadius: BorderRadius.circular(Radii.sm)),
              child: inner,
            )
          : DashedBox(
              color: borderColor,
              radius: Radii.sm,
              background: bg,
              padding: const EdgeInsets.all(3),
              child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 84 - 6), child: inner),
            );
      return SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 3),
          // Own layer: re-fetching a month repaints one tile, not the whole 31-tile grid.
          child: RepaintBoundary(child: Tap(onTap: () => handleOpenDayModal(day.date, t), scale: 1, semanticsLabel: '${day.dayName} ${day.dayNumber}', child: box)),
        ),
      );
    }

    Widget sessionRow({required Color bg, required Color border, required List<Widget> children}) => Container(
          padding: const EdgeInsets.all(Spacing.sm),
          decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(Radii.md)),
          child: Row(spacing: Spacing.sm, children: children),
        );

    Widget listRow(DayTimingData day) {
      final t = day.timing;
      final hasHoliday = t != null && t.isHoliday;
      final hasMorning = t != null && !hasHoliday && t.morningActive && (t.morningStartTime ?? '').isNotEmpty;
      final hasEvening = t != null && !hasHoliday && t.eveningActive && (t.eveningStartTime ?? '').isNotEmpty;
      final amberFg = isDark ? Palette.amber[400]! : Palette.amber[700]!;
      final indigoFg = isDark ? Palette.indigo[400]! : Palette.indigo[700]!;
      final chipFg = day.isToday ? Palette.white : day.isWeekend ? rose : c.foreground;
      return Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(
          color: day.isToday ? emeraldSoft : Colors.transparent,
          border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context))),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: day.isToday ? Palette.emerald[600] : day.isWeekend ? roseSoft : c.muted, borderRadius: BorderRadius.circular(Radii.md)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(day.dayName.toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: chipFg)),
                      AppText('${day.dayNumber}', variant: TextVariant.subheading, color: chipFg),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Flexible(child: AppText('${monthNames[selectedMonth - 1]} ${day.dayNumber}, $selectedYear', variant: TextVariant.label)),
                          if (day.isToday) miniPill(isDark ? const Color.fromRGBO(16, 185, 129, 0.25) : Palette.emerald[100]!, Text('Today', style: miniText.copyWith(color: emerald))),
                        ],
                      ),
                      AppText(day.dayName, variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                ),
                AppButton(title: t != null ? 'Edit' : 'Set Time', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => handleOpenDayModal(day.date, t), icon: Icon(LucideIcons.pen, size: 14, color: c.foreground)),
              ],
            ),
            if (hasHoliday)
              sessionRow(
                bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.1) : Palette.rose[50]!,
                border: isDark ? const Color.fromRGBO(244, 63, 94, 0.4) : Palette.rose[200]!,
                children: [
                  Icon(LucideIcons.treePalm, size: 16, color: rose),
                  Expanded(child: AppText('Holiday / Off: ${(t.holidayReason ?? '').isNotEmpty ? t.holidayReason! : 'Center Closed'}', variant: TextVariant.caption, color: rose, fontWeight: FontWeight.w600)),
                ],
              )
            else ...[
              sessionRow(
                bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.1) : Palette.amber[50]!,
                border: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!,
                children: [
                  Icon(LucideIcons.sun, size: 14, color: Palette.amber[600]),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(TextSpan(
                          text: 'Morning: ',
                          style: textStyleFor(TextVariant.label, c).copyWith(color: amberFg),
                          children: [TextSpan(text: hasMorning ? formatTimeRange(t.morningStartTime, t.morningEndTime) : 'No morning session', style: textStyleFor(TextVariant.caption, c).copyWith(color: amberFg))],
                        )),
                        if ((t?.morningSubject ?? '').isNotEmpty) AppText('Subject: ${t!.morningSubject!}', variant: TextVariant.small, color: amberFg, fontWeight: FontWeight.w700, maxLines: 1),
                        if ((t?.morningNotes ?? '').isNotEmpty) AppText(t!.morningNotes!, variant: TextVariant.small, color: amberFg.withValues(alpha: 0.8), maxLines: 1),
                      ],
                    ),
                  ),
                ],
              ),
              sessionRow(
                bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : Palette.indigo[50]!,
                border: isDark ? const Color.fromRGBO(99, 102, 241, 0.35) : Palette.indigo[200]!,
                children: [
                  Icon(LucideIcons.moon, size: 14, color: Palette.indigo[600]),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(TextSpan(
                          text: 'Evening: ',
                          style: textStyleFor(TextVariant.label, c).copyWith(color: indigoFg),
                          children: [TextSpan(text: hasEvening ? formatTimeRange(t.eveningStartTime, t.eveningEndTime) : 'No evening session', style: textStyleFor(TextVariant.caption, c).copyWith(color: indigoFg))],
                        )),
                        if ((t?.eveningSubject ?? '').isNotEmpty) AppText('Subject: ${t!.eveningSubject!}', variant: TextVariant.small, color: indigoFg, fontWeight: FontWeight.w700, maxLines: 1),
                        if ((t?.eveningNotes ?? '').isNotEmpty) AppText(t!.eveningNotes!, variant: TextVariant.small, color: indigoFg.withValues(alpha: 0.8), maxLines: 1),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    final batchOptions = [
      // Tutors cannot write the centre-wide schedule (RLS), so they are not offered it.
      if (!preferBatchScope || batches.isEmpty) const SelectOption<String>(value: _center, label: '🏫 Center-Wide (General Daily Schedule)'),
      for (final b in batches) SelectOption<String>(value: b.id, label: '📚 ${b.name} - ${b.subject}'),
    ];

    Widget cardHead(List<Widget> children) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(bottom: BorderSide(color: c.border)),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.xl)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: children),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // Hero
        Container(
          padding: const EdgeInsets.all(Spacing.xl),
          decoration: BoxDecoration(
            color: isDark ? c.card : Palette.emerald[50],
            borderRadius: BorderRadius.circular(Radii.xxl),
            border: Border.all(color: isDark ? c.cardBorder : Palette.emerald[100]!),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isDark ? c.surface : Palette.white,
                  borderRadius: BorderRadius.circular(Radii.full),
                  border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.4) : Palette.emerald[200]!),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [Icon(LucideIcons.clock, size: 12, color: emerald), AppText('Daily Tuition Timings Console', variant: TextVariant.small, color: emerald)],
                ),
              ),
              const AppText('Morning & Evening Tuition Timings', variant: TextVariant.title),
              const AppText('Configure daily morning and evening session hours for any day of the month. Keep students, parents, and tutors informed with live schedules.', variant: TextVariant.caption, tone: TextTone.muted),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    AppButton(title: "Set Today's Timing", variant: ButtonVariant.success, onPressed: () => handleOpenDayModal(todayIso), icon: Icon(LucideIcons.plus, size: 18, color: isDark ? const Color(0xff0b1220) : Palette.white), fullWidth: true),
                    AppButton(title: 'Auto-Fill Standard Month', variant: ButtonVariant.outline, onPressed: handleApplyDefaultMonthTimings, icon: Icon(LucideIcons.sparkles, size: 16, color: Palette.amber[500]), fullWidth: true),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Toolbar
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  AppIconButton(label: 'Previous Month', onPressed: () => currentDate.value = DateTime(currentDate.value.year, currentDate.value.month - 1, 1), icon: Icon(LucideIcons.chevronLeft, size: 20, color: c.foreground)),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: Spacing.sm,
                      children: [
                        Flexible(child: AppText('${monthNames[selectedMonth - 1]} $selectedYear', variant: TextVariant.heading, textAlign: TextAlign.center)),
                        AppButton(title: 'Today', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: () => currentDate.value = DateTime.now()),
                      ],
                    ),
                  ),
                  AppIconButton(label: 'Next Month', onPressed: () => currentDate.value = DateTime(currentDate.value.year, currentDate.value.month + 1, 1), icon: Icon(LucideIcons.chevronRight, size: 20, color: c.foreground)),
                ],
              ),
              AppSelect<String>(
                value: selectedBatchId.value ?? _center,
                options: batchOptions,
                onChanged: (v) {
                  centerChosen.value = v == _center;
                  selectedBatchId.value = v == _center ? null : v;
                },
              ),
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: Segmented<_ViewMode>(
                      value: viewMode.value,
                      options: const [SegmentOption(value: _ViewMode.calendar, label: 'Calendar'), SegmentOption(value: _ViewMode.list, label: 'List')],
                      onChanged: (v) => viewMode.value = v,
                    ),
                  ),
                  AppIconButton(
                    label: 'Refresh',
                    onPressed: fetchMonthlyTimings,
                    icon: loading.value ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.primary)) : Icon(LucideIcons.refreshCw, size: 18, color: c.foreground),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Stats
        StatGrid(
          gap: Spacing.sm,
          children: [
            statCard('Morning Sessions', stats.morningCount, 'days scheduled', const Icon(LucideIcons.sun, size: 14, color: Palette.white), Palette.amber[500]!),
            statCard('Evening Sessions', stats.eveningCount, 'days scheduled', const Icon(LucideIcons.moon, size: 14, color: Palette.white), Palette.indigo[600]!),
            statCard('Holidays / Off', stats.holidayCount, 'holidays', const Icon(LucideIcons.treePalm, size: 14, color: Palette.white), Palette.rose[500]!),
            statCard('Month Days', stats.totalDays, 'total days', const Icon(LucideIcons.calendarRange, size: 14, color: Palette.white), Palette.slate[600]!),
          ],
        ),

        if (viewMode.value == _ViewMode.calendar)
          AppCard(
            padded: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                cardHead([
                  Row(spacing: Spacing.sm, children: [
                    Icon(LucideIcons.calendarDays, size: 16, color: emerald),
                    Expanded(child: AppText('Monthly Schedule Grid • ${monthNames[selectedMonth - 1]} $selectedYear', variant: TextVariant.label)),
                  ]),
                  const AppText('Click on any day tile to enter or edit timings', variant: TextVariant.small, tone: TextTone.muted),
                ]),
                Padding(
                  padding: const EdgeInsets.all(Spacing.sm),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final tile = math.max(box.maxWidth / 7, 44.0);
                      final grid = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              for (var i = 0; i < _weekdays.length; i++)
                                Expanded(
                                  child: Container(
                                    margin: const EdgeInsets.only(bottom: 4),
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: i == 0 ? roseSoft : i == 6 ? (isDark ? const Color.fromRGBO(2, 132, 199, 0.2) : const Color(0xffe0f2fe)) : c.muted,
                                      borderRadius: BorderRadius.circular(Radii.sm),
                                    ),
                                    child: AppText(_weekdays[i], variant: TextVariant.small, fontWeight: FontWeight.w700, color: i == 0 ? rose : i == 6 ? const Color(0xff0284c7) : c.mutedForeground),
                                  ),
                                ),
                            ],
                          ),
                          Wrap(
                            children: [
                              for (var idx = 0; idx < firstDayWeekdayOffset; idx++) SizedBox(width: tile),
                              for (final day in calendarDays) dayTile(day, tile),
                            ],
                          ),
                        ],
                      );
                      if (tile * 7 <= box.maxWidth) return grid;
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(width: tile * 7, child: grid),
                      );
                    },
                  ),
                ),
              ],
            ),
          )
        else
          AppCard(
            padded: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                cardHead([
                  AppText('Day-by-Day Timings Schedule • ${monthNames[selectedMonth - 1]} $selectedYear', variant: TextVariant.label),
                  AppText('${calendarDays.length} days total', variant: TextVariant.small, tone: TextTone.muted),
                ]),
                // Own layer per row: a month refetch repaints only the rows that changed.
                for (final day in calendarDays) RepaintBoundary(child: listRow(day)),
              ],
            ),
          ),
      ],
    );
  }
}
