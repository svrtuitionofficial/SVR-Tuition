import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/device_tier.dart' show listCacheExtent;
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../ops/compose_message_screen.dart';
import '../ops/message_log_screen.dart';
import '../ops/messaging_tabs.dart';
import '../ops/ops_logic.dart';

/// Messaging hub (admin: everything; tutor: own batches and own messages): sent + scheduled messages with
/// delivery logs, the WhatsApp queue, templates and (admin) automatic messages.
class MessagingHubScreen extends HookConsumerWidget {
  const MessagingHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final admin = ref.watch(roleProvider) == UserRole.admin;
    final tab = useState('messages');
    final reload = useState(0);

    Future<void> compose([Map<String, dynamic>? template]) async {
      final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ComposeMessageScreen(template: template)));
      if (sent == true) {
        tab.value = 'messages';
        reload.value++;
      }
    }

    final body = switch (tab.value) {
      'whatsapp' => const WhatsAppQueueTab(),
      'templates' => TemplatesTab(admin: admin, onUse: compose),
      'auto' => const AutomationsTab(),
      _ => _MessagesTab(key: ValueKey(reload.value), onCompose: compose, onWhatsApp: () => tab.value = 'whatsapp'),
    };

    return Scaffold(
      appBar: stackAppBar(
        context,
        ref,
        'Messaging Hub',
        actions: [
          AppIconButton(
            label: 'New message',
            icon: Icon(LucideIcons.squarePen, size: 20, color: c.foreground),
            onPressed: compose,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, 0),
              child: Segmented<String>(
                value: tab.value,
                scrollable: true,
                onChanged: (v) => tab.value = v,
                options: [
                  const SegmentOption(value: 'messages', label: 'Messages'),
                  const SegmentOption(value: 'whatsapp', label: 'WhatsApp queue'),
                  const SegmentOption(value: 'templates', label: 'Templates'),
                  if (admin) const SegmentOption(value: 'auto', label: 'Automations'),
                ],
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

class _MessagesTab extends HookConsumerWidget {
  final Future<void> Function([Map<String, dynamic>?]) onCompose;
  final VoidCallback onWhatsApp;
  const _MessagesTab({super.key, required this.onCompose, required this.onWhatsApp});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final filter = useState('all');
    final q = useAsyncData<List<Map<String, dynamic>>>(
      () async => await supabase
          .from('scheduled_messages')
          .select('id, title, body, audience_label, send_to, channels, send_at, repeat, status, source, run_count, last_run_at, stats, error, sender_name, created_at')
          .order('created_at', ascending: false)
          .limit(150),
    );
    final all = q.data;
    final list = useMemoized(
      () => (all ?? const <Map<String, dynamic>>[]).where((m) {
        final auto = '${m['source']}'.startsWith('trigger:');
        return switch (filter.value) {
          'scheduled' => m['status'] == 'scheduled',
          'auto' => auto,
          'sent' => !auto && m['status'] != 'scheduled',
          _ => true,
        };
      }).toList(),
      [all, filter.value],
    );

    void open(Map<String, dynamic> m) => Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => MessageLogScreen(
              messageId: '${m['id']}',
              onOpenWhatsAppQueue: () {
                Navigator.of(context).pop();
                onWhatsApp();
              },
            ),
          ),
        )
        .then((_) => q.refetch());

    if (all == null) {
      return ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: [
          q.error != null
              ? (isMissingSchema(q.error) ? SetupNeededState(migration: opsMigration, feature: 'Messaging Hub', onRetry: q.refetch) : ErrorState(error: q.error, onRetry: q.refetch))
              : const SkeletonList(count: 5),
        ],
      );
    }

    final header = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppButton(
            title: 'New message',
            icon: const Icon(LucideIcons.send, size: 18, color: Palette.white),
            onPressed: onCompose,
            fullWidth: true,
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: Spacing.sm,
              children: [
                for (final (v, l) in const [('all', 'All'), ('scheduled', 'Scheduled'), ('sent', 'Sent'), ('auto', 'Automatic')])
                  AppChip(label: l, selected: filter.value == v, onTap: () => filter.value = v),
              ],
            ),
          ),
        ],
      ),
    );

    return RefreshIndicator(
      onRefresh: q.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.xxl),
        addAutomaticKeepAlives: false,
        scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
        itemCount: list.length + 1 + (list.isEmpty ? 1 : 0),
        itemBuilder: (_, i) {
          if (i == 0) return header;
          if (list.isEmpty) {
            return EmptyState(
              title: filter.value == 'all' ? 'No messages yet' : 'Nothing here',
              description: 'Send a template or your own message to batches, students or parents, now or on a schedule.',
              icon: Icon(LucideIcons.send, size: 26, color: c.mutedForeground),
            );
          }
          final m = list[i - 1];
          return Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: MessageCard(message: m, onTap: () => open(m)),
          );
        },
      ),
    );
  }
}

/// One sent / scheduled / automatic message in the hub list.
class MessageCard extends StatelessWidget {
  final Map<String, dynamic> message;
  final VoidCallback onTap;
  const MessageCard({super.key, required this.message, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final m = message;
    final status = '${m['status']}';
    final repeat = '${m['repeat'] ?? 'none'}';
    final stats = (m['stats'] as Map?) ?? const {};
    final at = DateTime.tryParse('${status == 'scheduled' ? m['send_at'] : (m['last_run_at'] ?? m['created_at'])}');
    final auto = '${m['source']}'.startsWith('trigger:');
    final reached = stats['recipients'];
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              if (auto) Icon(LucideIcons.zap, size: 14, color: Palette.amber[600]),
              Expanded(child: AppText('${m['title']}', variant: TextVariant.label, maxLines: 1)),
              AppBadge(label: messageStatusLabel(status, repeat), tone: messageStatusTone(status)),
            ],
          ),
          AppText('${m['body']}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
          AppText(
            [
              if ((m['audience_label'] ?? '').toString().isNotEmpty) '${m['audience_label']}',
              if (at != null) '${status == 'scheduled' ? 'Next ' : ''}${formatIstShort(at)}',
              if (reached is num && status != 'scheduled') '$reached reached',
            ].join(' · '),
            variant: TextVariant.small,
            tone: TextTone.muted,
            maxLines: 2,
          ),
        ],
      ),
    );
  }
}
