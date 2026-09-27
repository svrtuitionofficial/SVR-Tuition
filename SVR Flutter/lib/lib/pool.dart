/// Cooperative cancellation token (stands in for the DOM `AbortSignal`).
class AbortController {
  bool aborted = false;
  void abort() => aborted = true;
}

/// `PromiseSettledResult<R>`.
sealed class Settled<R> {
  const Settled();
}

class Fulfilled<R> extends Settled<R> {
  final R value;
  const Fulfilled(this.value);
}

class Rejected<R> extends Settled<R> {
  final Object reason;
  final StackTrace? stack;
  const Rejected(this.reason, [this.stack]);
}

/// Run `worker` over `items` with at most `concurrency` in flight. Never throws;
/// each slot is a [Settled] in input order. Stops picking new items once `signal` aborts.
Future<List<Settled<R>>> runPool<T, R>(
  List<T> items,
  int concurrency,
  Future<R> Function(T item, int index) worker, [
  AbortController? signal,
]) async {
  final results = List<Settled<R>?>.filled(items.length, null);
  var next = 0;
  Future<void> lane() async {
    while (next < items.length && !(signal?.aborted ?? false)) {
      final i = next++;
      try {
        results[i] = Fulfilled(await worker(items[i], i));
      } catch (reason, stack) {
        results[i] = Rejected(reason, stack);
      }
    }
  }

  final lanes = concurrency < items.length ? concurrency : items.length;
  await Future.wait(List.generate(lanes < 1 ? 1 : lanes, (_) => lane()));
  return [for (final r in results) r ?? Rejected<R>(Exception('Aborted'))];
}
