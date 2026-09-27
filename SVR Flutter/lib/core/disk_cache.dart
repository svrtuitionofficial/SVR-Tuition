import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../lib/isolates.dart';

/// File-per-key JSON store for screen payloads (the offline read cache).
///
/// SharedPreferences held this before: Android loads every key into memory on `getInstance()` — before the
/// first frame — and rewrites the whole file on each write, so a fortnight of visited screens (admin
/// payloads run to megabytes) was paid on every cold start. A file is read only by the screen that owns it,
/// and pruning goes by mtime, so nothing is decoded just to check its age.
class DiskCache {
  DiskCache._();

  static Directory? _dir;

  static Future<Directory> get _d async => _dir ??= await Directory('${(await getApplicationSupportDirectory()).path}/svr-cache').create(recursive: true);

  // Reversible and filesystem-safe for any key ('svr:cache:admin-payments-data' → base64url).
  static Future<File> _file(String key) async => File('${(await _d).path}/${base64Url.encode(utf8.encode(key))}.json');

  static Future<Object?> get(String key) async {
    try {
      final f = await _file(key);
      if (!await f.exists()) return null;
      // Big payloads parse off the UI isolate (threshold from the device budget).
      return await decodeJson(await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  static Future<void> set(String key, Object? value) async {
    try {
      final f = await _file(key);
      // Write-then-rename so a kill mid-write leaves the previous good entry, never a truncated file.
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(await encodeJson(value));
      await tmp.rename(f.path);
    } catch (_) {}
  }

  static Future<void> remove(String key) async {
    try {
      final f = await _file(key);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Sign-out: the next account must not read the previous account's screens.
  static Future<void> clear() async {
    try {
      final d = await _d;
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
    _dir = null;
  }

  /// Evict entries whose file is older than [maxAge]. Returns the number removed.
  static Future<int> prune(Duration maxAge) async {
    var removed = 0;
    try {
      final cutoff = DateTime.now().subtract(maxAge);
      await for (final e in (await _d).list()) {
        if (e is! File) continue;
        try {
          if ((await e.stat()).modified.isBefore(cutoff)) {
            await e.delete();
            removed++;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return removed;
  }
}
