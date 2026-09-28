import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart';
import '../../../lib/haptics.dart';
import '../../../lib/revision_quiz_api.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

/// Tutor side of the weekly revision quiz: pick batch, day and time once; the backend does the rest every week.
class RevisionQuizScheduleCard extends HookConsumerWidget {
  final List<({String id, String name})> batches;
  const RevisionQuizScheduleCard({super.key, required this.batches});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final ids = useMemoized(() => [for (final b in batches) b.id], [batches]);
    final res = useAsyncData<Map<String, RevisionSchedule>>(
      () => loadRevisionSchedules(ids),
      keys: [ids.join(',')],
      enabled: ids.isNotEmpty,
      refetchOnFocus: false, // a focus refetch would reset unsaved edits
    );
    final picked = useState<String?>(null);
    final batchId = ids.contains(picked.value) ? picked.value : ids.firstOrNull;
    // No row yet = feature off for that batch, shown with the defaults (Sunday 10:00, 20 min, 10 Qs).
    final saved = res.data?[batchId] ?? RevisionSchedule(batchId: batchId ?? '', enabled: false);

    final weekday = useState(saved.weekday);
    final time = useState(saved.timeIst);
    final duration = useState('${saved.durationMinutes}');
    final count = useState('${saved.questionCount}');
    final enabled = useState(saved.enabled);
    final saving = useState(false);
    useEffect(() {
      weekday.value = saved.weekday;
      time.value = saved.timeIst;
      duration.value = '${saved.durationMinutes}';
      count.value = '${saved.questionCount}';
      enabled.value = saved.enabled;
      return null;
    }, [batchId, res.data]);

    if (batchId == null) return const SizedBox.shrink();
    final unavailable = res.error != null && res.data == null;
    final dirty = weekday.value != saved.weekday ||
        time.value != saved.timeIst ||
        duration.value.trim() != '${saved.durationMinutes}' ||
        count.value.trim() != '${saved.questionCount}' ||
        enabled.value != saved.enabled;

    final next = enabled.value ? nextRevisionRun(weekday.value, time.value, DateTime.now()) : null;
    final preview = unavailable
        ? 'Needs the database update 20260929_revision_quizzes.sql. Ask the admin to apply it.'
        : !enabled.value
            ? 'Off · turn on to auto-create a revision quiz every week'
            : next == null
                ? 'Pick a time'
                : 'Next: ${formatDisplayDateIST(next, 'EEE, d MMM · h:mm a')}';

    Future<void> save() async {
      final d = int.tryParse(duration.value.trim());
      final n = int.tryParse(count.value.trim());
      if (d == null || d < 1 || d > 180) return toast.error('Time limit: 1–180 min');
      if (n == null || n < 1 || n > 50) return toast.error('Questions: 1–50');
      saving.value = true;
      try {
        await saveRevisionSchedule(RevisionSchedule(batchId: batchId, weekday: weekday.value, timeIst: time.value, durationMinutes: d, questionCount: n, enabled: enabled.value));
        haptics.successPattern();
        toast.success(enabled.value ? 'Weekly revision quiz scheduled' : 'Weekly revision quiz turned off');
        await res.refetch();
      } catch (e) {
        toast.error(errorMessage(e, 'Could not save schedule'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return RevisionScheduleForm(
      batches: batches,
      batchId: batchId,
      onBatch: (v) => picked.value = v,
      weekday: weekday.value,
      onWeekday: (v) => weekday.value = v,
      time: time.value,
      onTime: (v) => time.value = v,
      duration: duration.value,
      onDuration: (v) => duration.value = v,
      count: count.value,
      onCount: (v) => count.value = v,
      enabled: enabled.value,
      onEnabled: (v) => enabled.value = v,
      preview: preview,
      unavailable: unavailable,
      canSave: dirty && !unavailable,
      saving: saving.value,
      onSave: save,
    );
  }
}

/// Pure form (no fetching) so layout tests can pump it.
class RevisionScheduleForm extends ConsumerWidget {
  final List<({String id, String name})> batches;
  final String batchId;
  final ValueChanged<String> onBatch;
  final int weekday;
  final ValueChanged<int> onWeekday;
  final String time;
  final ValueChanged<String> onTime;
  final String duration;
  final ValueChanged<String> onDuration;
  final String count;
  final ValueChanged<String> onCount;
  final bool enabled;
  final ValueChanged<bool> onEnabled;
  final String preview;
  final bool unavailable;
  final bool canSave;
  final bool saving;
  final VoidCallback onSave;

  const RevisionScheduleForm({
    super.key,
    required this.batches,
    required this.batchId,
    required this.onBatch,
    required this.weekday,
    required this.onWeekday,
    required this.time,
    required this.onTime,
    required this.duration,
    required this.onDuration,
    required this.count,
    required this.onCount,
    required this.enabled,
    required this.onEnabled,
    required this.preview,
    this.unavailable = false,
    this.canSave = false,
    this.saving = false,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final off = unavailable || saving;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.calendarClock, size: 20, color: Palette.violet[600]),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    const AppText('Weekly revision quiz', variant: TextVariant.subheading),
                    AppText(preview, variant: TextVariant.small, color: unavailable ? Palette.amber[600] : c.mutedForeground),
                  ],
                ),
              ),
              Semantics(label: 'Weekly revision quiz', child: Switch.adaptive(value: enabled, onChanged: off ? null : onEnabled, activeTrackColor: c.primary)),
            ],
          ),
          if (batches.length > 1)
            AppSelect<String>(
              label: 'Batch',
              value: batchId,
              disabled: saving,
              options: [for (final b in batches) SelectOption(value: b.id, label: b.name)],
              onChanged: onBatch,
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: AppSelect<int>(
                  label: 'Day',
                  value: weekday,
                  disabled: off,
                  options: [for (var i = 0; i < 7; i++) SelectOption(value: i, label: revisionWeekdays[i])],
                  onChanged: onWeekday,
                ),
              ),
              Expanded(child: DateField(label: 'Time (IST)', value: time, mode: DateFieldMode.time, disabled: off, onChanged: onTime)),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: AppInput(
                  label: 'Time limit',
                  value: duration,
                  onChanged: onDuration,
                  enabled: !off,
                  keyboardType: TextInputType.number,
                  right: const AppText('min', variant: TextVariant.small, tone: TextTone.muted),
                ),
              ),
              Expanded(
                child: AppInput(
                  label: 'Questions',
                  value: count,
                  onChanged: onCount,
                  enabled: !off,
                  keyboardType: TextInputType.number,
                  right: const AppText('Qs', variant: TextVariant.small, tone: TextTone.muted),
                ),
              ),
            ],
          ),
          const AppText(
            "Each student gets their own quiz from last week's wrong or skipped questions, topped up with random past-week questions. Scores appear in Results.",
            variant: TextVariant.small,
            tone: TextTone.muted,
          ),
          AppButton(
            title: 'Save schedule',
            onPressed: onSave,
            disabled: !canSave,
            loading: saving,
            icon: const Icon(LucideIcons.check, size: 16, color: Palette.white),
            color: Palette.violet[600],
          ),
        ],
      ),
    );
  }
}
