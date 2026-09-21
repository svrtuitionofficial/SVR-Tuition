/// Online status via Supabase Realtime Presence (one shared channel, refcounted) and
/// peer privacy flags (read receipts / online status) from `profiles`.
/// A user who turns off "online status" never tracks presence, so nobody can see them online.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/supabase.dart';
import 'device_profile.dart';

RealtimeChannel? _channel;
var _refs = 0;
var _broadcasting = false;
var _onlineIds = <String>{};
final _listeners = <void Function(Set<String>)>{};
AppLifecycleListener? _lifecycle;

void _syncTrack() {
  final ch = _channel;
  if (ch == null) return;
  final active = _broadcasting && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  (active ? ch.track({'at': DateTime.now().millisecondsSinceEpoch}) : ch.untrack()).catchError((_) => ChannelResponse.error);
}

void _acquire(String meId) {
  _refs++;
  _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _syncTrack());
  if (_channel != null) return;
  final ch = supabase.channel('presence:chat', opts: RealtimeChannelConfig(key: meId));
  _channel = ch;
  ch.onPresenceSync((_) {
    _onlineIds = ch.presenceState().map((s) => s.key).toSet();
    for (final l in _listeners.toList()) {
      l(_onlineIds);
    }
  }).subscribe((status, [_]) {
    if (status == RealtimeSubscribeStatus.subscribed) _syncTrack();
  });
}

void _release() {
  _refs--;
  final ch = _channel;
  if (_refs > 0 || ch == null) return;
  supabase.removeChannel(ch);
  _channel = null;
  _onlineIds = <String>{};
}

/// Ids currently online (app in foreground). Pass `broadcast=false` to stay invisible.
Set<String> usePresence(String meId, bool broadcast) {
  final ids = useState<Set<String>>(_onlineIds);
  useEffect(() {
    void listener(Set<String> s) => ids.value = s;
    _acquire(meId);
    _listeners.add(listener);
    ids.value = _onlineIds;
    return () {
      _listeners.remove(listener);
      _release();
    };
  }, [meId]);
  useEffect(() {
    // Lite phones skip the presence heartbeat (budget), independent of the user privacy flag.
    _broadcasting = broadcast && perfBudget.presenceBroadcast;
    _syncTrack();
    return null;
  }, [broadcast]);
  return ids.value;
}

class ChatPrivacy {
  final bool readReceipts;
  final bool onlineStatus;
  const ChatPrivacy({required this.readReceipts, required this.onlineStatus});
}

/// Peer's privacy flags; defaults to "on" until loaded or if the columns are missing.
ChatPrivacy useChatPrivacy(String peerId) {
  final p = useState(const ChatPrivacy(readReceipts: true, onlineStatus: true));
  useEffect(() {
    var alive = true;
    supabase.from('profiles').select('show_read_receipts, show_online_status').eq('id', peerId).maybeSingle().then((data) {
      if (alive && data != null) {
        p.value = ChatPrivacy(readReceipts: (data['show_read_receipts'] as bool?) ?? true, onlineStatus: (data['show_online_status'] as bool?) ?? true);
      }
    }).catchError((_) {});
    return () => alive = false;
  }, [peerId]);
  return p.value;
}
