import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:svr_tuition/lib/downloads.dart';
import 'package:svr_tuition/lib/offline_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('file naming, extension sniffing and HTML detection', () {
    expect(offlineFileName(fileName: 'Notes Ch 3.pdf', url: 'https://x.test/a', title: 'T'), 'Notes Ch 3.pdf');
    expect(offlineFileName(url: 'https://x.test/files/worksheet%201.docx?sig=1', title: 'T'), 'worksheet 1.docx');
    expect(offlineFileName(url: '/api/student/homework/42/material', title: 'Algebra HW'), 'Algebra HW');
    expect(offlineFileName(url: '/api/files/view?token=abc', title: '  '), 'file');

    expect(withSniffedExtension('Algebra HW', utf8.encode('%PDF-1.7')), 'Algebra HW.pdf');
    expect(withSniffedExtension('scan', const [0x89, 0x50, 0x4E, 0x47, 0x0D]), 'scan.png');
    expect(withSniffedExtension('photo', const [0xFF, 0xD8, 0xFF, 0xE0]), 'photo.jpg');
    expect(withSniffedExtension('notes.pdf', const [0xFF, 0xD8, 0xFF]), 'notes.pdf');
    expect(withSniffedExtension('blob', const [1, 2]), 'blob');

    expect(looksLikeHtml(utf8.encode('\n  <!DOCTYPE html><html>')), isTrue);
    expect(looksLikeHtml(utf8.encode('<html lang="en">')), isTrue);
    expect(looksLikeHtml(utf8.encode('%PDF-1.4')), isFalse);
  });

  test('OfflineItem JSON round trip tolerates junk', () {
    const item = OfflineItem(url: 'u', name: 'n.pdf', title: 't', kind: OfflineKind.homework, savedAt: '2026-03-01T10:00:00Z', bytes: 42);
    final back = OfflineItem.fromJson(item.toJson());
    expect((back.url, back.name, back.title, back.kind, back.savedAt, back.bytes), ('u', 'n.pdf', 't', OfflineKind.homework, '2026-03-01T10:00:00Z', 42));
    final junk = OfflineItem.fromJson({'url': 'u', 'kind': 'nope', 'savedAt': 5, 'bytes': 'x'});
    expect((junk.kind, junk.savedAt, junk.bytes), (OfflineKind.material, null, 0));
  });

  group('index', () {
    late Directory tmp;
    const a = 'https://files.example.com/a.pdf';
    const b = 'https://files.example.com/b.pdf';

    setUpAll(() async {
      tmp = await Directory.systemTemp.createTemp('svr-offline-test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
      SharedPreferences.setMockInitialValues({
        kOfflineFilesKey: jsonEncode([
          const OfflineItem(url: a, name: 'a.pdf', title: 'A', kind: OfflineKind.material, bytes: 3).toJson(),
          const OfflineItem(url: b, name: 'b.pdf', title: 'B', kind: OfflineKind.homework, bytes: 4).toJson(),
        ]),
      });
    });
    tearDownAll(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
      await tmp.delete(recursive: true);
    });

    Future<File> seed(String url, String name) async {
      final dir = await cacheDirFor(url);
      await dir.create(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$name').writeAsBytes([1, 2, 3]);
    }

    test('reads, removes one (index + cached bytes) and removes all; the provider follows', () async {
      await seed(a, 'a.pdf');
      await seed(b, 'b.pdf');
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.listen(offlineFilesProvider, (_, _) {});

      expect((await listOffline()).map((i) => i.url), [a, b]);
      expect(await isSavedOffline(a), isTrue);
      expect(await cachedFile(a), isNotNull);

      await removeOffline(a);
      await Future<void>.delayed(Duration.zero);
      expect(await isSavedOffline(a), isFalse);
      expect(await cachedFile(a), isNull);
      expect(await cachedFile(b), isNotNull);
      expect(container.read(offlineFilesProvider).map((i) => i.url), [b]);
      final persisted = jsonDecode((await SharedPreferences.getInstance()).getString(kOfflineFilesKey)!) as List;
      expect(persisted.length, 1);

      await removeAllOffline();
      await Future<void>.delayed(Duration.zero);
      expect(await listOffline(), isEmpty);
      expect(await cachedFile(b), isNull);
      expect(container.read(offlineFilesProvider), isEmpty);
    });
  });
}
