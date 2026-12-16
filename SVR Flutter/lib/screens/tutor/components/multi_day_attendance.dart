import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../lib/confirm.dart';
import '../../../theme/theme.dart';
import '../../../ui/features/attendance/view_models/multi_day_attendance_view_model.dart';
import '../../../ui/ui.dart';

class MultiDayAttendance extends ConsumerStatefulWidget {
  final String batchId;
  final List<Map<String, Object?>> entries;
  final VoidCallback? onSaved;

  const MultiDayAttendance({
    super.key,
    required this.batchId,
    required this.entries,
    this.onSaved,
  });

  @override
  ConsumerState<MultiDayAttendance> createState() => _MultiDayAttendanceState();
}

class _MultiDayAttendanceState extends ConsumerState<MultiDayAttendance> {
  late final MultiDayAttendanceViewModel _vm = MultiDayAttendanceViewModel();

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  Future<void> _pickSingleDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
      initialDate: now,
    );
    if (d != null && mounted) _vm.addSingleDate(d);
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (picked != null && mounted) _vm.addRange(picked.start, picked.end);
  }

  Future<void> _save() async {
    final entries = List<Map<String, Object?>>.of(widget.entries);
    final selected = _vm.selectedDates;
    if (selected.isEmpty || entries.isEmpty) return;
    final ok = await confirm(
      context,
      'Apply these attendance statuses for ${entries.length} student${entries.length == 1 ? '' : 's'} to ${selected.length} day${selected.length == 1 ? '' : 's'}? Existing entries will be replaced.',
    );
    if (!ok || !mounted) return;
    final anySaved = await _vm.save(batchId: widget.batchId, entries: entries);
    if (!mounted) return;
    if (anySaved) {
      ref.read(toastProvider).success('Multi-day attendance saved');
      widget.onSaved?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(colorsProvider);
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        final dates = _vm.selectedDates;
        return Container(
          decoration: BoxDecoration(
            color: c.surface,
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(Radii.lg),
          ),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            title: AppText(
              'Mark multiple days${dates.isNotEmpty ? ' (${dates.length} selected)' : ''}',
              variant: TextVariant.label,
            ),
            childrenPadding: const EdgeInsets.fromLTRB(Spacing.md, 0, Spacing.md, Spacing.md),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  AppText(
                    'Apply displayed roster statuses (${widget.entries.length} student${widget.entries.length == 1 ? '' : 's'}) to individual dates or a date range. Remove holidays before saving. Existing entries will be replaced.',
                    variant: TextVariant.small,
                    tone: TextTone.muted,
                  ),
                  Wrap(
                    spacing: Spacing.xs,
                    runSpacing: Spacing.xs,
                    children: [
                      AppButton(
                        title: 'Add date',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        disabled: _vm.saving,
                        onPressed: _pickSingleDate,
                      ),
                      AppButton(
                        title: 'Add range',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        disabled: _vm.saving,
                        onPressed: _pickRange,
                      ),
                      if (dates.isNotEmpty)
                        AppButton(
                          title: 'Clear',
                          size: ButtonSize.sm,
                          variant: ButtonVariant.ghost,
                          disabled: _vm.saving,
                          onPressed: _vm.clearDates,
                        ),
                    ],
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _vm.skipSundays,
                    onChanged: _vm.saving ? null : (v) => _vm.setSkipSundays(v ?? true),
                    title: const AppText('Skip Sundays when adding a date range', variant: TextVariant.small),
                  ),
                  if (dates.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final d in dates)
                          InputChip(
                            label: Text(d),
                            onDeleted: _vm.saving ? null : () => _vm.removeDate(d),
                          ),
                      ],
                    ),
                  AppButton(
                    title: 'Save ${dates.length} day${dates.length == 1 ? '' : 's'} · ${widget.entries.length} student${widget.entries.length == 1 ? '' : 's'}',
                    loading: _vm.saving,
                    disabled: _vm.saving || dates.isEmpty || widget.entries.isEmpty,
                    onPressed: _save,
                    fullWidth: true,
                  ),
                  if (_vm.progress.isNotEmpty)
                    AppText(_vm.progress, variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
