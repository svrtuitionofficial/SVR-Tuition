// Guards for the performance pass: file-backed read cache, one in-flight request per cache key, upload
// banner emitting on whole-percent changes only, and memoised text styles.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/core/disk_cache.dart';
import 'package:svr_tuition/hooks/use_async_data.dart';
import 'package:svr_tuition/lib/avatar_gender.dart';
import 'package:svr_tuition/lib/isolates.dart';
import 'package:svr_tuition/lib/upload_progress.dart';
import 'package:svr_tuition/screens/shared/notifications/notification_feed.dart';
import 'package:svr_tuition/theme/theme.dart';
import 'package:svr_tuition/ui/text.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // An unmocked platform channel never completes inside the test binding, which would leave every
  // useAsyncData hydration (DiskCache.get) hanging; point path_provider at a temp dir for the whole file.
  late Directory tmp;
  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('svr-cache-test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method == 'getApplicationSupportDirectory' ? tmp.path : null,
    );
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
    await tmp.delete(recursive: true);
  });

  group('DiskCache', () {
    setUp(DiskCache.clear);

    test('overlapping writes commit in order and clear fences older writes', () async {
      await Future.wait([
        DiskCache.set('k', List.filled(100000, 1)),
        DiskCache.set('k', 'latest'),
      ]);
      expect(await DiskCache.get('k') == 'latest', isTrue);
      await Future.wait([
        DiskCache.set('k', List.filled(100000, 1)),
        DiskCache.clear(),
        DiskCache.set('new', 'next'),
      ]);
      expect(await DiskCache.get('k') == null, isTrue);
      expect(await DiskCache.get('new'), 'next');
    });

    test('round-trips JSON under a filesystem-safe name, prunes by age, clears', () async {
      const key = 'svr:cache:admin-payments-data';
      await DiskCache.set(key, {'at': 1, 'value': [1, 2, 3]});
      expect(await DiskCache.get(key), {'at': 1, 'value': [1, 2, 3]});
      expect(await DiskCache.get('missing'), isNull);

      expect(await DiskCache.prune(const Duration(days: 1)), 0);
      expect(await DiskCache.get(key), isNotNull);
      // Age zero: everything is older than "now".
      expect(await DiskCache.prune(Duration.zero), 1);
      expect(await DiskCache.get(key), isNull);

      await DiskCache.set(key, 'x');
      await DiskCache.clear();
      expect(await DiskCache.get(key), isNull);
    });
  });

  test('a previous session cannot share or evict the next session request', () async {
    final old = Completer<int>();
    final current = Completer<int>();
    final first = sharedInflight('same', () => old.future);
    clearMemoryCache();
    final second = sharedInflight('same', () => current.future);
    old.complete(1);
    expect(await first, 1);
    final third = sharedInflight('same', () async => 3);
    current.complete(2);
    expect(await second, 2);
    expect(await third, 2);
  });

  test('sharedInflight issues one request per key while it is pending', () async {
    var calls = 0;
    final gate = Completer<int>();
    Future<int> fetcher() {
      calls++;
      return gate.future;
    }

    final a = sharedInflight('k', fetcher);
    final b = sharedInflight('k', fetcher);
    final other = sharedInflight('other', fetcher);
    expect(calls, 2, reason: 'same key shares the pending future; a different key does not');
    gate.complete(42);
    expect(await a, 42);
    expect(await b, 42);
    expect(await other, 42);
    // Settled: the next call for the key fetches again.
    sharedInflight('k', fetcher);
    expect(calls, 3);
  });

  test('upload progress emits only when the whole percent changes', () async {
    final emits = <int>[];
    final sub = subscribeUploads((jobs) => emits.add(jobs.length));
    final id = startUploadJob('a.pdf', 1000);
    updateUploadJob(id, 1, 1000); // 0%
    updateUploadJob(id, 5, 1000); // 0%
    updateUploadJob(id, 10, 1000); // 1%
    updateUploadJob(id, 14, 1000); // 1%
    finishUploadJob(id);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    // initial snapshot + start + one percent step + finish
    expect(emits.length, 4);
  });

  test('textStyleFor returns the same instance for the same variant/tone/palette', () {
    final a = textStyleFor(TextVariant.body, lightColors, TextTone.muted);
    final b = textStyleFor(TextVariant.body, lightColors, TextTone.muted);
    expect(identical(a, b), isTrue);
    expect(identical(a, textStyleFor(TextVariant.body, darkColors, TextTone.muted)), isFalse);
  });

  group('notification feed', () {
    NotificationItem item(String id, DateTime at, {bool read = false, NotificationKind kind = NotificationKind.announcement}) =>
        NotificationItem(id: id, title: 't', message: 'm', createdAt: at.toUtc().toIso8601String(), kind: kind, isRead: read);

    test('mergeFeed returns the same list when nothing arrives, newest-first otherwise', () {
      final now = DateTime.now();
      final prev = [item('notif-1', now)];
      expect(identical(mergeFeed(prev, const []), prev), isTrue, reason: 'no-op patches must not rebuild or rewrite the cache');
      final merged = mergeFeed(prev, [item('msg-2', now.add(const Duration(minutes: 1))), item('notif-1', now, read: true)]);
      expect(merged.map((i) => i.id), ['msg-2', 'notif-1']);
      expect(merged.last.isRead, isTrue, reason: 'incoming wins on id clash');
    });

    test('rows bucket by calendar day, reminders pin to "due soon"', () {
      final today = DateTime.now();
      final start = DateTime(today.year, today.month, today.day).millisecondsSinceEpoch;
      final day = DateTime(today.year, today.month, today.day);
      expect(groupOf(item('a', day.add(const Duration(hours: 1))), start), NotificationGroup.today);
      expect(groupOf(item('b', day.subtract(const Duration(hours: 3))), start), NotificationGroup.yesterday);
      expect(groupOf(item('c', day.subtract(const Duration(days: 4))), start), NotificationGroup.thisWeek);
      expect(groupOf(item('d', day.subtract(const Duration(days: 30))), start), NotificationGroup.earlier);
      expect(groupOf(item('hw-1', day.subtract(const Duration(days: 30)), kind: NotificationKind.homeworkDue), start), NotificationGroup.dueSoon);
    });

    test('source and row id derive from the feed id', () {
      final m = item('msg-abc-123', DateTime.now());
      expect(m.source, NotificationSource.message);
      expect(m.rowId, 'abc-123');
      expect(item('hw-9', DateTime.now(), kind: NotificationKind.homeworkDue).isUnread, isFalse, reason: 'reminders never count as unread');
    });
  });

  test('encodeJson round-trips small values inline and large values via an isolate', () async {
    expect(await encodeJson({'a': 1}), '{"a":1}');
    final big = [for (var i = 0; i < 5000; i++) {'id': i, 'name': 'student $i'}];
    expect(await decodeJson(await encodeJson(big)), big);
  });

  test('avatar gender detection is memoised and stable', () {
    expect(detectGenderFromName('Priya Sharma'), detectGenderFromName('Priya Sharma'));
    expect(detectGenderFromName('Mrs. Kavitha'), CharacterGender.female);
    expect(detectGenderFromName('Mr. Arjun'), CharacterGender.male);
  });
}
