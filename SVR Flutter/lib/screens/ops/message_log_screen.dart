import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ops_logic.dart';

BadgeTone messageStatusTone(String s) => switch (s) {
  'scheduled' => BadgeTone.info,
  'sending' => BadgeTone.warning,
  'sent' => BadgeTone.success,
  'failed' => BadgeTone.destructive,
  _ => BadgeTone.neutral,
};

String messageStatusLabel(String status, String repeat) => switch (status) {
  'scheduled' =>
    repeat == 'daily'
        ? 'Repeats daily'
        : repeat == 'weekly'
        ? 'Repeats weekly'
        : 'Scheduled',
  'sending' => 'Sending',
  'sent' => 'Sent',
  'failed' => 'Failed',
  'cancelled' => 'Cancelled',
  _ => status,
};

/// Delivery log of one message: who got it, push / email / WhatsApp status and who has read it in the app.
class MessageLogScreen extends HookConsumerWidget {
  final String messageId;
  final VoidCallback? onOpenWhatsAppQueue;
  const MessageLogScreen({super.key, required this.messageId, this.onOpenWhatsAppQueue});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final cancelling = useState(false);
    final q = useAsyncData<Map<String, dynamic>>(() => api<Map<String, dynamic>>('/api/messaging/messages/$messageId'), keys: [messageId]);
    final d = q.data;

    Future<void> cancel() async {
      final again = d?['message']?['repeat'] != 'none' ? ' again' : '';
      if (!await confirm(context, 'Stop this message? It will not be sent$again.', title: 'Cancel message', confirmLabel: 'Stop it', destructive: true)) return;
      cancelling.value = true;
      try {
        await api<Object?>('/api/messaging/messages/$messageId', method: 'PATCH', body: {'action': 'cancel'});
        toast.success('Message cancelled');
        await q.refetch();
      } catch (e) {
        toast.error('Could not cancel', errorMessage(e));
      } finally {
        if (context.mounted) cancelling.value = false;
      }
    }

    final Widget content;
    if (d == null) {
      content = q.error != null
          ? (isMissingSchema(q.error) ? SetupNeededState(migration: opsMigration, feature: 'Messaging', onRetry: q.refetch) : ErrorState(error: q.error, onRetry: q.refetch))
          : const SkeletonList(count: 4);
    } else {
      content = MessageLogView(data: d, cancelling: cancelling.value, onCancel: cancel, onOpenWhatsAppQueue: onOpenWhatsAppQueue);
    }
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Delivery log'),
      body: AppScreen(onRefresh: q.refresh, child: content),
    );
  }
}

/// The log itself (data from GET /api/messaging/messages/:id).
class MessageLogView extends HookConsumerWidget {
  final Map<String, dynamic> data;
  final bool cancelling;
  final VoidCallback onCancel;
  final VoidCallback? onOpenWhatsAppQueue;
  const MessageLogView({super.key, required this.data, required this.cancelling, required this.onCancel, this.onOpenWhatsAppQueue});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final d = data;
    final filter = useState('all');
    final rows = useMemoized(() {
      final all = [for (final r in (d['deliveries'] as List?) ?? const []) Map<String, dynamic>.from(r as Map)];
      return switch (filter.value) {
        'unread' => all.where((r) => r['read'] == false).toList(),
        'wa' => all.where((r) => r['wa'] == 'pending').toList(),
        'failed' => all.where((r) => r['push'] == 'failed' || r['email'] == 'failed').toList(),
        _ => all,
      };
    }, [d, filter.value]);
    final win = useWindowed(rows);

    final m = Map<String, dynamic>.from(d['message'] as Map);
    final s = Map<String, dynamic>.from(d['summary'] as Map);
    final status = '${m['status']}';
    final repeat = '${m['repeat'] ?? 'none'}';
    final sendAt = DateTime.tryParse('${m['send_at']}');
    final lastRun = DateTime.tryParse('${m['last_run_at'] ?? ''}');
    int n(String k) => (s[k] as num?)?.toInt() ?? 0;
    String? sub(List<String> parts) => parts.isEmpty ? null : parts.join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.sm,
                children: [
                  Expanded(child: AppText('${m['title']}', variant: TextVariant.heading)),
                  AppBadge(label: messageStatusLabel(status, repeat), tone: messageStatusTone(status)),
                ],
              ),
              AppText('${m['body']}', variant: TextVariant.caption),
              AppText(
                [
                  if ((m['audience_label'] ?? '').toString().isNotEmpty) '${m['audience_label']}',
                  sendToLabels['${m['send_to']}'] ?? '',
                  [for (final ch in (m['channels'] as List?) ?? const []) channelLabels['$ch'] ?? '$ch'].join(', '),
                ].where((e) => e.isNotEmpty).join(' · '),
                variant: TextVariant.small,
                tone: TextTone.muted,
              ),
              if (status == 'scheduled' && sendAt != null) AppText('Next send: ${formatIstShort(sendAt)}', variant: TextVariant.small, tone: TextTone.primary),
              if (lastRun != null) AppText('Last sent: ${formatIstShort(lastRun)}${n('run') > 1 ? ' (run ${n('run')})' : ''}', variant: TextVariant.small, tone: TextTone.muted),
              if ((m['error'] ?? '').toString().isNotEmpty) AppText('${m['error']}', variant: TextVariant.caption, tone: TextTone.destructive),
              if (status == 'scheduled')
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(title: 'Cancel message', size: ButtonSize.sm, variant: ButtonVariant.destructive, loading: cancelling, onPressed: onCancel),
                ),
            ],
          ),
        ),
        if (n('recipients') > 0)
          StatGrid(
            children: [
              StatTile(
                label: 'Recipients',
                value: n('recipients'),
                icon: Icon(LucideIcons.users, size: 18, color: c.primary),
              ),
              StatTile(
                label: 'Read in app',
                value: '${n('read')}/${n('inapp')}',
                icon: Icon(LucideIcons.eye, size: 18, color: c.success),
                color: c.success,
              ),
              StatTile(
                label: 'Push delivered',
                value: n('pushSent'),
                sub: sub([if (n('pushFailed') > 0) '${n('pushFailed')} failed', if (n('pushMuted') > 0) '${n('pushMuted')} muted', if (n('noDevice') > 0) '${n('noDevice')} no device']),
                icon: Icon(LucideIcons.bell, size: 18, color: c.primary),
              ),
              StatTile(
                label: 'Email sent',
                value: n('emailSent'),
                sub: sub([if (n('emailPending') > 0) '${n('emailPending')} queued', if (n('emailFailed') > 0) '${n('emailFailed')} failed']),
                icon: Icon(LucideIcons.mail, size: 18, color: c.primary),
              ),
              if (n('waTotal') > 0)
                StatTile(
                  label: 'WhatsApp',
                  value: '${n('waSent')}/${n('waTotal')}',
                  icon: Icon(LucideIcons.messageCircle, size: 18, color: c.success),
                  onTap: onOpenWhatsAppQueue,
                ),
            ],
          ),
        if (n('recipients') > 0)
          Segmented<String>(
            value: filter.value,
            scrollable: true,
            onChanged: (v) => filter.value = v,
            options: const [
              SegmentOption(value: 'all', label: 'Everyone'),
              SegmentOption(value: 'unread', label: 'Not read'),
              SegmentOption(value: 'wa', label: 'WhatsApp pending'),
              SegmentOption(value: 'failed', label: 'Failed'),
            ],
          ),
        if (n('recipients') == 0)
          EmptyState(
            title: status == 'scheduled' ? 'Not sent yet' : 'Nobody received this',
            description: status == 'scheduled' ? 'Recipients appear here after the first send.' : 'The audience had no reachable students or parents.',
          )
        else if (rows.isEmpty)
          const AppText('Nobody in this filter.', tone: TextTone.muted)
        else
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final r in win.visible) _RecipientRow(r: r),
                ShowMore(remaining: win.remaining, pageSize: win.pageSize, onTap: win.showMore),
              ],
            ),
          ),
      ],
    );
  }
}

class _RecipientRow extends ConsumerWidget {
  final Map<String, dynamic> r;
  const _RecipientRow({required this.r});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    Widget icon(IconData i, String label, Color color) => Tooltip(
      message: label,
      child: Icon(i, size: 16, color: color, semanticLabel: label),
    );
    final push = r['push'], email = r['email'], read = r['read'], wa = r['wa'];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText('${r['name'] ?? 'Recipient'}', variant: TextVariant.label, maxLines: 1),
                AppText(
                  [r['role'] == 'parent' ? 'Parent' : 'Student', if (r['hasApp'] != true) 'no app account', if (r['phone'] != null) '${r['phone']}'].join(' · '),
                  variant: TextVariant.small,
                  tone: TextTone.muted,
                  maxLines: 1,
                ),
              ],
            ),
          ),
          if (read == true) icon(LucideIcons.checkCheck, 'Read', c.success) else if (read == false) icon(LucideIcons.check, 'Delivered in app, not read', c.mutedForeground),
          if (push == 'sent')
            icon(LucideIcons.bell, 'Push delivered', c.primary)
          else if (push == 'failed')
            icon(LucideIcons.bellOff, 'Push failed', c.destructive)
          else if (push == 'suppressed')
            icon(LucideIcons.bellOff, 'Muted by their settings', c.mutedForeground),
          if (email == 'sent')
            icon(LucideIcons.mail, 'Email sent', c.primary)
          else if (email == 'failed')
            icon(LucideIcons.mailX, 'Email failed', c.destructive)
          else if (email == 'pending' || email == 'sending')
            icon(LucideIcons.mail, 'Email queued', c.mutedForeground),
          if (wa == 'sent') icon(LucideIcons.messageCircle, 'WhatsApp sent', c.success) else if (wa == 'pending') icon(LucideIcons.messageCircle, 'WhatsApp pending', c.mutedForeground),
        ],
      ),
    );
  }
}
