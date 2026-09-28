/// "typing…" for 1:1 chat over a Supabase Realtime broadcast channel (no table, nothing stored).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/supabase.dart';
import 'device_profile.dart';

/// Sender throttle: at most one event per this interval while the composer holds text.
const kTypingSendEvery = Duration(milliseconds: 2500);

/// Receiver shows "typing…" this long after the last event.
const kTypingShowFor = Duration(seconds: 4);

/// Same name on both devices: `typing:<lower id>:<higher id>`.
String typingChannelName(String a, String b) => 'typing:${([a, b]..sort()).join(':')}';

class ChatTyping {
  /// Only the header status listens to this, so the thread never rebuilds for typing.
  final ValueNotifier<bool> peerTyping;

  /// Call on composer text changes; throttled, and a no-op while disabled or on the lite budget.
  final VoidCallback ping;
  const ChatTyping(this.peerTyping, this.ping);
}

/// [enabled] = both sides allow online status (the caller's `peerOnline != null`); otherwise nothing is
/// sent or shown.
ChatTyping useChatTyping(String me, String peerId, {required bool enabled}) {
  final peerTyping = useValueNotifier(false);
  final channel = useRef<RealtimeChannel?>(null);
  final lastSent = useRef<DateTime?>(null);

  useEffect(() {
    if (peerTyping.value) peerTyping.value = false;
    if (!enabled) return null;
    var alive = true;
    Timer? hide;
    final ch = supabase.channel(typingChannelName(me, peerId));
    ch.onBroadcast(
      event: 'typing',
      callback: (msg) {
        // Dart clients deliver {payload: {from}, type, event}; accept a flat {from} too.
        final p = msg['payload'];
        final from = p is Map ? p['from'] : msg['from'];
        if (!alive || from != peerId) return;
        peerTyping.value = true;
        hide?.cancel();
        hide = Timer(kTypingShowFor, () {
          if (alive) peerTyping.value = false;
        });
      },
    ).subscribe();
    channel.value = ch;
    return () {
      alive = false;
      hide?.cancel();
      channel.value = null;
      supabase.removeChannel(ch);
    };
  }, [me, peerId, enabled]);

  final ping = useCallback(() {
    final ch = channel.value;
    final now = DateTime.now();
    final last = lastSent.value;
    // Lite budget (and battery saver): still show the peer typing, but send no broadcasts of our own.
    if (ch == null || !perfBudget.presenceBroadcast || (last != null && now.difference(last) < kTypingSendEvery)) return;
    lastSent.value = now;
    ch.sendBroadcastMessage(event: 'typing', payload: {'payload': {'from': me}}).catchError((_) => ChannelResponse.error);
  }, [me]);

  return ChatTyping(peerTyping, ping);
}
