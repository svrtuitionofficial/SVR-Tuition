import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../core/disk_cache.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart' show useOnAppResume;
import '../../lib/monitoring.dart';
import 'chat_message.dart';

/// Newest messages fetched on open; older history pages in at the same size as the user scrolls up.
const kChatPage = 50;

/// Last-seen thread per conversation (memory, then disk) so reopening a chat paints its messages on the first
/// frame instead of a spinner over a cold query. Only settled server rows are kept; the network page replaces
/// them as soon as it lands.
class _ThreadCache {
  static final _mem = <String, List<ChatMessage>>{};
  static final _writes = <String, Timer>{};
  static const _maxThreads = 12;

  static String _disk(String key) => 'svr:chat:$key';

  static List<ChatMessage>? peek(String key) => _mem[key];

  static Future<List<ChatMessage>?> read(String key) async {
    final raw = await DiskCache.get(_disk(key));
    if (raw is! List) return null;
    try {
      return [for (final m in raw) ChatMessage.fromJson(Map<String, dynamic>.from(m as Map))];
    } catch (_) {
      return null;
    }
  }

  static void write(String key, List<ChatMessage> messages) {
    final settled = messages.where((m) => !m.isPending && !m.isFailed).toList();
    if (settled.isEmpty) return;
    final keep = settled.length > kChatPage ? settled.sublist(settled.length - kChatPage) : settled;
    _mem.remove(key);
    _mem[key] = keep;
    if (_mem.length > _maxThreads) _mem.remove(_mem.keys.first);
    // Tick storms (delivered → read on a whole page) coalesce into one file write.
    _writes[key]?.cancel();
    _writes[key] = Timer(const Duration(milliseconds: 600), () {
      _writes.remove(key);
      DiskCache.set(_disk(key), [for (final m in keep) m.toJson()]);
    });
  }
}

class ChatThread {
  final ValueNotifier<List<ChatMessage>> _messages;
  final bool loading;
  final bool loadingOlder;
  final bool hasMore;
  /// Re-read the newest page and merge it in (keeps older pages and unsent bubbles).
  final Future<void> Function() reload;
  final Future<void> Function() loadOlder;

  const ChatThread(this._messages, {required this.loading, required this.loadingOlder, required this.hasMore, required this.reload, required this.loadOlder});

  List<ChatMessage> get messages => _messages.value;
  set messages(List<ChatMessage> v) => _messages.value = v;
  void update(List<ChatMessage> Function(List<ChatMessage> prev) fn) => _messages.value = fn(_messages.value);
}

/// PostgREST `or` filter for both directions of one 1:1 conversation.
String chatPairFilter(String me, String peerId) => 'and(sender_id.eq.$me,receiver_id.eq.$peerId),and(sender_id.eq.$peerId,receiver_id.eq.$me)';

int _ms(ChatMessage m) => DateTime.tryParse(m.createdAt)?.millisecondsSinceEpoch ?? 0;

/// Loading, paging and caching for one 1:1 conversation. Realtime and sending stay with the screen;
/// [onPage] sees each freshly fetched newest page (delivery/read stamping).
ChatThread useChatThread(String me, String peerId, {required void Function(List<ChatMessage> page) onPage, VoidCallback? onError}) {
  final key = '$me:$peerId';
  final messages = useState<List<ChatMessage>>(_ThreadCache.peek(key) ?? const []);
  final loading = useState(messages.value.isEmpty);
  final loadingOlder = useState(false);
  final hasMore = useState(true);
  final onPageRef = useRef(onPage);
  onPageRef.value = onPage;
  final onErrorRef = useRef(onError);
  onErrorRef.value = onError;
  final context = useContext();

  final reload = useCallback(() async {
    try {
      // '*' so deleted_at (delete for everyone) is picked up when present without failing where it is absent.
      final rows = await supabase.from('messages').select('*').or(chatPairFilter(me, peerId)).order('created_at', ascending: false).limit(kChatPage);
      if (!context.mounted) return;
      final fresh = [for (final r in rows.reversed) ChatMessage.fromJson(r)];
      final ids = {for (final m in fresh) m.id};
      final cutoff = fresh.isEmpty ? 0 : _ms(fresh.first);
      final prev = messages.value;
      messages.value = [
        // Older history the user already paged to stays put.
        if (fresh.length == kChatPage) ...prev.where((m) => !m.isPending && !m.isFailed && !ids.contains(m.id) && _ms(m) < cutoff),
        ...fresh,
        ...prev.where((m) => (m.isPending || m.isFailed) && !ids.contains(m.id)),
      ];
      if (hasMore.value && rows.length < kChatPage) hasMore.value = false;
      onPageRef.value(fresh);
    } catch (e, st) {
      captureException(e, stack: st);
      // A cached/visible thread stays usable offline; only an empty screen needs to say it failed.
      if (context.mounted && messages.value.isEmpty) onErrorRef.value?.call();
    } finally {
      if (context.mounted) loading.value = false;
    }
  }, [me, peerId]);

  final loadOlder = useCallback(() async {
    if (loadingOlder.value || !hasMore.value || loading.value) return;
    final oldest = messages.value.where((m) => !m.isPending && !m.isFailed).firstOrNull;
    if (oldest == null) return;
    loadingOlder.value = true;
    try {
      final rows = await supabase.from('messages').select('*').or(chatPairFilter(me, peerId)).lt('created_at', oldest.createdAt).order('created_at', ascending: false).limit(kChatPage);
      if (!context.mounted) return;
      if (rows.length < kChatPage) hasMore.value = false;
      final known = {for (final m in messages.value) m.id};
      final older = [for (final r in rows.reversed) ChatMessage.fromJson(r)].where((m) => !known.contains(m.id)).toList();
      if (older.isNotEmpty) messages.value = [...older, ...messages.value];
    } catch (e, st) {
      captureException(e, stack: st);
    } finally {
      if (context.mounted) loadingOlder.value = false;
    }
  }, [me, peerId]);

  useEffect(() {
    var alive = true;
    // Memory miss (cold start): paint the disk copy while the network page is in flight.
    if (messages.value.isEmpty) {
      _ThreadCache.read(key).then((cached) {
        if (alive && cached != null && cached.isNotEmpty && messages.value.isEmpty && loading.value) {
          messages.value = cached;
          loading.value = false;
        }
      });
    }
    reload();
    return () => alive = false;
  }, [reload]);

  // Realtime is closed while backgrounded: anything sent meanwhile only arrives through a reload.
  useOnAppResume(reload);

  useEffect(() {
    _ThreadCache.write(key, messages.value);
    return null;
  }, [messages.value]);

  return ChatThread(messages, loading: loading.value, loadingOlder: loadingOlder.value, hasMore: hasMore.value, reload: reload, loadOlder: loadOlder);
}

/// Apply realtime row patches (ticks, delete-for-everyone) in one pass; returns [prev] itself when no loaded
/// message changed, so the thread does not rebuild for another conversation's receipts.
List<ChatMessage> patchMessages(List<ChatMessage> prev, Map<String, Map<String, dynamic>> rowsById) {
  if (rowsById.isEmpty) return prev;
  var changed = false;
  final next = [
    for (final m in prev)
      if (rowsById[m.id] case final row?)
        () {
          final n = applyMessageUpdate(m, row);
          if (!identical(n, m)) changed = true;
          return n;
        }()
      else
        m,
  ];
  return changed ? next : prev;
}

/// Realtime UPDATE rows for [thread], coalesced: the peer opening the chat stamps a whole page read, which
/// replicates as one event per row — they land as a single list update after [window].
void Function(Map<String, dynamic> row) useMessagePatcher(ChatThread thread, {Duration window = const Duration(milliseconds: 150)}) {
  final threadRef = useRef(thread);
  threadRef.value = thread;
  final pending = useRef(<String, Map<String, dynamic>>{});
  final timer = useRef<Timer?>(null);
  useEffect(() => () => timer.value?.cancel(), const []);
  return useCallback((Map<String, dynamic> row) {
    final id = (row['id'] ?? '').toString();
    if (id.isEmpty) return;
    pending.value[id] = row;
    timer.value ??= Timer(window, () {
      timer.value = null;
      final rows = Map.of(pending.value);
      pending.value.clear();
      threadRef.value.update((prev) => patchMessages(prev, rows));
    });
  }, const []);
}

/// [fn] at most once per [delay] burst (e.g. delivered/read stamps for a flurry of incoming messages). A call
/// still pending when the screen closes runs immediately instead of being lost.
VoidCallback useCoalesced(VoidCallback fn, {Duration delay = const Duration(milliseconds: 700)}) {
  final fnRef = useRef(fn);
  fnRef.value = fn;
  final timer = useRef<Timer?>(null);
  useEffect(
    () => () {
      if (timer.value?.isActive ?? false) {
        timer.value!.cancel();
        fnRef.value();
      }
    },
    const [],
  );
  return useCallback(() {
    timer.value?.cancel();
    timer.value = Timer(delay, () => fnRef.value());
  }, const []);
}
