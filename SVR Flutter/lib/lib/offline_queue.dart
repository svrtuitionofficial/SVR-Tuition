/// Offline write queue (replaces IndexedDB write-queue + Background Sync).
/// Persisted in SharedPreferences; flushed when connectivity returns or on app start.
/// Used by attendance save, marks save, chat send, homework submit.
library;

import 'dart:async';
import 'dart:math';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../core/api.dart';
import '../core/storage.dart';
import '../hooks/use_online.dart';

/// `label` is the human description shown in the offline queue sheet, e.g. "Attendance · Grade 10 · 12 Mar".
class QueueMeta {
  final String kind;
  final String clientId;
  final String? label;
  const QueueMeta({required this.kind, required this.clientId, this.label});

  Map<String, dynamic> toJson() => {'kind': kind, 'clientId': clientId, if (label != null) 'label': label};
  factory QueueMeta.fromJson(Map<String, dynamic> j) => QueueMeta(kind: (j['kind'] ?? '').toString(), clientId: (j['clientId'] ?? '').toString(), label: j['label'] as String?);
}

class QueueEntry {
  final String id;
  final String path;
  /// 'POST' | 'PATCH' | 'PUT' | 'DELETE'
  final String method;
  final Object? body;
  final int createdAt;
  int retryCount;
  String? lastError;
  final QueueMeta meta;
  QueueEntry({required this.id, required this.path, required this.method, required this.body, required this.createdAt, required this.retryCount, this.lastError, required this.meta});

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'method': method,
        'body': body,
        'createdAt': createdAt,
        'retryCount': retryCount,
        if (lastError != null) 'lastError': lastError,
        'meta': meta.toJson(),
      };
  factory QueueEntry.fromJson(Map<String, dynamic> j) => QueueEntry(
        id: (j['id'] ?? '').toString(),
        path: (j['path'] ?? '').toString(),
        method: (j['method'] ?? 'POST').toString(),
        body: j['body'],
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        retryCount: (j['retryCount'] as num?)?.toInt() ?? 0,
        lastError: j['lastError'] as String?,
        meta: QueueMeta.fromJson((j['meta'] as Map?)?.cast<String, dynamic>() ?? const {}),
      );
  QueueEntry copyWith({String? lastError}) => QueueEntry(id: id, path: path, method: method, body: body, createdAt: createdAt, retryCount: retryCount, lastError: lastError ?? this.lastError, meta: meta);
}

enum QueueEvent { flushed, failed, deadLetter }

typedef QueueListener = void Function(QueueEvent event, QueueEntry entry, Object? result);
final _listeners = <QueueListener>{};

/// Screens listen for their own kind to reconcile optimistic rows. Returns the unsubscribe.
void Function() onQueueEvent(QueueListener fn) {
  _listeners.add(fn);
  return () => _listeners.remove(fn);
}

void _emit(QueueEvent event, QueueEntry entry, [Object? result]) {
  for (final l in _listeners.toList()) {
    try {
      l(event, entry, result);
    } catch (_) {}
  }
}

const _maxRetries = 8;

// Change subscribers (queue contents changed) — used by the offline banner / queue sheet.
final _changes = StreamController<List<QueueEntry>>.broadcast();

/// Fires immediately with the current queue, then on every change. Returns the unsubscribe.
void Function() onQueueChange(void Function(List<QueueEntry> entries) fn) {
  final sub = _changes.stream.listen(fn);
  _readQueue().then(fn, onError: (_) {});
  return sub.cancel;
}

Future<List<QueueEntry>> _readQueue() async {
  final raw = await Storage.getJSON<List<dynamic>>(StorageKeys.offlineQueue, const []);
  final out = <QueueEntry>[];
  for (final e in raw) {
    try {
      out.add(QueueEntry.fromJson((e as Map).cast<String, dynamic>()));
    } catch (_) {}
  }
  return out;
}

Future<void> _writeQueue(List<QueueEntry> q) async {
  await Storage.setJSON(StorageKeys.offlineQueue, q.map((e) => e.toJson()).toList());
  _changes.add(q);
}

Future<List<QueueEntry>> getQueuedEntries([String? kind]) async {
  final q = await _readQueue();
  return kind != null ? q.where((e) => e.meta.kind == kind).toList() : q;
}

/// Drop one queued write (user chose "Discard" in the queue sheet). Emits 'failed' so screens clear their pending state.
Future<void> removeQueueEntry(String id) async {
  final q = await _readQueue();
  final entry = q.where((e) => e.id == id).firstOrNull;
  if (entry == null) return;
  await _writeQueue(q.where((e) => e.id != id).toList());
  _emit(QueueEvent.failed, entry.copyWith(lastError: 'Discarded by user'));
}

/// Alias for [removeQueueEntry].
Future<void> removeEntry(String id) => removeQueueEntry(id);

/// Human-readable fallback for entries queued without a `label`.
String describeQueueEntry(QueueEntry e) {
  if (e.meta.label != null) return e.meta.label!;
  final b = e.body is Map ? (e.body as Map) : const {};
  switch (e.meta.kind) {
    case 'attendance-save':
      final entries = b['entries'];
      final date = b['date'];
      return 'Attendance sheet · ${entries is List ? '${entries.length} students' : ''}${date != null && date.toString().isNotEmpty ? ' · $date' : ''}'.replaceFirst(RegExp(r' · $'), '');
    case 'marks-save':
      final marks = b['marks'];
      return 'Marks entry · ${marks is List ? '${marks.length} students' : 'results'}';
    case 'chat-message':
      final text = b['text'];
      return text is String && text.isNotEmpty ? 'Message: “${text.length > 40 ? '${text.substring(0, 40)}…' : text}”' : 'Chat attachment';
    case 'homework-submit':
      return 'Homework submission';
    default:
      return e.meta.kind.replaceAll('-', ' ');
  }
}

String _newId() {
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final r = Random();
  final rand = List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
  return '${DateTime.now().millisecondsSinceEpoch}-$rand';
}

Future<QueueEntry> enqueue({required String path, required String method, required Object? body, required QueueMeta meta}) async {
  final q = await _readQueue();
  // One pending write per clientId (latest wins) — same as the web queue.
  final filtered = q.where((e) => !(e.meta.kind == meta.kind && e.meta.clientId == meta.clientId)).toList();
  final full = QueueEntry(id: _newId(), path: path, method: method, body: body, createdAt: DateTime.now().millisecondsSinceEpoch, retryCount: 0, meta: meta);
  filtered.add(full);
  await _writeQueue(filtered);
  return full;
}

class SendOrQueueResult<T> {
  final bool queued;
  final T? result;
  const SendOrQueueResult({required this.queued, this.result});
}

/// Send now when online; otherwise persist and replay later.
/// Resolves `queued:true` when stored, `queued:false, result` when sent.
/// Throws on a definitive (non-network) server error.
Future<SendOrQueueResult<T>> sendOrQueue<T>(String path, Object? body, QueueMeta meta, [String method = 'POST']) async {
  final online = await isOnlineNow();
  if (!online) {
    await enqueue(path: path, method: method, body: body, meta: meta);
    return const SendOrQueueResult(queued: true);
  }
  try {
    final result = await api<T>(path, method: method, body: body);
    return SendOrQueueResult(queued: false, result: result);
  } catch (e) {
    if (isNetworkError(e)) {
      await enqueue(path: path, method: method, body: body, meta: meta);
      return const SendOrQueueResult(queued: true);
    }
    rethrow;
  }
}

class FlushResult {
  final int sent;
  final int failed;
  final int remaining;
  const FlushResult({required this.sent, required this.failed, required this.remaining});
}

var _flushing = false;

/// Replay queued writes in order. Safe to call repeatedly.
Future<FlushResult> flushOfflineQueue() async {
  if (_flushing) return FlushResult(sent: 0, failed: 0, remaining: (await _readQueue()).length);
  _flushing = true;
  var sent = 0;
  var failed = 0;
  try {
    var q = await _readQueue();
    for (final entry in q.toList()) {
      try {
        final result = await api<Object?>(entry.path, method: entry.method, body: entry.body);
        q = q.where((e) => e.id != entry.id).toList();
        await _writeQueue(q);
        sent++;
        _emit(QueueEvent.flushed, entry, result);
      } catch (e) {
        final status = e is ApiError ? e.status : 0;
        // Not this write's fault, and the next one would get the same answer: still offline, the link is rate
        // limited, the session needs a refresh the server would not give, or a captive portal answered with
        // its sign-in page. Keep every entry, count no retry (eight resumes without signal used to dead-letter
        // a day's attendance), and stop the pass. Only answers from the server count towards [_maxRetries].
        if (isNetworkError(e) || (e is ApiError && (status == 429 || status == 401 || (e.isHtml && status < 400)))) {
          entry.lastError = errorMessage(e);
          q = q.map((x) => x.id == entry.id ? entry : x).toList();
          await _writeQueue(q);
          break;
        }
        if (e is ApiError && status >= 400 && status < 500) {
          q = q.where((x) => x.id != entry.id).toList();
          await _writeQueue(q);
          failed++;
          _emit(QueueEvent.failed, entry.copyWith(lastError: e.message), e);
          continue;
        }
        entry.retryCount += 1;
        entry.lastError = errorMessage(e);
        if (entry.retryCount >= _maxRetries) {
          q = q.where((x) => x.id != entry.id).toList();
          await _writeQueue(q);
          failed++;
          _emit(QueueEvent.deadLetter, entry, e);
        } else {
          q = q.map((x) => x.id == entry.id ? entry : x).toList();
          await _writeQueue(q);
        }
      }
    }
    return FlushResult(sent: sent, failed: failed, remaining: q.length);
  } finally {
    _flushing = false;
  }
}

class OfflineQueueNotifier extends Notifier<List<QueueEntry>> {
  @override
  List<QueueEntry> build() {
    final sub = _changes.stream.listen((q) => state = q);
    ref.onDispose(sub.cancel);
    _readQueue().then((q) => state = q, onError: (_) {});
    return const [];
  }
}

/// Queue contents for the OfflineBanner / OfflineQueueSheet. `ref.watch(offlineQueueProvider).length` = pending count.
final offlineQueueProvider = NotifierProvider<OfflineQueueNotifier, List<QueueEntry>>(OfflineQueueNotifier.new);

/// CONVENTIONS.md name for the same provider.
final queueProvider = offlineQueueProvider;

/// Pending write count.
final offlineQueueCountProvider = Provider<int>((ref) => ref.watch(offlineQueueProvider).length);
