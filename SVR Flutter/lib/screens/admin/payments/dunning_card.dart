import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/confirm.dart';
import '../../../lib/haptics.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'finance_math.dart';
import 'finance_widgets.dart';
import 'payments_common.dart';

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
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'beforeDue': beforeDue,
    'dueDay': dueDay,
    'overdueWeekly': overdueWeekly,
    if (lastRunDate != null) 'lastRunDate': lastRunDate,
  };
  Dunning patch(Map<String, bool> p) => Dunning(
    enabled: p['enabled'] ?? enabled,
    beforeDue: p['beforeDue'] ?? beforeDue,
    dueDay: p['dueDay'] ?? dueDay,
    overdueWeekly: p['overdueWeekly'] ?? overdueWeekly,
    lastRunDate: lastRunDate,
  );
  bool stage(String key) => switch (key) {
    'beforeDue' => beforeDue,
    'dueDay' => dueDay,
    _ => overdueWeekly,
  };
}

const _stages = [
  (key: 'beforeDue', label: '3 days before the due date'),
  (key: 'dueDay', label: 'On the due date'),
  (key: 'overdueWeekly', label: 'Every 7 days while overdue'),
];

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

int _n(Object? v) => v is num ? v.toInt() : 0;

/// One-line summary of a `runFeeDunning` response (POST /api/admin/engagement {job:'dunning'}).
String dunningSummary(Map<String, dynamic> r) {
  if (r['skipped'] == true) return (r['reason'] as String?) ?? 'Nothing to send';
  final st = r['stages'] is Map ? r['stages'] as Map : const {};
  final parts = [
    'Reminded ${_n(r['studentsReminded'])} student(s)',
    '${_n(st['upcoming'])} upcoming · ${_n(st['due'])} due today · ${_n(st['overdue'])} overdue',
    '${_n(r['notifications'])} alerts, ${_n(r['pushSent'])} push delivered',
    if (r['stoppedEarly'] == true) '${_n(r['remaining'])} left (time limit) — run again',
  ];
  return parts.join('\n');
}

/// Summary + whether it worked, for a `runPaymentReminderDispatch` response (POST /api/admin/payments/reminders).
({String text, bool ok}) reminderSummary(Map<String, dynamic> r) {
  if (r['skipped'] == true) {
    return (text: (r['reason'] as String?)?.isNotEmpty == true ? r['reason'] as String : 'No unpaid students found for reminders', ok: true);
  }
  final sent = _n(r['sentEmails']), marked = _n(r['remindersMarked']), failed = _n(r['failedEmails']);
  if (sent <= 0) {
    final failures = r['failures'];
    final reason = failures is List && failures.isNotEmpty && failures.first is Map ? (failures.first as Map)['reason'] as String? : null;
    return (text: 'No reminder emails were accepted by the mail server.${nz(reason) ? ' $reason' : ''}', ok: false);
  }
  final more = r['stoppedForLimit'] == true ? '\n${_n(r['remaining'])} left (mail limit) — the 11th/12th runs resume them' : '';
  if (failed > 0) return (text: 'Partial: $sent accepted, $failed failed, $marked record(s) covered.$more', ok: true);
  return (text: '$sent email(s) sent for $marked unpaid record(s).$more', ok: true);
}

/// One reminder-email run at a time across the whole app (header icon + dunning card): a double tap or both buttons
/// used to send every family two emails.
bool _emailRunInFlight = false;

/// Confirm, then POST /api/admin/payments/reminders. Returns the summary shown (null when cancelled / failed / busy).
Future<String?> sendReminderEmails(BuildContext context, ToastApi toast) async {
  if (_emailRunInFlight) return null;
  _emailRunInFlight = true;
  try {
    if (!await confirm(
      context,
      'Email a fee reminder now to every active student (and linked parent) whose fee for this month is unpaid — even if they were already reminded. Gmail sends about one email a second, so a large centre can take a minute.',
      title: 'Send reminder emails',
      confirmLabel: 'Send now',
    )) {
      return null;
    }
    // The server mails sequentially (up to 60 s): allow it to finish instead of failing at 30 s and inviting a resend.
    final r = await api<Map<String, dynamic>?>('/api/admin/payments/reminders', method: 'POST', timeout: const Duration(seconds: 75)) ?? const {};
    final s = reminderSummary(r);
    if (s.ok) {
      haptics.successPattern();
      toast.success('Reminder emails', s.text);
    } else {
      toast.error(s.text);
    }
    return s.text;
  } catch (err) {
    final timedOut = isNetworkError(err) && err is! ApiError;
    toast.error(
      timedOut ? 'Still sending on the server' : (err is ApiError && err.message.isNotEmpty ? err.message : 'Failed to send payment reminders'),
      timedOut ? 'Do not resend yet — check again in a few minutes.' : null,
    );
    return null;
  } finally {
    _emailRunInFlight = false;
  }
}

/// "Automatic Fee Reminders": schedule, stage toggles, run-now actions and who is overdue right now.
class DunningCard extends HookConsumerWidget {
  final AsyncData<Dunning> dun;

  /// Overdue ageing from the payments the screen already holds (finance_math `ageOverdue`); null hides the preview.
  final List<AgeBucket>? ageing;
  final String Function(String studentId)? nameOf;

  /// Opens the transactions list filtered to one ageing bucket.
  final void Function(int bucket)? onOpenBucket;
  const DunningCard({super.key, required this.dun, this.ageing, this.nameOf, this.onOpenBucket});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final running = useState<String?>(null); // 'dunning' | 'emails'
    // Synchronous lock: two taps inside one frame both saw running == null and sent twice.
    final lock = useRef(false);
    final result = useState<({String title, String text})?>(null);
    final openBucket = useState<int?>(null);
    final d = dun.data;
    final next = nextReminderRuns(DateTime.now(), dunningLastRunDate: d?.lastRunDate);
    String when(DateTime ist) => DateFormat('EEE d MMM, h:mm a').format(ist).replaceAll('AM', 'am').replaceAll('PM', 'pm');

    Future<void> save(Map<String, bool> patch) async {
      final prev = d;
      final next = (d ?? const Dunning()).patch(patch);
      dun.setData((_) => next);
      haptics.selection();
      try {
        await supabase.from('chat_settings').upsert({
          'setting_key': dunningKey,
          'setting_value': next.toJson(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }, onConflict: 'setting_key');
      } catch (e) {
        dun.setData((_) => prev);
        toast.error('Could not save reminder settings', errorMessage(e));
      }
    }

    Future<void> runDunning() async {
      if (lock.value) return;
      lock.value = true;
      try {
        if (!await confirm(
          context,
          'Send a push + in-app fee reminder now to every student with a pending fee that is due within 3 days or already overdue, and to their linked parents. '
          'Months with no pending fee entry are not included — use the WhatsApp reminder in the dues ledger for those.',
          title: 'Run dunning now',
          confirmLabel: 'Send now',
        )) {
          return;
        }
        if (!context.mounted) return;
        running.value = 'dunning';
        final r = await api<Map<String, dynamic>?>('/api/admin/engagement', body: {'job': 'dunning'}, timeout: const Duration(seconds: 75)) ?? const {};
        if (r['success'] == false) throw ApiError(500, (r['error'] as String?) ?? 'Failed to send fee reminders');
        final text = dunningSummary(r);
        if (context.mounted) result.value = (title: 'Dunning run', text: text);
        haptics.successPattern();
        toast.success('Fee reminders sent', text.split('\n').first);
      } catch (err) {
        final timedOut = isNetworkError(err) && err is! ApiError;
        toast.error(
          timedOut ? 'Still sending on the server' : (err is ApiError && err.message.isNotEmpty ? err.message : 'Failed to send fee reminders'),
          timedOut ? 'Families already reminded today are skipped, so it is safe to check again later.' : null,
        );
      } finally {
        lock.value = false;
        if (context.mounted) running.value = null;
      }
    }

    Future<void> runEmails() async {
      if (lock.value) return;
      lock.value = true;
      running.value = 'emails';
      final text = await sendReminderEmails(context, toast);
      lock.value = false;
      if (!context.mounted) return;
      running.value = null;
      if (text != null) result.value = (title: 'Reminder emails', text: text);
    }

    Widget scheduleLine(IconData icon, String title, String detail, String nextText) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.sm,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: c.mutedForeground),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(title, variant: TextVariant.label, fontWeight: FontWeight.w700),
              AppText(detail, variant: TextVariant.caption, tone: TextTone.muted),
              AppText(nextText, variant: TextVariant.caption, color: c.primary, style: tabularStyle),
            ],
          ),
        ),
      ],
    );

    final buckets = ageing;
    final shown = openBucket.value == null || buckets == null ? null : buckets[openBucket.value!];

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          CardHeader(
            title: 'Automatic Fee Reminders',
            subtitle: 'Push + in-app alert with a 1-tap UPI pay link',
            right: Semantics(
              label: 'Automatic fee reminders',
              child: Switch.adaptive(value: d?.enabled ?? false, onChanged: d == null ? null : (v) => save({'enabled': v})),
            ),
          ),
          scheduleLine(
            LucideIcons.bellRing,
            'Fee dunning · daily 9:00 am IST',
            'Push + in-app alert to students and linked parents at each enabled stage below',
            d?.enabled == false ? 'Paused — turn on to resume' : 'Next: ${when(next.dunning)}',
          ),
          scheduleLine(
            LucideIcons.mail,
            'Reminder emails · 10th–12th, 8:30 am IST',
            'Monthly email for unpaid fees; the 11th and 12th only resume what the 10th could not send',
            'Next: ${when(next.emails)}',
          ),
          for (final st in _stages)
            Row(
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
          AppText(
            d?.lastRunDate != null ? 'Last automatic dunning run: ${d!.lastRunDate}' : 'Automatic dunning has not run yet',
            variant: TextVariant.small,
            tone: TextTone.muted,
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppButton(
                title: running.value == 'dunning' ? 'Sending...' : 'Run dunning now',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: running.value != null ? null : runDunning,
                loading: running.value == 'dunning',
                icon: Icon(LucideIcons.bellRing, size: 14, color: c.foreground),
              ),
              AppButton(
                title: running.value == 'emails' ? 'Sending...' : 'Send reminders now',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: running.value != null ? null : runEmails,
                loading: running.value == 'emails',
                icon: Icon(LucideIcons.sendHorizontal, size: 14, color: c.foreground),
              ),
            ],
          ),
          if (result.value != null)
            SummaryBox(
              color: c.muted,
              borderColor: c.border,
              children: [
                AppText(result.value!.title, variant: TextVariant.small, fontWeight: FontWeight.w700),
                AppText(result.value!.text, variant: TextVariant.caption, style: tabularStyle),
              ],
            ),
          if (buckets != null) ...[
            const AppText('Overdue right now', variant: TextVariant.label, fontWeight: FontWeight.w700),
            if (buckets.every((b) => b.count == 0))
              const AppText('No pending fee is past its due date.', variant: TextVariant.small, tone: TextTone.muted)
            else ...[
              AgeingBuckets(buckets: buckets, selected: openBucket.value, onTap: (i) => openBucket.value = openBucket.value == i ? null : i),
              if (shown != null) ...[
                for (final s in shown.students.take(8))
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: AppText(nameOf?.call(s.studentId) ?? 'Student', variant: TextVariant.small, maxLines: 1)),
                        AppText('${s.maxDays}d', variant: TextVariant.caption, tone: TextTone.muted, style: tabularStyle),
                        AppText(rupees(s.amount), variant: TextVariant.small, fontWeight: FontWeight.w700, style: tabularStyle),
                      ],
                    ),
                  ),
                if (shown.students.isEmpty) const AppText('Nobody in this bucket.', variant: TextVariant.small, tone: TextTone.muted),
                if (onOpenBucket != null && shown.count > 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppButton(
                      title: shown.students.length > 8 ? 'View all ${shown.students.length} in transactions' : 'View in transactions',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.ghost,
                      onPressed: () => onOpenBucket!(openBucket.value!),
                    ),
                  ),
              ],
            ],
          ],
        ],
      ),
    );
  }
}
