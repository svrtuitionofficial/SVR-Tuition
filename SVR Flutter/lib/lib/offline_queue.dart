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
  bool failed;
  final QueueMeta meta;
  QueueEntry({required this.id, required this.path, required this.method, required this.body, required this.createdAt, required this.retryCount, this.lastError, this.failed = false, required this.meta});

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'method': method,
        'body': body,
        'createdAt': createdAt,
        'retryCount': retryCount,
        if (failed) 'failed': true,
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
        failed: j['failed'] == true,
        meta: QueueMeta.fromJson((j['meta'] as Map?)?.cast<String, dynamic>() ?? const {}),
      );
  QueueEntry copyWith({String? lastError}) => QueueEntry(id: id, path: path, method: method, body: body, createdAt: createdAt, retryCount: retryCount, lastError: lastError ?? this.lastError, failed: failed, meta: meta);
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

Future<void> _pendingMutation = Future.value();

Future<T> _mutateQueue<T>(T Function(List<QueueEntry>) change) {
  final result = _pendingMutation.then((_) async {
    final queue = await _readQueue();
    final value = change(queue);
    await _writeQueue(queue);
    return value;
  });
  _pendingMutation = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
  return result;
}

Future<List<QueueEntry>> getQueuedEntries([String? kind]) async {
  final q = await _readQueue();
  return kind != null ? q.where((e) => e.meta.kind == kind && !e.failed).toList() : q;
}

/// Drop one queued write (user chose "Discard" in the queue sheet). Emits 'failed' so screens clear their pending state.
Future<void> removeQueueEntry(String id) async {
  final entry = await _mutateQueue((queue) {
    final index = queue.indexWhere((item) => item.id == id);
    return index < 0 ? null : queue.removeAt(index);
  });
  if (entry != null) _emit(QueueEvent.failed, entry.copyWith(lastError: 'Discarded by user'));
}

Future<void> retryFailedQueueEntry(String id) async {
  if (_flushing) return;
  final reset = await _mutateQueue((queue) {
    final entry = queue.where((item) => item.id == id && item.failed).firstOrNull;
    if (entry == null) return false;
    entry.failed = false;
    entry.retryCount = 0;
    entry.lastError = null;
    return true;
  });
  if (reset) await flushOfflineQueue();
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
  final full = QueueEntry(id: _newId(), path: path, method: method, body: body, createdAt: DateTime.now().millisecondsSinceEpoch, retryCount: 0, meta: meta);
  await _mutateQueue((queue) {
    queue.removeWhere((entry) => entry.meta.kind == meta.kind && entry.meta.clientId == meta.clientId);
    queue.add(full);
  });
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
    final snapshot = await _readQueue();
    for (final entry in snapshot) {
      if (entry.failed || !(await _readQueue()).any((current) => current.id == entry.id)) continue;
      try {
        final result = await api<Object?>(entry.path, method: entry.method, body: entry.body);
        await _mutateQueue((queue) => queue.removeWhere((current) => current.id == entry.id));
        sent++;
        _emit(QueueEvent.flushed, entry, result);
      } catch (e) {
        final status = e is ApiError ? e.status : 0;
        if (status == 401) break;
        final rejected = status >= 400 && status < 500 && status != 429;
        if (!rejected) entry.retryCount += 1;
        entry.failed = rejected || entry.retryCount >= _maxRetries;
        entry.lastError = errorMessage(e);
        await _mutateQueue((queue) {
          final index = queue.indexWhere((current) => current.id == entry.id);
          if (index >= 0) queue[index] = entry;
        });
        if (entry.failed) {
          failed++;
          _emit(rejected ? QueueEvent.failed : QueueEvent.deadLetter, entry, e);
        } else if (isNetworkError(e)) {
          break;
        }
      }
    }
    return FlushResult(sent: sent, failed: failed, remaining: (await _readQueue()).length);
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
