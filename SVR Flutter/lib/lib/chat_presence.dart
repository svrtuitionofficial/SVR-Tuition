/// Online status via Supabase Realtime Presence (one shared channel, refcounted) and
/// peer privacy flags (read receipts / online status) from `profiles`.
/// A user who turns off "online status" never tracks presence, so nobody can see them online.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositories/portal_workflows_repository.dart';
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
    // One app-wide channel: syncs fire for every join/leave/heartbeat of every user. Only a real change in
    // the online set reaches the screens (each notify rebuilt a whole chat thread before).
    final next = ch.presenceState().map((s) => s.key).toSet();
    if (setEquals(next, _onlineIds)) return;
    _onlineIds = next;
    for (final l in _listeners.toList()) {
      l(next);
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
  _lifecycle?.dispose();
  _lifecycle = null;
  _onlineIds = <String>{};
}

void _usePresence(String meId, bool broadcast, void Function(Set<String>) onChange) {
  final cb = useRef(onChange);
  cb.value = onChange;
  useEffect(() {
    void listener(Set<String> s) => cb.value(s);
    _acquire(meId);
    _listeners.add(listener);
    cb.value(_onlineIds);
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
}

/// Ids currently online (app in foreground). Pass `broadcast=false` to stay invisible.
/// [among]: only these ids matter; the caller rebuilds when one of them flips, not when anyone else in the
/// institution comes or goes.
Set<String> usePresence(String meId, bool broadcast, {Set<String>? among}) {
  Set<String> pick(Set<String> s) => among == null ? s : s.intersection(among);
  final ids = useState<Set<String>>(pick(_onlineIds));
  _usePresence(meId, broadcast, (s) {
    final next = pick(s);
    if (!setEquals(next, ids.value)) ids.value = next;
  });
  // Read live: [among] arriving later (tutor list loaded) must not wait for the next sync.
  return pick(_onlineIds);
}

/// One peer's online state: the caller rebuilds only when that peer flips, not when anyone else comes or goes.
bool usePeerOnline(String meId, String peerId, bool broadcast) {
  final online = useState(_onlineIds.contains(peerId));
  _usePresence(meId, broadcast, (s) => online.value = s.contains(peerId));
  return online.value;
}

class ChatPrivacy {
  final bool readReceipts;
  final bool onlineStatus;
  const ChatPrivacy({required this.readReceipts, required this.onlineStatus});
}

String? useLastSeen(String peerId) {
  final value = useState<String?>(null);
  useEffect(() {
    var alive = true;
    value.value = null;
    if (peerId.isEmpty) return null;
    const repo = PortalWorkflowsRepository();
    Future<void> load() async {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      try {
        final formatted = await repo.getFormattedPeerLastSeen(peerId);
        if (alive) value.value = formatted;
      } catch (_) {}
    }
    load();
    final timer = Timer.periodic(const Duration(minutes: 1), (_) => load());
    final lifecycle = AppLifecycleListener(onResume: load);
    return () {
      alive = false;
      timer.cancel();
      lifecycle.dispose();
    };
  }, [peerId]);
  return value.value;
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
