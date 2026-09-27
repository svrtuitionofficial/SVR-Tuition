import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lib/date_utils.dart' show formatDisplayDate;
import '../theme/theme.dart';
import 'input.dart';
import 'select.dart';
import 'text.dart';

enum DateFieldMode { date, time }

String _two(int n) => n.toString().padLeft(2, '0');

/// `YYYY-MM-DD` (RN `formatDateISO`).
String formatDateISO(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

DateTime _parse(String? value, DateFieldMode mode) {
  final now = DateTime.now();
  if (value == null || value.isEmpty) return now;
  if (mode == DateFieldMode.time) {
    final parts = value.split(':').map(int.tryParse).toList();
    return DateTime(now.year, now.month, now.day, parts.elementAtOrNull(0) ?? 0, parts.elementAtOrNull(1) ?? 0);
  }
  return DateTime.tryParse(value) ?? now;
}

/// Native replacement for `<input type="date|time">`. [value] is `yyyy-MM-dd` or `HH:mm`.
class DateField extends ConsumerWidget {
  final String? label;
  final String? value;
  final ValueChanged<String> onChanged;
  final DateFieldMode mode;
  final DateTime? minimumDate;
  final DateTime? maximumDate;
  final String? error;
  final bool required;
  final String? placeholder;
  final bool disabled;

  const DateField({
    super.key,
    this.label,
    required this.value,
    required this.onChanged,
    this.mode = DateFieldMode.date,
    this.minimumDate,
    this.maximumDate,
    this.error,
    this.required = false,
    this.placeholder,
    this.disabled = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isTime = mode == DateFieldMode.time;
    final has = value != null && value!.isNotEmpty;
    // "29 Aug 2026" — RN `formatDisplayDate` (IST helper) so the trigger matches every other date in the app.
    final display = has ? (isTime ? value! : formatDisplayDate(value)) : (placeholder ?? (isTime ? 'Select time' : 'Select date'));

    Future<void> pick() async {
      final initial = _parse(value, mode);
      if (isTime) {
        final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
        if (t != null) onChanged('${_two(t.hour)}:${_two(t.minute)}');
        return;
      }
      final first = minimumDate ?? DateTime(1900);
      final last = maximumDate ?? DateTime(2100);
      final clamped = initial.isBefore(first) ? first : initial.isAfter(last) ? last : initial;
      final d = await showDatePicker(context: context, initialDate: clamped, firstDate: first, lastDate: last);
      if (d != null) onChanged(formatDateISO(d));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        if (label != null) FieldLabel(label!, required: required),
        FieldTrigger(
          disabled: disabled,
          error: error != null,
          semanticsLabel: label ?? display,
          onTap: pick,
          child: Row(
            spacing: Spacing.sm,
            children: [
              Icon(isTime ? LucideIcons.clock : LucideIcons.calendar, size: 18, color: c.mutedForeground),
              Expanded(child: AppText(display, tone: has ? TextTone.defaultTone : TextTone.muted)),
            ],
          ),
        ),
        if (error != null) FieldMessage(error: error),
      ],
    );
  }
}
