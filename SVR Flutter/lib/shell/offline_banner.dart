import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../hooks/use_online.dart';
import '../lib/offline_queue.dart';
import '../navigation/router.dart' show rootNavigatorKey;
import '../theme/theme.dart';
import '../ui/text.dart';
import '../ui/toast.dart';
import 'offline_queue_sheet.dart';

/// OfflineBanner + OfflineStatusBanner + useOnlineSync:
/// - offline → amber bar ("You are offline", queued count)
/// - online with queued writes → blue "Syncing N changes…" bar
/// Tap either to open the queue sheet (per-item status, Retry now, Discard).
class OfflineBanner extends HookConsumerWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(onlineProvider).value ?? true;
    final pending = ref.watch(offlineQueueCountProvider);
    final toast = ref.read(toastProvider);
    final wasOffline = useRef(false);
    final visible = !online || pending > 0;

    useEffect(() {
      if (!online) {
        wasOffline.value = true;
        return null;
      }
      if (wasOffline.value) {
        wasOffline.value = false;
        toast.info('Back online — syncing your data...');
        flushOfflineQueue().then((r) {
          if (r.sent > 0) toast.success('Synced ${r.sent} pending change${r.sent == 1 ? '' : 's'}');
        }).catchError((_) {});
      }
      return null;
    }, [online]);

    final bg = online ? Palette.blue[100]! : Palette.amber[100]!;
    final border = online ? Palette.blue[200]! : Palette.amber[200]!;
    final fg = online ? Palette.blue[900]! : Palette.amber[900]!;
    final sub = online ? Palette.blue[800]! : Palette.amber[800]!;
    final title = online ? 'Syncing $pending change${pending == 1 ? '' : 's'}…' : 'You are offline';
    final detail = !online
        ? pending > 0
            ? '$pending change${pending == 1 ? '' : 's'} queued — tap to review.'
            : 'Showing cached data. Changes will sync when you reconnect.'
        : 'Tap to see what is still waiting to reach the server.';

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: !visible
          ? const SizedBox.shrink()
          : Semantics(
              button: true,
              label: '$title. $detail',
              child: _PressableBar(
                // The banner sits above the router, so the sheet needs the root navigator.
                onTap: () => showOfflineQueueSheet(rootNavigatorKey.currentContext ?? context),
                builder: (pressed) => Opacity(
                  opacity: pressed ? 0.85 : 1,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + Spacing.sm, bottom: Spacing.sm, left: Spacing.lg, right: Spacing.lg),
                    decoration: BoxDecoration(color: bg, border: Border(bottom: BorderSide(color: border))),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(online ? LucideIcons.refreshCw : LucideIcons.cloudOff, size: 16, color: sub),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppText(title, variant: TextVariant.label, color: fg),
                              AppText(detail, variant: TextVariant.small, color: sub),
                            ],
                          ),
                        ),
                        Icon(LucideIcons.chevronRight, size: 16, color: sub),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// RN `Pressable` style callback (pressed → opacity).
class _PressableBar extends HookWidget {
  final VoidCallback onTap;
  final Widget Function(bool pressed) builder;
  const _PressableBar({required this.onTap, required this.builder});

  @override
  Widget build(BuildContext context) {
    final pressed = useState(false);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => pressed.value = true,
      onTapUp: (_) => pressed.value = false,
      onTapCancel: () => pressed.value = false,
      onTap: onTap,
      child: builder(pressed.value),
    );
  }
}
