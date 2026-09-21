// Port of scripts/check-pool.mts
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/pool.dart';

Future<void> sleep(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  test('1. concurrency cap + order preserved + rejection isolated', () async {
    var inFlight = 0;
    var peak = 0;
    final results = await runPool<int, int>([30, 10, 20, 5, 15], 2, (ms, i) async {
      inFlight++;
      peak = peak > inFlight ? peak : inFlight;
      await sleep(ms);
      inFlight--;
      if (i == 2) throw Exception('boom');
      return ms * 2;
    });
    expect(peak, 2, reason: 'never more than 2 in flight');
    expect(results.map((r) => r is Fulfilled ? 'fulfilled' : 'rejected').toList(), ['fulfilled', 'fulfilled', 'rejected', 'fulfilled', 'fulfilled']);
    expect(results.whereType<Fulfilled<int>>().map((r) => r.value).toList(), [60, 20, 10, 30]);
  });

  test('2. abort stops picking new items; unpicked slots are rejected, not null', () async {
    final ctrl = AbortController();
    final started = <int>[];
    final results = await runPool<int, int>([1, 2, 3, 4], 1, (n, _) async {
      started.add(n);
      if (n == 2) ctrl.abort();
      await sleep(1);
      return n;
    }, ctrl);
    expect(started, [1, 2]);
    expect(results.whereType<Fulfilled<int>>().length, 2);
    expect(results.length, 4);
    expect(results.whereType<Rejected<int>>().length, 2);
  });

  test('3. empty input and oversized concurrency are fine', () async {
    expect(await runPool<int, int>([], 8, (_, _) async => 1), isEmpty);
    expect((await runPool<int, int>([1], 8, (n, _) async => n))[0], isA<Fulfilled<int>>());
  });
}
