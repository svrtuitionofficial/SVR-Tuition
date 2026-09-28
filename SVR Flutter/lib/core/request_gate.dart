import 'dart:async';
import 'dart:collection';

import '../lib/device_profile.dart';

/// FIFO cap on concurrent requests. The limit is read on every acquire/release, so a live budget change
/// (battery saver) applies to the next request without draining the queue.
class RequestGate {
  final int Function() limit;
  RequestGate(this.limit);

  int _active = 0;
  final _waiting = Queue<Completer<void>>();

  int get active => _active;
  int get waiting => _waiting.length;

  Future<T> run<T>(Future<T> Function() task) async {
    if (_waiting.isEmpty && _active < limit()) {
      _active++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future; // _release() counted this request in before completing its turn
    }
    try {
      return await task();
    } finally {
      _release();
    }
  }

  void _release() {
    _active--;
    while (_waiting.isNotEmpty && _active < limit()) {
      _active++;
      _waiting.removeFirst().complete();
    }
  }
}

/// Shared by `api()` and the Supabase HTTP client (REST/RPC). Uploads, storage objects, auth and realtime are
/// not gated: a long upload must not block reads, and a token refresh must never queue behind the calls that need it.
final requestGate = RequestGate(() => perfBudget.requestConcurrency);
