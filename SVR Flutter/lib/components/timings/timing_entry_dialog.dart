import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show errorMessage;
import '../../lib/confirm.dart';
import '../../models/timings.dart';
import '../../models/tuition_timing.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

enum BulkOption { single, weekdays, saturdays, allMonth }

/// `tuition_timings` insert row (RN `Partial<TuitionTimingInsert>`), snake_case keys.
typedef TimingPayload = Map<String, dynamic>;

const _center = '__center__';

/// Port of `src/components/timings/TimingEntryDialog.tsx` as an imperative bottom sheet.
/// Resolves when the sheet closes.
Future<void> showTimingEntryDialog(
  BuildContext context, {
  required String date, // YYYY-MM-DD
  required List<BatchOption> batches,
  required String? selectedBatchId,
  TuitionTiming? existingTiming,
  required Future<void> Function(TimingPayload payload, BulkOption bulkOption) onSave,
  Future<void> Function(String id)? onDelete,
  bool canDelete = true,
  /// false for tutors: RLS rejects their writes to the centre-wide (batch_id NULL) schedule.
  bool allowCenterWide = true,
}) {
  String formatted;
  try {
    formatted = DateFormat('EEEE, d MMMM y').format(DateTime.parse('${date}T00:00:00'));
  } catch (_) {
    formatted = date;
  }
  return showAppSheet<void>(
    context,
    title: formatted,
    subtitle: 'Set or adjust morning tuition and evening tuition timings for this day.',
    scroll: false,
    builder: (_) => _TimingEntrySheet(
      date: date,
      batches: batches,
      selectedBatchId: selectedBatchId,
      existingTiming: existingTiming,
      onSave: onSave,
      onDelete: onDelete,
      canDelete: canDelete,
      allowCenterWide: allowCenterWide,
    ),
  );
}

class _TimingEntrySheet extends HookConsumerWidget {
  final String date;
  final List<BatchOption> batches;
  final String? selectedBatchId;
  final TuitionTiming? existingTiming;
  final Future<void> Function(TimingPayload payload, BulkOption bulkOption) onSave;
  final Future<void> Function(String id)? onDelete;
  final bool canDelete;
  final bool allowCenterWide;
  const _TimingEntrySheet({required this.date, required this.batches, required this.selectedBatchId, required this.existingTiming, required this.onSave, required this.onDelete, required this.canDelete, this.allowCenterWide = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final existing = existingTiming;
    final isSunday = DateTime.tryParse('${date}T00:00:00')?.weekday == DateTime.sunday;

    final centerAllowed = allowCenterWide || batches.isEmpty;
    final batchId = useState<String?>(selectedBatchId ?? (centerAllowed ? null : batches.first.id));
    final isHoliday = useState(existing != null ? existing.isHoliday : isSunday);
    final holidayReason = useState(existing != null ? (existing.holidayReason ?? '') : (isSunday ? 'Sunday Holiday' : ''));
    final morningActive = useState(existing != null ? existing.morningActive : !isSunday);
    final morningStart = useState(existing?.morningStartTime ?? '06:00');
    final morningEnd = useState(existing?.morningEndTime ?? '08:00');
    final morningSubject = useState(existing?.morningSubject ?? '');
    final morningNotes = useState(existing?.morningNotes ?? '');
    final eveningActive = useState(existing != null ? existing.eveningActive : !isSunday);
    final eveningStart = useState(existing?.eveningStartTime ?? '17:30');
    final eveningEnd = useState(existing?.eveningEndTime ?? '20:30');
    final eveningSubject = useState(existing?.eveningSubject ?? '');
    final eveningNotes = useState(existing?.eveningNotes ?? '');
    final bulkMode = useState(BulkOption.single);
    final isSaving = useState(false);
    final isDeleting = useState(false);

    void close() => Navigator.of(context).pop();

    Future<void> handleSubmit() async {
      isSaving.value = true;
      try {
        final hol = isHoliday.value;
        final m = !hol && morningActive.value;
        final e = !hol && eveningActive.value;
        final payload = <String, dynamic>{
          'batch_id': batchId.value,
          'date': date,
          'is_holiday': hol,
          'holiday_reason': hol ? holidayReason.value.trim() : null,
          'morning_active': m,
          'morning_start_time': m ? morningStart.value : null,
          'morning_end_time': m ? morningEnd.value : null,
          'morning_subject': morningSubject.value.trim().isEmpty ? null : morningSubject.value.trim(),
          'morning_notes': m ? (morningNotes.value.trim().isEmpty ? null : morningNotes.value.trim()) : null,
          'evening_active': e,
          'evening_start_time': e ? eveningStart.value : null,
          'evening_end_time': e ? eveningEnd.value : null,
          'evening_subject': eveningSubject.value.trim().isEmpty ? null : eveningSubject.value.trim(),
          'evening_notes': e ? (eveningNotes.value.trim().isEmpty ? null : eveningNotes.value.trim()) : null,
        };
        await onSave(payload, bulkMode.value);
        if (context.mounted) close();
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to save tuition timings'));
      } finally {
        if (context.mounted) isSaving.value = false;
      }
    }

    Future<void> handleDelete() async {
      if (existing == null || existing.id.isEmpty || onDelete == null) return;
      if (!await confirm(context, 'Are you sure you want to remove tuition timings for this date?', destructive: true, confirmLabel: 'Remove')) return;
      isDeleting.value = true;
      try {
        await onDelete!(existing.id);
        if (context.mounted) close();
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to delete tuition timings'));
      } finally {
        if (context.mounted) isDeleting.value = false;
      }
    }

    void handleApplyDefaultPreset() {
      isHoliday.value = false;
      morningActive.value = true;
      morningStart.value = '06:00';
      morningEnd.value = '08:00';
      eveningActive.value = true;
      eveningStart.value = '17:30';
      eveningEnd.value = '20:30';
      toast.success('Applied standard SVR tuition default timings');
    }

    final batchOptions = [
      if (centerAllowed) const SelectOption<String>(value: _center, label: '🏫 Center-Wide (General Daily Timing)'),
      for (final b in batches) SelectOption<String>(value: b.id, label: '📚 ${b.name} (${b.subject})'),
    ];

    Widget box({required Color borderColor, required Color bg, required List<Widget> children}) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(border: Border.all(color: borderColor), borderRadius: BorderRadius.circular(Radii.lg), color: bg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: children),
        );

    Widget radio(BulkOption value, String label) {
      final active = bulkMode.value == value;
      return Semantics(
        inMutuallyExclusiveGroup: true,
        selected: active,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => bulkMode.value = value,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              border: Border.all(color: active ? Palette.emerald[500]! : c.border),
              borderRadius: BorderRadius.circular(Radii.md),
              color: active ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50]) : c.card,
            ),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: active ? Palette.emerald[600]! : c.mutedForeground, width: 2)),
                  child: active ? Center(child: Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: Palette.emerald[600]))) : null,
                ),
                AppText(label, variant: active ? TextVariant.label : TextVariant.caption),
              ],
            ),
          ),
        ),
      );
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Row(
          spacing: Spacing.sm,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100], borderRadius: BorderRadius.circular(Radii.full)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Icon(LucideIcons.clock, size: 12, color: isDark ? Palette.emerald[400] : Palette.emerald[700]),
                  AppText('Tuition Schedule', variant: TextVariant.small, color: isDark ? Palette.emerald[400] : Palette.emerald[700]),
                ],
              ),
            ),
            AppText(batchId.value != null ? '• Batch Specific' : '• Center-Wide General', variant: TextVariant.small, tone: TextTone.muted),
          ],
        ),
        box(borderColor: c.border, bg: c.surface, children: [
          AppSelect<String>(label: 'Apply To Batch', value: batchId.value ?? _center, options: batchOptions, onChanged: (v) => batchId.value = v == _center ? null : v),
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(title: 'Standard SVR Timings', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: handleApplyDefaultPreset, icon: Icon(LucideIcons.sparkles, size: 14, color: Palette.amber[500])),
          ),
        ]),
        box(
          borderColor: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!,
          bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : Palette.amber[50]!,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Row(spacing: Spacing.sm, children: [
                        Icon(LucideIcons.treePalm, size: 16, color: isDark ? Palette.amber[400] : Palette.amber[600]),
                        const AppText('Mark as Holiday / Off Day', variant: TextVariant.label),
                      ]),
                      const AppText('Tuition will be closed for morning and evening on this day.', variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                ),
                Switch.adaptive(value: isHoliday.value, onChanged: (v) => isHoliday.value = v, activeTrackColor: Palette.amber[500]),
              ],
            ),
            if (isHoliday.value) AppInput(placeholder: 'Holiday Reason (e.g. Sunday, Diwali, Study Holiday)', value: holidayReason.value, onChanged: (v) => holidayReason.value = v),
          ],
        ),
        if (!isHoliday.value) ...[
          _SessionCard(
            title: 'Morning Tuition',
            icon: const Icon(LucideIcons.sun, size: 16, color: Palette.white),
            accent: Palette.amber[500]!,
            active: morningActive.value,
            setActive: (v) => morningActive.value = v,
            start: morningStart.value,
            setStart: (v) => morningStart.value = v,
            end: morningEnd.value,
            setEnd: (v) => morningEnd.value = v,
            subject: morningSubject.value,
            setSubject: (v) => morningSubject.value = v,
            notes: morningNotes.value,
            setNotes: (v) => morningNotes.value = v,
            presets: morningPresets,
            presetLabel: 'Quick Morning Presets:',
            notesPlaceholder: 'e.g., Mathematics Formula Test & Problem Solving',
            offLabel: 'No Morning Tuition',
          ),
          _SessionCard(
            title: 'Evening Tuition',
            icon: const Icon(LucideIcons.moon, size: 16, color: Palette.white),
            accent: Palette.indigo[600]!,
            active: eveningActive.value,
            setActive: (v) => eveningActive.value = v,
            start: eveningStart.value,
            setStart: (v) => eveningStart.value = v,
            end: eveningEnd.value,
            setEnd: (v) => eveningEnd.value = v,
            subject: eveningSubject.value,
            setSubject: (v) => eveningSubject.value = v,
            notes: eveningNotes.value,
            setNotes: (v) => eveningNotes.value = v,
            presets: eveningPresets,
            presetLabel: 'Quick Evening Presets:',
            notesPlaceholder: 'e.g., Science Chapter 4 Revision & Doubt Clearing',
            offLabel: 'No Evening Tuition',
          ),
        ],
        box(borderColor: c.border, bg: c.surface, children: [
          Row(spacing: Spacing.sm, children: [
            Icon(LucideIcons.calendarRange, size: 16, color: isDark ? Palette.emerald[400] : Palette.emerald[600]),
            const Expanded(child: AppText('APPLY FREQUENCY / REPEAT FOR MONTH', variant: TextVariant.small, fontWeight: FontWeight.w700, style: TextStyle(letterSpacing: 0.5))),
          ]),
          radio(BulkOption.single, 'Only this single day'),
          radio(BulkOption.weekdays, 'All Mon–Fri weekdays'),
          radio(BulkOption.saturdays, 'All Saturdays this month'),
        ]),
      ],
    );

    final busy = isSaving.value || isDeleting.value;
    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        if (existing != null && existing.id.isNotEmpty && canDelete)
          AppButton(
            title: isDeleting.value ? 'Deleting...' : 'Remove Entry',
            variant: ButtonVariant.destructive,
            size: ButtonSize.sm,
            onPressed: handleDelete,
            disabled: busy,
            icon: const Icon(LucideIcons.trash2, size: 16, color: Palette.white),
            fullWidth: true,
          ),
        Row(
          spacing: Spacing.md,
          children: [
            Expanded(flex: 10, child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: close, disabled: busy)),
            Expanded(
              flex: 14,
              child: AppButton(
                title: isSaving.value ? 'Saving...' : 'Save Timings',
                variant: ButtonVariant.success,
                onPressed: handleSubmit,
                disabled: busy,
                loading: isSaving.value,
                icon: Icon(LucideIcons.check, size: 18, color: isDark ? const Color(0xff0b1220) : Palette.white),
              ),
            ),
          ],
        ),
      ],
    );

    return PopScope(
      canPop: !busy,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(child: SingleChildScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, child: body)),
          Padding(padding: const EdgeInsets.only(top: Spacing.md), child: footer),
        ],
      ),
    );
  }
}

class _SessionCard extends ConsumerWidget {
  final String title;
  final Widget icon;
  final Color accent;
  final bool active;
  final ValueChanged<bool> setActive;
  final String start, end, notes, subject;
  final ValueChanged<String> setStart, setEnd, setNotes, setSubject;
  final List<TimingPreset> presets;
  final String presetLabel, notesPlaceholder, offLabel;
  const _SessionCard({
    required this.title,
    required this.icon,
    required this.accent,
    required this.active,
    required this.setActive,
    required this.start,
    required this.setStart,
    required this.end,
    required this.setEnd,
    required this.subject,
    required this.setSubject,
    required this.notes,
    required this.setNotes,
    required this.presets,
    required this.presetLabel,
    required this.notesPlaceholder,
    required this.offLabel,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return Container(
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(border: Border.all(color: accent.withValues(alpha: 0.33)), borderRadius: BorderRadius.circular(Radii.xl), color: isDark ? c.surface : Palette.white),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Container(width: 34, height: 34, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(Radii.md)), child: Center(child: icon)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppText(title, variant: TextVariant.subheading),
                          AppText(active ? '${formatTimeDisplay(start)} – ${formatTimeDisplay(end)}' : offLabel, variant: TextVariant.small, tone: TextTone.muted),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                spacing: Spacing.sm,
                children: [
                  AppText(active ? 'Active' : 'Off', variant: TextVariant.small, tone: TextTone.muted),
                  Switch.adaptive(value: active, onChanged: setActive, activeTrackColor: accent),
                ],
              ),
            ],
          ),
          if (active) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Expanded(child: DateField(label: 'Start Time', mode: DateFieldMode.time, value: start, onChanged: setStart, required: true)),
                Expanded(child: DateField(label: 'End Time', mode: DateFieldMode.time, value: end, onChanged: setEnd, required: true)),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                AppText(presetLabel, variant: TextVariant.small, tone: TextTone.muted),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in presets)
                      () {
                        final selected = start == preset.startTime && end == preset.endTime;
                        return Semantics(
                          button: true,
                          selected: selected,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              setStart(preset.startTime);
                              setEnd(preset.endTime);
                            },
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 36),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: selected ? accent : accent.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(Radii.sm)),
                              child: AppText(preset.label, variant: TextVariant.small, color: selected ? Palette.white : accent),
                            ),
                          ),
                        );
                      }(),
                  ],
                ),
              ],
            ),
            AppInput(label: 'Subject', value: subject, onChanged: setSubject, placeholder: 'e.g. Mathematics'),
            AppInput(label: '${title == 'Morning Tuition' ? 'Morning' : 'Evening'} Session Topic / Notes (Optional)', placeholder: notesPlaceholder, value: notes, onChanged: setNotes),
          ],
        ],
      ),
    );
  }
}
