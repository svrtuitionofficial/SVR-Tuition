import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../hooks/use_online.dart';
import '../lib/confirm.dart';
import '../lib/offline_queue.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';

const _kindLabel = {
  'attendance-save': 'Attendance',
  'marks-save': 'Marks',
  'chat-message': 'Message',
  'homework-submit': 'Homework',
};

String _timeLabel(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  final sameDay = d.year == now.year && d.month == now.month && d.day == now.day;
  final time = DateFormat('h:mm a', 'en_IN').format(d);
  return sameDay ? time : '${DateFormat('d MMM', 'en_IN').format(d)} $time';
}

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

/// Lists queued offline writes with per-item status, Retry now and Discard. Opened from the OfflineBanner.
Future<void> showOfflineQueueSheet(BuildContext context) => showAppSheet<void>(
      context,
      header: const _QueueHeader(),
      footer: const _QueueFooter(),
      builder: (_) => const _QueueBody(),
    );

/// Title/subtitle follow the live queue length, so they are a Consumer instead of static sheet strings.
class _QueueHeader extends ConsumerWidget {
  const _QueueHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final n = ref.watch(offlineQueueCountProvider);
    return Padding(
      padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, bottom: Spacing.sm),
      child: Row(
        spacing: Spacing.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppText('Sync Center', variant: TextVariant.heading),
                AppText(n > 0 ? '${_plural(n, 'change')} waiting to reach the server' : 'Everything is saved', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          ),
          AppIconButton(label: 'Close', size: 40, onPressed: () => Navigator.of(context).pop(), icon: Icon(LucideIcons.x, size: 20, color: c.mutedForeground)),
        ],
      ),
    );
  }
}

class _QueueFooter extends HookConsumerWidget {
  const _QueueFooter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(offlineQueueCountProvider);
    final online = ref.watch(onlineProvider).value ?? true;
    final flushing = useState(false);
    if (n == 0) return const SizedBox.shrink();
    final toast = ref.read(toastProvider);

    Future<void> retryAll() async {
      if (!online) {
        toast.info('Still offline', 'Changes will sync automatically when you reconnect.');
        return;
      }
      flushing.value = true;
      try {
        final r = await flushOfflineQueue();
        if (r.sent > 0) toast.success('Synced ${_plural(r.sent, 'change')}');
        if (r.failed > 0) toast.error('${_plural(r.failed, 'change')} could not be saved');
        if (r.sent == 0 && r.failed == 0 && r.remaining > 0) toast.info('Server not reachable yet. Will keep retrying.');
      } finally {
        flushing.value = false;
      }
    }

    return AppButton(
      title: flushing.value ? 'Syncing…' : 'Retry now',
      loading: flushing.value,
      onPressed: retryAll,
      fullWidth: true,
      icon: const Icon(LucideIcons.refreshCw, size: 16, color: Palette.white),
    );
  }
}

class _QueueBody extends ConsumerWidget {
  const _QueueBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final entries = ref.watch(offlineQueueProvider);
    final online = ref.watch(onlineProvider).value ?? true;
    final toast = ref.read(toastProvider);

    Future<void> discard(QueueEntry e) async {
      final ok = await confirm(context, 'Discard "${describeQueueEntry(e)}"? This change will not be saved.', title: 'Discard queued change', confirmLabel: 'Discard', destructive: true);
      if (!ok) return;
      await removeQueueEntry(e.id);
      toast.info('Queued change discarded');
    }

    if (entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(Spacing.xxl),
        child: Column(
          spacing: 4,
          children: [
            Icon(LucideIcons.circleCheck, size: 28, color: Palette.emerald[500]),
            const Padding(padding: EdgeInsets.only(top: Spacing.sm - 4), child: AppText('All changes synced', variant: TextVariant.subheading)),
            const AppText('Nothing is waiting. Work done while offline will appear here until it reaches the server.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: online ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : Palette.emerald[50]) : (isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : Palette.amber[50]),
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: AppText(
            online ? 'You are online. These will be sent automatically; tap Retry now to push immediately.' : 'You are offline. These are saved on this device and will sync as soon as you reconnect.',
            variant: TextVariant.small,
            color: online ? Palette.emerald[isDark ? 400 : 700] : Palette.amber[isDark ? 400 : 800],
          ),
        ),
        for (final e in entries)
          () {
            final failing = e.failed || e.retryCount > 0;
            return Container(
              key: ValueKey(e.id),
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: c.cardBorder)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: failing ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.2) : Palette.rose[50]) : c.muted, borderRadius: BorderRadius.circular(Radii.md)),
                    child: Center(
                      child: failing ? Icon(LucideIcons.triangleAlert, size: 18, color: Palette.rose[isDark ? 400 : 600]) : Icon(LucideIcons.clock, size: 18, color: c.mutedForeground),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        AppText(describeQueueEntry(e), variant: TextVariant.label, maxLines: 2),
                        AppText('Queued at ${_timeLabel(e.createdAt)}', variant: TextVariant.small, tone: TextTone.muted),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              AppBadge(label: _kindLabel[e.meta.kind] ?? e.meta.kind),
                              AppBadge(label: e.failed ? 'Action needed' : failing ? 'Retrying (${e.retryCount})' : 'Pending', tone: failing ? BadgeTone.warning : BadgeTone.info),
                            ],
                          ),
                        ),
                        if (e.failed) const AppText('Review this change or try again.', variant: TextVariant.small, tone: TextTone.destructive, maxLines: 2),
                      ],
                    ),
                  ),
                  if (online && e.failed)
                    AppIconButton(label: 'Retry change', size: 40, onPressed: () => retryFailedQueueEntry(e.id), icon: const Icon(LucideIcons.refreshCw, size: 18)),
                  AppIconButton(label: 'Discard queued change', size: 40, onPressed: () => discard(e), icon: Icon(LucideIcons.trash2, size: 18, color: c.mutedForeground)),
                ],
              ),
            );
          }(),
      ],
    );
  }
}
