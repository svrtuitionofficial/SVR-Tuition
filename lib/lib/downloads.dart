/// Download manager.
/// - Persistent cache: `Documents/downloads/<urlHash>/<name>` (survives restarts, visible in the iOS Files app).
/// - Cache-first: a file already on disk is reused, so re-opening is instant and works offline.
/// - Parallel batches sized by device tier, abortable, per-file failure isolation.
/// - "Save to device": Android asks once for a folder (Storage Access Framework, remembered), iOS is already in Files.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/api.dart';
import '../core/storage.dart';
import '../core/supabase.dart';
import 'device_tier.dart';
import 'pool.dart';

const _kSaveDir = 'svr:save-dir';
const _idleTimeout = Duration(seconds: 45);

class DownloadItem {
  final String url;
  final String name;
  final bool? resolveRedirect;
  const DownloadItem({required this.url, required this.name, this.resolveRedirect});
}

class BatchProgress {
  int done;
  int failed;
  final int total;
  BatchProgress({this.done = 0, this.failed = 0, required this.total});
  BatchProgress copy() => BatchProgress(done: done, failed: failed, total: total);
}

class DownloadManyResult {
  final List<File> files;
  final int failed;
  final bool cancelled;
  const DownloadManyResult({required this.files, required this.failed, required this.cancelled});
}

Directory? _docs;

/// Documents/downloads. Async once (path_provider), then cached for synchronous path building.
Future<Directory> downloadsDir() async {
  _docs ??= await getApplicationDocumentsDirectory();
  return Directory('${_docs!.path}${Platform.pathSeparator}downloads');
}

String safeName(String name) {
  final s = name.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_').replaceAll(RegExp(r'\s+'), '_');
  final cut = s.length > 100 ? s.substring(0, 100) : s;
  return cut.isEmpty ? 'file-${DateTime.now().millisecondsSinceEpoch}' : cut;
}

// djb2 — short, stable folder key per URL (query string included, so Drive fileIds stay distinct).
String _hash(String s) {
  var h = 5381;
  for (final c in s.codeUnits) {
    h = ((h * 33) ^ c) & 0xFFFFFFFF;
  }
  return h.toRadixString(36);
}

Future<Directory> _cacheDir(String url) async => Directory('${(await downloadsDir()).path}${Platform.pathSeparator}${_hash(absoluteApiUrl(url))}');

/// Local copy of a previously downloaded URL, or null.
Future<File?> cachedFile(String url) async {
  try {
    final dir = await _cacheDir(url);
    if (!dir.existsSync()) return null;
    final f = dir.listSync().whereType<File>().firstOrNull;
    return f != null && f.lengthSync() > 0 ? f : null;
  } catch (_) {
    return null;
  }
}

/// Download into the persistent cache (Bearer auth on our backend). Reuses an existing copy unless `force`.
Future<File> downloadToCache(
  DownloadItem item, {
  void Function(int bytesWritten, int totalBytes)? onProgress,
  AbortController? signal,
  bool force = false,
}) async {
  final abs = absoluteApiUrl(item.url);
  final dir = await _cacheDir(abs);
  final target = File('${dir.path}${Platform.pathSeparator}${safeName(item.name)}');
  if (!force && target.existsSync() && target.lengthSync() > 0) return target;
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final url = item.resolveRedirect == false ? abs : await resolveFileUrl(abs);
  final token = await getAccessToken();
  final headers = <String, String>{};
  if (isApiOrigin(url) && token != null) headers['Authorization'] = 'Bearer $token';
  final client = http.Client();
  IOSink? sink;
  try {
    // dart:io copies every header (incl. Authorization) onto followed redirects, so follow them by hand and
    // only keep the Bearer while the hop stays on our API origin.
    var current = Uri.parse(url);
    http.StreamedResponse res;
    for (var hop = 0;; hop++) {
      final req = http.Request('GET', current)..followRedirects = false;
      if (isApiOrigin(current.toString())) req.headers.addAll(headers);
      res = await client.send(req).timeout(const Duration(seconds: 30));
      final loc = res.headers['location'];
      if (res.statusCode < 300 || res.statusCode >= 400 || loc == null || loc.isEmpty || hop >= 5) break;
      unawaited(res.stream.drain<void>().catchError((_) {}));
      current = current.resolve(loc);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) throw ApiError(res.statusCode, 'Download failed (${res.statusCode})');
    final total = res.contentLength ?? 0;
    var written = 0;
    sink = target.openWrite();
    // Idle timeout between chunks: a stalled connection fails (and drops the partial file) instead of spinning
    // forever; a slow-but-moving download on 2G is never cut off.
    await for (final chunk in res.stream.timeout(_idleTimeout, onTimeout: (s) => s.addError(TimeoutException('Download stalled — no data for ${_idleTimeout.inSeconds}s. Check the connection and try again.', _idleTimeout)))) {
      if (signal?.aborted == true) throw Exception('Aborted');
      sink.add(chunk);
      written += chunk.length;
      onProgress?.call(written, total);
    }
    await sink.flush();
    await sink.close();
    sink = null;
    return target;
  } catch (e) {
    // Android streams straight into the target; drop a partial file so it is never treated as a cache hit.
    try {
      await sink?.close();
    } catch (_) {}
    try {
      if (target.existsSync()) target.deleteSync();
    } catch (_) {}
    rethrow;
  } finally {
    client.close();
  }
}

/// Download many files in parallel (concurrency from device tier). Never throws for a single file.
Future<DownloadManyResult> downloadMany(
  List<DownloadItem> items, {
  AbortController? signal,
  void Function(BatchProgress p)? onProgress,
  int? concurrency,
}) async {
  // ponytail: no free-space probe (RN Paths.availableDiskSpace has no dart:io equivalent); add via a platform channel if OOD writes bite.
  final p = BatchProgress(total: items.length);
  final results = await runPool<DownloadItem, File>(items, concurrency ?? downloadConcurrency, (item, _) async {
    try {
      final f = await downloadToCache(item, signal: signal);
      p.done++;
      return f;
    } catch (e) {
      p.failed++;
      rethrow;
    } finally {
      onProgress?.call(p.copy());
    }
  }, signal);
  final files = [for (final r in results) if (r is Fulfilled<File>) r.value];
  return DownloadManyResult(files: files, failed: items.length - files.length, cancelled: signal?.aborted == true);
}

/// Android: user-picked folder via the native picker (one prompt, remembered until revoked).
/// iOS / cancelled picker: null — Documents/downloads is already visible in the Files app.
Future<Directory?> getSaveDirectory([bool forcePick = false]) async {
  if (!Platform.isAndroid) return null;
  if (!forcePick) {
    final uri = await Storage.getJSON<String?>(_kSaveDir, null);
    if (uri != null && uri.isNotEmpty) {
      try {
        final d = Directory(uri);
        if (d.existsSync()) return d;
      } catch (_) {}
    }
  }
  try {
    final path = await FilePicker.getDirectoryPath(dialogTitle: 'Choose a folder');
    if (path == null) return null;
    await Storage.setJSON(_kSaveDir, path);
    return Directory(path);
  } catch (_) {
    return null;
  }
}

/// Copy cached files into the device folder. Returns how many landed.
Future<int> saveToDevice(List<File> files, Directory? dir) async {
  if (dir == null) return 0;
  var n = 0;
  for (final f in files) {
    try {
      await f.copy('${dir.path}${Platform.pathSeparator}${f.uri.pathSegments.last}');
      n++;
    } catch (_) {}
  }
  return n;
}
