import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show addDaysIST, formatDisplayDate, getTodayIST;
import '../../../lib/holidays.dart';
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/check_row.dart';

const _migration = '20261006_admin_control.sql';

typedef _HolidayData = ({List<Holiday> holidays, Map<String, String> batches});

Future<_HolidayData> _load() async {
  final res = await Future.wait([
    supabase.from('holidays').select('id, date, name, applies_to, batch_ids, notified_at').gte('date', addDaysIST(-90)).order('date').limit(300),
    supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(1000),
  ]);
  return (holidays: [for (final h in res[0]) Holiday.fromJson(h)], batches: {for (final b in res[1]) '${b['id']}': '${b['name'] ?? 'Batch'}'});
}

/// Push + in-app notice to everyone the holiday affects (students + parents; tutors too for centre-wide ones).
Future<void> notifyHoliday(Holiday h, Map<String, String> batchNames) async {
  final when = formatDisplayDate(h.date, 'EEEE, d MMM');
  final who = h.centreWide ? 'SVR Tuition is closed' : 'No class for ${h.batchIds.map((b) => batchNames[b] ?? 'your batch').join(', ')}';
  await api<Object?>('/api/notifications/send', method: 'POST', timeout: const Duration(seconds: 75), body: {
    'title': 'Holiday: ${h.name}',
    'message': '$who on $when (${h.name}).',
    'recipients': h.centreWide ? ['all', 'role:tutor'] : [for (final b in h.batchIds) 'batch:$b'],
    'includeParents': true,
    'type': 'class',
    'priority': 'high',
  });
  await supabase.from('holidays').update({'notified_at': DateTime.now().toUtc().toIso8601String()}).eq('id', h.id);
}

/// Admin › Timetable › Holidays: the centre's holiday calendar. Each holiday also marks the day as a holiday in Daily
/// Timings (database trigger), so dashboards, calendars and attendance show it.
class HolidaysScreen extends HookConsumerWidget {
  const HolidaysScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final data = useAsyncData(_load);
    final busyId = useState<String?>(null);
    final today = getTodayIST();

    Future<void> add() async {
      final d = data.data;
      if (d == null) return;
      final saved = await showAppSheet<bool>(context, title: 'Add holiday', builder: (_) => _HolidayForm(batches: d.batches));
      if (saved == true) await data.refetch();
    }

    Future<void> notify(Holiday h) async {
      final d = data.data;
      if (d == null || busyId.value != null) return;
      if (!await confirm(context, 'Send "${h.name}" (${formatDisplayDate(h.date)}) to ${h.centreWide ? 'every student, parent and tutor' : 'the students and parents of the chosen batches'}?', title: 'Notify', confirmLabel: 'Send')) return;
      busyId.value = h.id;
      try {
        await notifyHoliday(h, d.batches);
        toast.success('Holiday announced', h.name);
        await data.refetch();
      } catch (e) {
        toast.error('Could not send the notice', errorMessage(e));
      } finally {
        if (context.mounted) busyId.value = null;
      }
    }

    Future<void> remove(Holiday h) async {
      if (busyId.value != null) return;
      if (!await confirm(context, 'Delete "${h.name}" on ${formatDisplayDate(h.date)}? Classes run as usual that day.${h.notifiedAt != null ? ' People already notified are not told automatically.' : ''}',
          title: 'Delete holiday', confirmLabel: 'Delete', destructive: true)) {
        return;
      }
      busyId.value = h.id;
      try {
        await supabase.from('holidays').delete().eq('id', h.id);
        toast.success('Holiday deleted', h.name);
        await data.refetch();
      } catch (e) {
        toast.error('Could not delete the holiday', errorMessage(e));
      } finally {
        if (context.mounted) busyId.value = null;
      }
    }

    Widget body;
    if (data.error != null && isMissingSchema(data.error)) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: SetupNeededState(migration: _migration, feature: 'Holidays', onRetry: data.refetch));
    } else if (data.data == null) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: data.error != null ? ErrorState(error: data.error, onRetry: data.refetch) : const SkeletonList());
    } else {
      final d = data.data!;
      final upcoming = d.holidays.where((h) => h.date.compareTo(today) >= 0).toList();
      final past = d.holidays.where((h) => h.date.compareTo(today) < 0).toList().reversed.toList();
      final rows = <Object>[
        if (upcoming.isEmpty) 'empty',
        ...upcoming,
        if (past.isNotEmpty) 'Past 90 days',
        ...past,
      ];
      body = RefreshIndicator(
        onRefresh: data.refresh,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
          itemCount: rows.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: Spacing.md),
                child: AppButton(title: 'Add holiday', icon: const Icon(LucideIcons.plus, size: 16), fullWidth: true, onPressed: add),
              );
            }
            final r = rows[i - 1];
            if (r == 'empty') {
              return const EmptyState(title: 'No upcoming holidays', description: 'Add festival and exam breaks so classes, attendance and parents stay in sync.', icon: Icon(LucideIcons.palmtree, size: 26));
            }
            if (r is String) return SectionHeader(title: r, margin: const EdgeInsets.only(top: Spacing.md, bottom: Spacing.sm));
            final h = r as Holiday;
            final isPast = h.date.compareTo(today) < 0;
            return Padding(
              padding: const EdgeInsets.only(bottom: Spacing.sm),
              child: AppCard(
                child: Row(
                  spacing: Spacing.md,
                  children: [
                    Container(
                      width: 48,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(color: c.primary.withValues(alpha: isPast ? 0.06 : 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                      child: Column(children: [
                        AppText(formatDisplayDate(h.date, 'd'), variant: TextVariant.heading, maxLines: 1),
                        AppText(formatDisplayDate(h.date, 'MMM'), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                      ]),
                    ),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                        AppText(h.name, variant: TextVariant.subheading, maxLines: 2),
                        AppText(
                          '${formatDisplayDate(h.date, 'EEEE')} · ${h.centreWide ? 'Whole centre' : h.batchIds.map((b) => d.batches[b] ?? 'Old batch').join(', ')}',
                          variant: TextVariant.caption,
                          tone: TextTone.muted,
                          maxLines: 2,
                        ),
                        if (h.notifiedAt != null) const AppBadge(label: 'Notified', tone: BadgeTone.success),
                      ]),
                    ),
                    if (!isPast && h.notifiedAt == null)
                      AppIconButton(icon: const Icon(LucideIcons.bellRing, size: 18), accessibilityLabel: 'Notify everyone about ${h.name}', onPressed: busyId.value == null ? () => notify(h) : null),
                    if (!isPast)
                      AppIconButton(icon: Icon(LucideIcons.trash2, size: 18, color: c.destructive), accessibilityLabel: 'Delete ${h.name}', onPressed: busyId.value == null ? () => remove(h) : null),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }
    return Scaffold(appBar: stackAppBar(context, ref, 'Holidays'), body: body);
  }
}

class _HolidayForm extends HookConsumerWidget {
  final Map<String, String> batches;
  const _HolidayForm({required this.batches});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final date = useState(addDaysIST(1));
    final name = useTextEditingController();
    final scope = useState('all');
    final chosen = useState<Set<String>>({});
    final notify = useState(true);
    final saving = useState(false);

    Future<void> save() async {
      final n = name.text.trim();
      if (n.isEmpty) {
        toast.error('Name the holiday', 'For example "Diwali" or "Exam break".');
        return;
      }
      if (scope.value == 'batches' && chosen.value.isEmpty) {
        toast.error('Pick at least one batch');
        return;
      }
      if (notify.value &&
          !await confirm(context, 'Save "$n" and notify ${scope.value == 'all' ? 'every student, parent and tutor' : 'the chosen batches'} now?', title: 'Add holiday', confirmLabel: 'Save & notify')) {
        return;
      }
      saving.value = true;
      try {
        final row = await supabase
            .from('holidays')
            .insert({'date': date.value, 'name': n, 'applies_to': scope.value, 'batch_ids': scope.value == 'all' ? <String>[] : chosen.value.toList()})
            .select('id, date, name, applies_to, batch_ids, notified_at')
            .single();
        var msg = 'Marked as a holiday in Daily Timings too.';
        if (notify.value) {
          try {
            await notifyHoliday(Holiday.fromJson(row), batches);
            msg = 'Everyone affected has been notified.';
          } catch (e) {
            toast.error('Saved, but the notice failed', errorMessage(e));
          }
        }
        toast.success('Holiday added', msg);
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error('Could not add the holiday', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        DateField(label: 'Date', value: date.value, minimumDate: DateTime.now().subtract(const Duration(days: 1)), onChanged: (v) => date.value = v),
        AppInput(label: 'Name', controller: name, maxLength: 80, required: true),
        Segmented<String>(
          value: scope.value,
          options: const [SegmentOption(value: 'all', label: 'Whole centre'), SegmentOption(value: 'batches', label: 'Some batches')],
          onChanged: (v) => scope.value = v,
        ),
        if (scope.value == 'batches')
          Column(spacing: Spacing.xs, children: [
            for (final e in batches.entries)
              CheckRow(
                compact: true,
                title: e.value,
                checked: chosen.value.contains(e.key),
                onToggle: () => chosen.value = chosen.value.contains(e.key) ? ({...chosen.value}..remove(e.key)) : {...chosen.value, e.key},
              ),
          ]),
        Row(children: [
          const Expanded(child: AppText('Notify everyone affected (app + push)', variant: TextVariant.label)),
          Switch.adaptive(value: notify.value, onChanged: (v) => notify.value = v),
        ]),
        AppButton(title: notify.value ? 'Save & notify' : 'Save holiday', fullWidth: true, loading: saving.value, onPressed: save),
      ],
    );
  }
}
