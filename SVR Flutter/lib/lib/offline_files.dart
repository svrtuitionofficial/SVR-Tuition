/// Files the student pinned for offline use (homework material, class materials).
/// The bytes live in the persistent download cache (`downloads.dart`, keyed by URL, so `openFile(url)` already
/// opens them offline); this is only the index the Downloads screen and the save buttons read.
library;

import 'dart:async';
import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../core/api.dart';
import '../core/storage.dart';
import 'device_tier.dart' show downloadConcurrency;
import 'downloads.dart';
import 'pool.dart';

const kOfflineFilesKey = 'svr:offline-files';

enum OfflineKind { homework, material }

class OfflineItem {
  /// Same URL/path the screen opens with `openFile` — the cache key.
  final String url;
  /// File name on disk (extension drives the viewer).
  final String name;
  final String title;
  final OfflineKind kind;
  /// ISO timestamp, null until saved.
  final String? savedAt;
  final int bytes;
  const OfflineItem({required this.url, required this.name, required this.title, required this.kind, this.savedAt, this.bytes = 0});

  Map<String, dynamic> toJson() => {'url': url, 'name': name, 'title': title, 'kind': kind.name, 'savedAt': savedAt, 'bytes': bytes};
  factory OfflineItem.fromJson(Map<String, dynamic> j) => OfflineItem(
        url: (j['url'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        kind: OfflineKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => OfflineKind.material),
        savedAt: j['savedAt'] is String ? j['savedAt'] as String : null,
        bytes: j['bytes'] is num ? (j['bytes'] as num).toInt() : 0,
      );
}

/// Best on-disk name: the stored file name, else the URL's last path segment when it has an extension, else the title.
String offlineFileName({String? fileName, required String url, required String title}) {
  if (fileName != null && fileName.trim().isNotEmpty) return fileName.trim();
  final seg = Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
  if (RegExp(r'\.[A-Za-z0-9]{1,5}$').hasMatch(seg)) return seg; // pathSegments are already percent-decoded
  return title.trim().isEmpty ? 'file' : title.trim();
}

List<OfflineItem>? _items;
final _changes = StreamController<List<OfflineItem>>.broadcast();
final _inflight = <String, Future<OfflineItem>>{};

/// Saved items, newest first.
Future<List<OfflineItem>> listOffline() async {
  if (_items != null) return _items!;
  final raw = await Storage.getJSON<Object?>(kOfflineFilesKey, null);
  return _items ??= raw is List ? raw.whereType<Map>().map((m) => OfflineItem.fromJson(m.cast<String, dynamic>())).where((i) => i.url.isNotEmpty).toList() : <OfflineItem>[];
}

Future<bool> isSavedOffline(String url) async => (await listOffline()).any((i) => i.url == url);

Future<void> _write(List<OfflineItem> items) async {
  _items = List.unmodifiable(items);
  _changes.add(_items!);
  await Storage.setJSON(kOfflineFilesKey, [for (final i in items) i.toJson()]);
}

/// Follow our API's auth-checked redirects to the real host. Drive answers file routes with its HTML
/// `/preview` page, so that becomes the direct-download form (same mapping as the backend's /api/files/download).
Future<String> _directUrl(String url) async {
  var u = absoluteApiUrl(url);
  for (var hop = 0; hop < 3 && isApiOrigin(u); hop++) {
    final next = await resolveFileUrl(u);
    if (next == u) break;
    u = next;
  }
  final drive = RegExp(r'drive\.google\.com/file/d/([\w-]+)').firstMatch(u)?.group(1);
  return drive == null ? u : 'https://drive.google.com/uc?export=download&id=$drive';
}

/// `.pdf` / `.png` / `.jpg` from the magic bytes when [name] has no extension, so the viewer can open it.
String withSniffedExtension(String name, List<int> head) {
  if (RegExp(r'\.[A-Za-z0-9]{1,5}$').hasMatch(name)) return name;
  bool starts(List<int> sig) => head.length >= sig.length && Iterable<int>.generate(sig.length).every((i) => head[i] == sig[i]);
  if (starts(const [0x25, 0x50, 0x44, 0x46])) return '$name.pdf';
  if (starts(const [0x89, 0x50, 0x4E, 0x47])) return '$name.png';
  if (starts(const [0xFF, 0xD8, 0xFF])) return '$name.jpg';
  return name;
}

/// A web page where a document was expected (Drive viewer, sign-in or virus-scan interstitial).
bool looksLikeHtml(List<int> head) {
  final s = String.fromCharCodes(head.take(256)).trimLeft().toLowerCase();
  return s.startsWith('<!doctype html') || s.startsWith('<html');
}

Future<OfflineItem> _save(OfflineItem item, void Function(int, int)? onProgress, bool direct) async {
  // `direct`: the URL itself streams the file (question-paper download route) — probing it for a redirect first
  // would download it twice.
  final src = direct ? absoluteApiUrl(item.url) : await _directUrl(item.url);
  final tmp = await downloadToCache(DownloadItem(url: src, name: item.name, resolveRedirect: false), onProgress: onProgress);
  final head = await tmp.openRead(0, 256).fold<List<int>>([], (a, b) => a..addAll(b));
  if (looksLikeHtml(head) && !RegExp(r'\.html?$', caseSensitive: false).hasMatch(item.name)) {
    // ponytail: Drive files over ~100 MB or not link-shared land here too; they stay online-only.
    await deleteCached(src);
    throw Exception('This file can only be opened online.');
  }
  // Re-home the bytes under the URL the screens open with, so openFile(item.url) finds them offline.
  final name = withSniffedExtension(item.name, head);
  final dir = await cacheDirFor(item.url);
  final target = File('${dir.path}${Platform.pathSeparator}${safeName(name)}');
  var file = tmp;
  if (tmp.path != target.path) {
    await dir.create(recursive: true);
    for (final f in dir.listSync().whereType<File>()) {
      if (f.path != tmp.path) f.deleteSync(); // cachedFile() takes the first file: leave exactly one
    }
    file = await tmp.rename(target.path);
    if (tmp.parent.path != dir.path) await deleteCached(src);
  }
  final saved = OfflineItem(url: item.url, name: name, title: item.title, kind: item.kind, savedAt: DateTime.now().toUtc().toIso8601String(), bytes: await file.length());
  await _write([saved, for (final i in await listOffline()) if (i.url != item.url) i]);
  return saved;
}

/// Download and index [item]. A second call for the same URL joins the running download. [direct]: the URL
/// serves the bytes itself (no redirect / Drive-preview resolution).
Future<OfflineItem> saveOffline(OfflineItem item, {void Function(int written, int total)? onProgress, bool direct = false}) {
  final running = _inflight[item.url];
  if (running != null) return running;
  return _inflight[item.url] = _save(item, onProgress, direct).whenComplete(() => _inflight.remove(item.url));
}

/// Outcome of [saveAllOffline]. [skipped] were already saved; [failed] errored (see [firstError]).
class BulkSaveResult {
  final int total, saved, skipped, failed;
  final bool cancelled, outOfSpace;
  final Object? firstError;
  const BulkSaveResult({required this.total, required this.saved, required this.skipped, required this.failed, this.cancelled = false, this.outOfSpace = false, this.firstError});
}

/// The phone ran out of storage (ENOSPC on Android/iOS, ERROR_DISK_FULL / HANDLE_DISK_FULL on Windows tests).
bool isOutOfSpace(Object e) {
  if (e is! FileSystemException) return false;
  final os = e.osError;
  return os?.errorCode == 28 || os?.errorCode == 112 || os?.errorCode == 39 || '${os?.message} ${e.message}'.toLowerCase().contains('no space');
}

const outOfSpaceMessage = 'Not enough storage space on this phone. Free up some space and try again.';

/// "Save all for offline": [items] not already saved are downloaded [concurrency]-wide (device budget by
/// default). [onProgress] gets (finished, toSave). [signal] stops new downloads (running ones finish); running
/// out of space stops the batch too. Never throws for a single file; [save] is injectable for tests.
Future<BulkSaveResult> saveAllOffline(
  List<OfflineItem> items, {
  AbortController? signal,
  void Function(int done, int total)? onProgress,
  int? concurrency,
  bool direct = false,
  Future<OfflineItem> Function(OfflineItem item)? save,
}) async {
  final have = {for (final i in await listOffline()) i.url};
  final seen = <String>{};
  final unique = [for (final i in items) if (i.url.isNotEmpty && seen.add(i.url)) i];
  final todo = [for (final i in unique) if (!have.contains(i.url)) i];
  final ctl = signal ?? AbortController();
  var done = 0, saved = 0, failed = 0;
  var outOfSpace = false;
  Object? firstError;
  onProgress?.call(0, todo.length);
  await runPool<OfflineItem, void>(todo, concurrency ?? downloadConcurrency, (item, _) async {
    try {
      await (save ?? (i) => saveOffline(i, direct: direct))(item);
      saved++;
    } catch (e) {
      failed++;
      firstError ??= e;
      if (isOutOfSpace(e)) {
        outOfSpace = true;
        ctl.abort();
      }
    } finally {
      done++;
      onProgress?.call(done, todo.length);
    }
  }, ctl);
  return BulkSaveResult(
    total: unique.length,
    saved: saved,
    skipped: unique.length - todo.length,
    failed: failed,
    cancelled: ctl.aborted && !outOfSpace && done < todo.length,
    outOfSpace: outOfSpace,
    firstError: firstError,
  );
}

Future<void> removeOffline(String url) async {
  await deleteCached(url);
  await _write([for (final i in await listOffline()) if (i.url != url) i]);
}

/// Pull-to-refresh on Downloads: drop entries whose bytes the OS already cleared, so the list only shows
/// files that open offline. Returns how many were dropped.
Future<int> pruneMissingOffline() async {
  final items = await listOffline();
  final kept = <OfflineItem>[];
  for (final i in items) {
    if (await cachedFile(i.url) != null) kept.add(i);
  }
  if (kept.length != items.length) await _write(kept);
  return items.length - kept.length;
}

Future<void> removeAllOffline() async {
  for (final i in await listOffline()) {
    await deleteCached(i.url);
  }
  await _write(const []);
}

class OfflineFilesNotifier extends Notifier<List<OfflineItem>> {
  @override
  List<OfflineItem> build() {
    final sub = _changes.stream.listen((l) => state = l);
    ref.onDispose(sub.cancel);
    if (_items == null) listOffline().then((l) => state = l, onError: (_) {});
    return _items ?? const [];
  }
}

/// Live offline index: `ref.watch(offlineFilesProvider)`; save buttons and the Downloads screen update together.
final offlineFilesProvider = NotifierProvider<OfflineFilesNotifier, List<OfflineItem>>(OfflineFilesNotifier.new);
