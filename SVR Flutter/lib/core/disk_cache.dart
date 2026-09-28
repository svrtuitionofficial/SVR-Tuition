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
    File? f;
    try {
      f = await _file(key);
      if (!await f.exists()) return null;
      // Big payloads parse off the UI isolate (threshold from the device budget).
      return await decodeJson(await f.readAsString());
    } catch (_) {
      // Unreadable or not JSON (disk error, a write cut short by a full disk on an OS without atomic rename):
      // drop it so it is rebuilt by the next fetch instead of being re-read and re-failed on every mount.
      try {
        await f?.delete();
      } catch (_) {}
      return null;
    }
  }

  static Future<void> set(String key, Object? value) async {
    File? tmp;
    try {
      final f = await _file(key);
      // Write-then-rename so a kill mid-write leaves the previous good entry, never a truncated file.
      tmp = File('${f.path}.tmp');
      await tmp.writeAsString(await encodeJson(value));
      await tmp.rename(f.path);
    } catch (_) {
      // Disk full / unencodable value: the cache is best effort. Do not leave the partial file behind.
      try {
        await tmp?.delete();
      } catch (_) {}
    }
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

  /// Evict entries whose file is older than [maxAge], then the oldest of what is left until the cache fits in
  /// [maxBytes] (a fortnight of admin screens must not squeeze a 16 GB phone). Returns the number removed.
  static Future<int> prune(Duration maxAge, {int? maxBytes}) async {
    var removed = 0;
    try {
      final cutoff = DateTime.now().subtract(maxAge);
      final kept = <({File file, DateTime modified, int size})>[];
      await for (final e in (await _d).list()) {
        if (e is! File) continue;
        try {
          final s = await e.stat();
          if (s.modified.isBefore(cutoff)) {
            await e.delete();
            removed++;
          } else {
            kept.add((file: e, modified: s.modified, size: s.size));
          }
        } catch (_) {}
      }
      if (maxBytes != null) {
        var total = kept.fold<int>(0, (sum, k) => sum + k.size);
        kept.sort((a, b) => a.modified.compareTo(b.modified));
        for (final k in kept) {
          if (total <= maxBytes) break;
          try {
            await k.file.delete();
            total -= k.size;
            removed++;
          } catch (_) {}
        }
      }
    } catch (_) {}
    return removed;
  }
}
