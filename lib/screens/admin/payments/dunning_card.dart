import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/confirm.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

const dunningKey = 'fee_dunning';

/// `chat_settings.fee_dunning` value (RN `Dunning`).
class Dunning {
  final bool enabled, beforeDue, dueDay, overdueWeekly;
  final String? lastRunDate;
  const Dunning({this.enabled = true, this.beforeDue = true, this.dueDay = true, this.overdueWeekly = true, this.lastRunDate});

  /// `{ ...DUNNING_DEFAULT, ...row }`
  factory Dunning.fromJson(Object? j) {
    final m = j is Map ? j : const {};
    return Dunning(
      enabled: (m['enabled'] as bool?) ?? true,
      beforeDue: (m['beforeDue'] as bool?) ?? true,
      dueDay: (m['dueDay'] as bool?) ?? true,
      overdueWeekly: (m['overdueWeekly'] as bool?) ?? true,
      lastRunDate: m['lastRunDate'] as String?,
    );
  }
  Map<String, dynamic> toJson() => {'enabled': enabled, 'beforeDue': beforeDue, 'dueDay': dueDay, 'overdueWeekly': overdueWeekly, if (lastRunDate != null) 'lastRunDate': lastRunDate};
  Dunning patch(Map<String, bool> p) =>
      Dunning(enabled: p['enabled'] ?? enabled, beforeDue: p['beforeDue'] ?? beforeDue, dueDay: p['dueDay'] ?? dueDay, overdueWeekly: p['overdueWeekly'] ?? overdueWeekly, lastRunDate: lastRunDate);
  bool stage(String key) => switch (key) {
    'beforeDue' => beforeDue,
    'dueDay' => dueDay,
    _ => overdueWeekly,
  };
}

const _stages = [(key: 'beforeDue', label: '3 days before the due date'), (key: 'dueDay', label: 'On the due date'), (key: 'overdueWeekly', label: 'Every 7 days while overdue')];

/// Hook for the screen: `chat_settings.fee_dunning` with the RN cache key.
AsyncData<Dunning> useDunning() => useAsyncData<Dunning>(
  () async {
    final row = await supabase.from('chat_settings').select('setting_value').eq('setting_key', dunningKey).maybeSingle();
    return Dunning.fromJson(row?['setting_value']);
  },
  cacheKey: 'admin-fee-dunning',
  decode: Dunning.fromJson,
  encode: (v) => v.toJson(),
);

/// "Automatic Fee Reminders" card (RN dunning card in the All Transactions view).
class DunningCard extends HookConsumerWidget {
  final AsyncData<Dunning> dun;
  const DunningCard({super.key, required this.dun});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final running = useState(false);
    final d = dun.data;

    Future<void> save(Map<String, bool> patch) async {
      final next = (d ?? const Dunning()).patch(patch);
      dun.setData((_) => next);
      try {
        await supabase.from('chat_settings').upsert({'setting_key': dunningKey, 'setting_value': next.toJson(), 'updated_at': DateTime.now().toUtc().toIso8601String()}, onConflict: 'setting_key');
      } catch (e) {
        toast.error('Could not save reminder settings', errorMessage(e));
        await dun.refetch();
      }
    }

    Future<void> runNow() async {
      if (!await confirm(
        context,
        'Send fee reminders now to every student whose fee is due within 3 days or overdue? Linked parents are included.',
        title: 'Send fee reminders',
        confirmLabel: 'Send now',
      )) {
        return;
      }
      running.value = true;
      try {
        final r = await api<Map<String, dynamic>?>('/api/admin/engagement', body: {'job': 'dunning'});
        toast.success('Reminded ${r?['studentsReminded'] ?? 0} student(s): ${r?['notifications'] ?? 0} alerts, ${r?['pushSent'] ?? 0} push delivered');
      } catch (err) {
        toast.error(err is ApiError && err.message.isNotEmpty ? err.message : 'Failed to send fee reminders');
      } finally {
        running.value = false;
      }
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          CardHeader(
            title: 'Automatic Fee Reminders',
            subtitle: 'Push + in-app alert with a 1-tap UPI pay link, daily 9 AM',
            right: Semantics(
              label: 'Automatic fee reminders',
              child: Switch.adaptive(value: d?.enabled ?? false, onChanged: d == null ? null : (v) => save({'enabled': v})),
            ),
          ),
          for (final st in _stages)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: Spacing.sm,
              children: [
                Expanded(
                  child: AppText(st.label, variant: TextVariant.caption, tone: d?.enabled == true ? TextTone.defaultTone : TextTone.muted),
                ),
                Semantics(
                  label: st.label,
                  child: Switch.adaptive(value: d?.stage(st.key) ?? false, onChanged: d?.enabled != true ? null : (v) => save({st.key: v})),
                ),
              ],
            ),
          if (dun.error != null && d == null) const AppText('Could not load reminder settings.', variant: TextVariant.small, tone: TextTone.destructive),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: AppText(d?.lastRunDate != null ? 'Last automatic run: ${d!.lastRunDate}' : 'Automatic run has not happened yet', variant: TextVariant.small, tone: TextTone.muted),
              ),
              AppButton(
                title: running.value ? 'Sending...' : 'Send now',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: runNow,
                loading: running.value,
                disabled: running.value,
                icon: Icon(LucideIcons.bellRing, size: 14, color: c.foreground),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
