import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../auth/auth_provider.dart' show userIdProvider;
import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatDisplayDate, getTodayIST;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../batches_screen.dart' show buildBatchSchedule, kWeekdays;
import 'timetable_logic.dart';
import 'timetable_screen.dart' show Room, TimetableData, clashText;

String _dayShort(String d) => '${d[0].toUpperCase()}${d.substring(1, 3)}';

/// Tap-to-fix: edit a batch's weekly days, time and room with a live clash check.
class BatchScheduleSheet extends HookConsumerWidget {
  final TtBatch batch;
  final TimetableData data;
  const BatchScheduleSheet({super.key, required this.batch, required this.data});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final days = useState<Set<String>>({...batch.days});
    final start = useState(batch.start);
    final end = useState(batch.end);
    final room = useState(batch.roomId ?? '');
    final saving = useState(false);

    final edited = batch.copyWith(days: days.value, start: start.value, end: end.value, roomId: room.value.isEmpty ? null : room.value, clearRoom: room.value.isEmpty);
    final after = detectClashes([for (final b in data.batches) b.id == batch.id ? edited : b], roomCapacity: data.roomCapacity).where((cl) => cl.batchIds.contains(batch.id)).toList();
    final before = data.clashes.where((cl) => cl.batchIds.contains(batch.id)).length;
    final s = hhmmToMin(start.value), e = hhmmToMin(end.value);
    final timeError = start.value.isNotEmpty && end.value.isNotEmpty && (s == null || e == null || e <= s) ? 'End must be after start' : null;
    final previewData = TimetableData(batches: [for (final b in data.batches) b.id == batch.id ? edited : b], rooms: data.rooms, tutorNames: data.tutorNames, ready: data.ready);

    Future<void> save() async {
      if (timeError != null) return;
      if (days.value.isNotEmpty && start.value.isEmpty) {
        toast.error('Add a start time', 'Classes need a time to appear on the timetable.');
        return;
      }
      saving.value = true;
      try {
        await supabase.from('batches').update({
          'schedule': buildBatchSchedule(days.value, start.value, end.value),
          if (data.ready) 'room_id': room.value.isEmpty ? null : room.value,
        }).eq('id', batch.id);
        toast.success('${batch.name} updated', after.isEmpty ? 'No clashes for this batch.' : '${after.length} clash${after.length == 1 ? '' : 'es'} still to sort out.');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error('Could not save the timetable', errorMessage(err));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        const FieldLabel('Class days'),
        Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [
          for (final d in kWeekdays)
            AppChip(
              label: _dayShort(d),
              selected: days.value.contains(d),
              onTap: () => days.value = days.value.contains(d) ? ({...days.value}..remove(d)) : {...days.value, d},
            ),
        ]),
        Row(spacing: Spacing.md, children: [
          Expanded(child: DateField(label: 'Starts', mode: DateFieldMode.time, value: start.value, onChanged: (v) => start.value = v)),
          Expanded(child: DateField(label: 'Ends', mode: DateFieldMode.time, value: end.value, error: timeError, onChanged: (v) => end.value = v)),
        ]),
        if (data.ready)
          AppSelect<String>(
            label: 'Room',
            value: room.value,
            options: [
              const SelectOption(value: '', label: 'No room'),
              for (final r in data.rooms) SelectOption(value: r.id, label: r.name, description: r.capacity == null ? null : '${r.capacity} seats'),
            ],
            onChanged: (v) => room.value = v,
            hint: data.rooms.isEmpty ? 'Add rooms from the door icon on the Timetable' : null,
          ),
        AppCard(
          color: after.isEmpty ? c.success.withValues(alpha: 0.08) : c.destructive.withValues(alpha: 0.08),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xs,
            children: [
              Row(spacing: Spacing.sm, children: [
                Icon(after.isEmpty ? LucideIcons.circleCheck : LucideIcons.triangleAlert, size: 16, color: after.isEmpty ? c.success : c.destructive),
                Expanded(
                  child: AppText(
                    after.isEmpty ? (before > 0 ? 'This fixes all $before clash${before == 1 ? '' : 'es'}' : 'No clashes') : '${after.length} clash${after.length == 1 ? '' : 'es'} with these settings',
                    variant: TextVariant.label,
                  ),
                ),
              ]),
              for (final cl in after.take(3)) AppText(clashText(cl, previewData), variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
            ],
          ),
        ),
        AppButton(title: 'Save', fullWidth: true, loading: saving.value, disabled: timeError != null, onPressed: save),
      ],
    );
  }
}

/// Rooms: add, rename, change seats, remove.
class RoomsSheet extends HookConsumerWidget {
  final List<Room> rooms;
  final List<TtBatch> batches;
  const RoomsSheet({super.key, required this.rooms, required this.batches});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final list = useState(rooms);
    final editing = useState<Room?>(null);
    final name = useTextEditingController();
    final seats = useTextEditingController();
    final busy = useState(false);

    void startEdit(Room? r) {
      editing.value = r;
      name.text = r?.name ?? '';
      seats.text = r?.capacity?.toString() ?? '';
    }

    Future<void> save() async {
      final n = name.text.trim();
      final cap = seats.text.trim().isEmpty ? null : int.tryParse(seats.text.trim());
      if (n.isEmpty) {
        toast.error('Name the room');
        return;
      }
      if (seats.text.trim().isNotEmpty && (cap == null || cap < 1 || cap > 1000)) {
        toast.error('Seats must be a number between 1 and 1000');
        return;
      }
      busy.value = true;
      try {
        final r = editing.value;
        final row = r == null
            ? await supabase.from('rooms').insert({'name': n, 'capacity': cap}).select('id, name, capacity').single()
            : await supabase.from('rooms').update({'name': n, 'capacity': cap}).eq('id', r.id).select('id, name, capacity').single();
        final saved = Room('${row['id']}', '${row['name']}', (row['capacity'] as num?)?.toInt());
        list.value = [for (final x in list.value) if (x.id != saved.id) x, saved]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        toast.success(r == null ? 'Room added' : 'Room updated', saved.name);
        startEdit(null);
      } catch (e) {
        toast.error('Could not save the room', errorMessage(e).contains('duplicate') ? 'A room with this name already exists.' : errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    Future<void> remove(Room r) async {
      final used = batches.where((b) => b.roomId == r.id).length;
      if (!await confirm(context, 'Remove ${r.name}?${used > 0 ? ' $used batch${used == 1 ? '' : 'es'} will have no room.' : ''}', title: 'Remove room', confirmLabel: 'Remove', destructive: true)) return;
      try {
        await supabase.from('rooms').delete().eq('id', r.id);
        list.value = [for (final x in list.value) if (x.id != r.id) x];
        toast.success('Room removed');
      } catch (e) {
        toast.error('Could not remove the room', errorMessage(e));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        if (list.value.isEmpty) const AppText('No rooms yet. Add the rooms you teach in to catch double bookings.', variant: TextVariant.caption, tone: TextTone.muted),
        for (final r in list.value)
          Row(spacing: Spacing.sm, children: [
            Icon(LucideIcons.doorOpen, size: 18, color: c.mutedForeground),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AppText(r.name, variant: TextVariant.label, maxLines: 1),
                AppText(
                  '${r.capacity == null ? 'Seats not set' : '${r.capacity} seats'} · ${batches.where((b) => b.roomId == r.id).length} batches',
                  variant: TextVariant.caption,
                  tone: TextTone.muted,
                  maxLines: 1,
                ),
              ]),
            ),
            AppIconButton(icon: const Icon(LucideIcons.pencil, size: 16), accessibilityLabel: 'Edit ${r.name}', onPressed: () => startEdit(r)),
            AppIconButton(icon: Icon(LucideIcons.trash2, size: 16, color: c.destructive), accessibilityLabel: 'Remove ${r.name}', onPressed: () => remove(r)),
          ]),
        const AppDivider(),
        AppText(editing.value == null ? 'Add a room' : 'Edit ${editing.value!.name}', variant: TextVariant.label),
        AppInput(label: 'Name', controller: name, maxLength: 60),
        AppInput(label: 'Seats (optional)', controller: seats, keyboardType: TextInputType.number),
        Row(spacing: Spacing.sm, children: [
          if (editing.value != null) Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.ghost, onPressed: () => startEdit(null))),
          Expanded(child: AppButton(title: editing.value == null ? 'Add room' : 'Save room', loading: busy.value, onPressed: save)),
        ]),
      ],
    );
  }
}

/// Upserts the batch's `tuition_timings` row for one date (the per-date override the calendars and attendance read).
Future<void> upsertBatchTiming(String batchId, String date, Map<String, dynamic> fields, String? uid) async {
  final existing = await supabase.from('tuition_timings').select('id').eq('batch_id', batchId).eq('date', date).maybeSingle();
  final stamp = {'updated_by': uid, 'updated_at': DateTime.now().toUtc().toIso8601String()};
  if (existing != null) {
    await supabase.from('tuition_timings').update({...fields, ...stamp}).eq('id', '${existing['id']}');
  } else {
    await supabase.from('tuition_timings').insert({'batch_id': batchId, 'date': date, ...fields, ...stamp, 'created_by': uid});
  }
}

/// Session fields for a one-off class time: before noon = the morning session, otherwise the evening one.
Map<String, dynamic> sessionFields(String start, String end, String note) {
  final morning = (hhmmToMin(start) ?? 0) < 12 * 60;
  return {
    'is_holiday': false,
    'holiday_reason': null,
    'morning_active': morning,
    'evening_active': !morning,
    if (morning) ...{'morning_start_time': start, 'morning_end_time': end, 'morning_notes': note} else ...{'evening_start_time': start, 'evening_end_time': end, 'evening_notes': note},
  };
}

/// Bulk reschedule: cancel or move ONE date of a batch (writes the per-date timing override) and tell the batch.
class RescheduleSheet extends HookConsumerWidget {
  final List<TtBatch> batches;
  final TtBatch? initial;
  const RescheduleSheet({super.key, required this.batches, this.initial});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider);
    final sorted = useMemoized(() => [...batches]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())), [batches]);
    final batchId = useState(initial?.id ?? sorted.first.id);
    final batch = sorted.firstWhere((b) => b.id == batchId.value, orElse: () => sorted.first);
    final date = useState(getTodayIST());
    final mode = useState('cancel');
    final newDate = useState(getTodayIST());
    final start = useState(batch.start);
    final end = useState(batch.end);
    final reason = useTextEditingController();
    final notify = useState(true);
    final saving = useState(false);
    useEffect(() {
      start.value = batch.start;
      end.value = batch.end;
      return null;
    }, [batchId.value]);

    final s = hhmmToMin(start.value), e = hhmmToMin(end.value);
    final timeError = mode.value == 'move' && (s == null || e == null || e <= s) ? 'Pick a start and an end after it' : null;

    Future<void> save() async {
      if (timeError != null) return;
      final why = reason.text.trim();
      final cancelReason = 'Class cancelled${why.isEmpty ? '' : ': $why'}';
      final when = formatDisplayDate(date.value, 'EEE, d MMM');
      final moved = mode.value == 'move';
      final sameDay = newDate.value == date.value;
      final summary = moved
          ? '${batch.name}: the $when class moves to ${sameDay ? '' : '${formatDisplayDate(newDate.value, 'EEE, d MMM')} '}${minTo12h(s!)}–${minTo12h(e!)}.'
          : '${batch.name}: the $when class is cancelled${why.isEmpty ? '' : ' ($why)'}.';
      if (!await confirm(context, '$summary${notify.value ? ' Students and parents of the batch get a notification.' : ''}', title: moved ? 'Move class' : 'Cancel class', confirmLabel: moved ? 'Move' : 'Cancel class')) return;
      saving.value = true;
      try {
        if (!moved || !sameDay) await upsertBatchTiming(batch.id, date.value, {'is_holiday': true, 'holiday_reason': moved ? 'Class moved to ${formatDisplayDate(newDate.value, 'd MMM')}' : cancelReason}, uid);
        if (moved) await upsertBatchTiming(batch.id, newDate.value, sessionFields(start.value, end.value, why.isEmpty ? 'Rescheduled class' : 'Rescheduled: $why'), uid);
        var notified = false;
        if (notify.value) {
          try {
            await api<Object?>('/api/notifications/send', method: 'POST', timeout: const Duration(seconds: 75), body: {
              'title': moved ? 'Class rescheduled' : 'Class cancelled',
              'message': summary,
              'recipients': 'batch:${batch.id}',
              'includeParents': true,
              'type': 'class',
              'priority': 'high',
            });
            notified = true;
          } catch (err) {
            toast.error('Saved, but the notification failed', errorMessage(err));
          }
        }
        toast.success(moved ? 'Class moved' : 'Class cancelled', notified ? 'The batch has been notified.' : summary);
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error('Could not update the class', errorMessage(err));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<String>(
          label: 'Batch',
          value: batchId.value,
          searchable: sorted.length > 8,
          options: [for (final b in sorted) SelectOption(value: b.id, label: b.name, description: b.scheduled ? '${b.days.map(_dayShort).join(', ')} · ${b.start}' : 'No weekly timing')],
          onChanged: (v) => batchId.value = v,
        ),
        DateField(label: 'Class date', value: date.value, minimumDate: DateTime.now().subtract(const Duration(days: 1)), onChanged: (v) {
          date.value = v;
          newDate.value = v;
        }),
        Segmented<String>(
          value: mode.value,
          options: const [SegmentOption(value: 'cancel', label: 'Cancel'), SegmentOption(value: 'move', label: 'Move')],
          onChanged: (v) => mode.value = v,
        ),
        if (mode.value == 'move') ...[
          DateField(label: 'New date', value: newDate.value, minimumDate: DateTime.now().subtract(const Duration(days: 1)), onChanged: (v) => newDate.value = v),
          Row(spacing: Spacing.md, children: [
            Expanded(child: DateField(label: 'Starts', mode: DateFieldMode.time, value: start.value, onChanged: (v) => start.value = v)),
            Expanded(child: DateField(label: 'Ends', mode: DateFieldMode.time, value: end.value, error: timeError, onChanged: (v) => end.value = v)),
          ]),
        ],
        AppInput(label: 'Reason (shown to students)', controller: reason, maxLength: 120),
        Row(children: [
          const Expanded(child: AppText('Notify students & parents', variant: TextVariant.label)),
          Switch.adaptive(value: notify.value, onChanged: (v) => notify.value = v),
        ]),
        AppButton(title: mode.value == 'move' ? 'Move class' : 'Cancel class', fullWidth: true, variant: mode.value == 'move' ? ButtonVariant.primary : ButtonVariant.destructive, loading: saving.value, disabled: timeError != null, onPressed: save),
      ],
    );
  }
}
