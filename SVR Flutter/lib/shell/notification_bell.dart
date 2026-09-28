import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_provider.dart';
import '../components/notifications/in_app_banner.dart';
import '../core/supabase.dart';
import '../lib/device_profile.dart';
import '../lib/haptics.dart';
import '../lib/push.dart' show foregroundPushes;
import '../navigation/router.dart';
import '../theme/theme.dart';
import '../ui/motion.dart';

/// One realtime channel + one pair of count queries per signed-in user, shared by every mounted bell
/// (each tab screen's header mounts one). autoDispose: the channel closes when the last bell unmounts.
/// Inserts bump the badge from the payload (no query); updates/deletes (mark read, bulk "mark all read" =
/// one event per row) coalesce into a single recount. No polling: one recount on app resume covers events
/// missed while the socket was closed.
class UnreadCountNotifier extends Notifier<int> {
  Timer? _timer;

  /// Optimistic change from a screen that just marked rows read/unread; the realtime recount confirms it.
  void adjust(int delta) {
    if (delta != 0 && ref.mounted) state = math.max(0, state + delta);
  }

  @override
  int build() {
    final uid = ref.watch(profileProvider.select((p) => p?.id));
    if (uid == null) return 0;

    Future<void> fetchCount() async {
      try {
        final (n, m) = await (
          supabase.from('notifications').count(CountOption.exact).eq('user_id', uid).eq('read', false),
          supabase.from('messages').count(CountOption.exact).eq('receiver_id', uid).eq('is_read', false),
        ).wait;
        if (ref.mounted) state = n + m;
      } catch (_) {
        // keep last value
      }
    }

    void recountSoon([Duration after = const Duration(milliseconds: 1200)]) {
      _timer?.cancel();
      _timer = Timer(after, fetchCount);
    }

    void onChange(PostgresChangePayload p) {
      if (p.eventType == PostgresChangeEvent.insert && _timer?.isActive != true) {
        final unread = p.table == 'messages' ? p.newRecord['is_read'] != true : p.newRecord['read'] != true;
        if (unread && ref.mounted) state = state + 1;
        return;
      }
      recountSoon();
    }

    // Unique topic: a same-name channel still being removed would be reused and reject `.on()` after subscribe.
    final channel = supabase
        .channel('header-notification-badge-$uid-${DateTime.now().millisecondsSinceEpoch}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: uid),
          callback: onChange,
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: uid),
          callback: onChange,
        )
        .subscribe();
    // Realtime rejoins on resume; give it (and the screen's own resume fetch) a moment, then recount once.
    final lifecycle = AppLifecycleListener(onResume: () => recountSoon(const Duration(seconds: 2)));
    // Foreground pushes become an in-app banner instead of a second system notification.
    final pushes = foregroundPushes.listen(showInAppBanner);
    ref.onDispose(() {
      _timer?.cancel();
      lifecycle.dispose();
      pushes.cancel();
      supabase.removeChannel(channel);
    });
    fetchCount();
    return 0;
  }
}

/// Ported from HeaderNotificationBell: unread notifications + unread messages, realtime refresh.
final unreadCountProvider = NotifierProvider.autoDispose<UnreadCountNotifier, int>(UnreadCountNotifier.new);

/// Hook flavour of [unreadCountProvider] for widgets without a `ref`.
int useUnreadCount() {
  final container = ProviderScope.containerOf(useContext());
  final count = useState(container.read(unreadCountProvider));
  useEffect(() {
    final sub = container.listen<int>(unreadCountProvider, (_, n) => count.value = n);
    return sub.close;
  }, [container]);
  return count.value;
}

class NotificationBell extends HookConsumerWidget {
  final bool active;
  final double size;
  const NotificationBell({super.key, this.active = false, this.size = 40});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final count = ref.watch(unreadCountProvider);
    final reduced = useReducedMotion() || ref.watch(perfProvider.select((p) => p.motionScale == 0));
    final label = count > 0 ? '$count unread notifications' : 'Notifications';

    return Tap(
      semanticsLabel: label,
      scale: 0.9,
      onTap: () {
        haptics.lightClick();
        context.pushShared('notifications');
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? Palette.indigo[600] : c.muted,
              border: Border.all(color: active ? Palette.indigo[500]! : c.border),
            ),
            child: Center(child: Icon(LucideIcons.bell, size: 18, color: active ? Palette.white : c.foreground)),
          ),
          if (count > 0)
            Positioned(
              top: -5,
              right: -5,
              child: _Badge(key: ValueKey(count), reduced: reduced, text: count > 99 ? '99+' : '$count'),
            ),
        ],
      ),
    );
  }
}

/// Springs in from 0.5 → 1 whenever the count changes (RN `Animated.spring`).
class _Badge extends HookWidget {
  final bool reduced;
  final String text;
  const _Badge({super.key, required this.reduced, required this.text});

  @override
  Widget build(BuildContext context) {
    final controller = useAnimationController(duration: const Duration(milliseconds: 320), initialValue: reduced ? 1 : 0);
    useEffect(() {
      if (!reduced) controller.forward();
      return null;
    }, [controller, reduced]);
    final t = useCurved(controller, Curves.easeOutBack);
    return Transform.scale(
      scale: 0.5 + 0.5 * t,
      child: Container(
        // min, not fixed: the count must not clip at 1.6x text.
        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: Palette.indigo[600],
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: Palette.white, width: 2),
        ),
        alignment: Alignment.center,
        child: Text(text, style: const TextStyle(color: Palette.white, fontSize: 10, fontWeight: FontWeight.w800, height: 1.2)),
      ),
    );
  }
}
