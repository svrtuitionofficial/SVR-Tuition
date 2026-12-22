import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../lib/isolates.dart';

/// Matches cache envelopes written as `{"at":<epochMs>,...}` so [pruneCache] can check age without decoding MBs.
final _leadingAtRe = RegExp(r'^\s*\{\s*"at"\s*:\s*(\d+)\s*[,}]');

/// AsyncStorage replacement. Namespaced keys so role data never collides.
class Storage {
  Storage._();

  static SharedPreferences? _prefs;

  static Future<SharedPreferences> get _p async => _prefs ??= await SharedPreferences.getInstance();

  /// Call once at startup so synchronous reads (e.g. theme) are available immediately.
  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  static Future<T> getJSON<T>(String key, T fallback) async {
    try {
      final raw = (await _p).getString(key);
      if (raw == null) return fallback;
      return (await decodeJson(raw)) as T;
    } catch (_) {
      return fallback;
    }
  }

  /// Synchronous read after [init]; returns [fallback] when not initialised or missing.
  static T getJSONSync<T>(String key, T fallback) {
    try {
      final raw = _prefs?.getString(key);
      if (raw == null) return fallback;
      return jsonDecode(raw) as T;
    } catch (_) {
      return fallback;
    }
  }

  static Future<void> setJSON(String key, Object? value) async {
    try {
      await (await _p).setString(key, await encodeJson(value));
    } catch (_) {}
  }

  static Future<void> remove(String key) async {
    try {
      await (await _p).remove(key);
    } catch (_) {}
  }

  /// Drop every key under [prefix] (sign-out wipes the whole read cache, not just the profile).
  static Future<void> removeByPrefix(String prefix) async {
    try {
      final p = await _p;
      for (final k in p.getKeys().where((k) => k.startsWith(prefix)).toList()) {
        await p.remove(k);
      }
    } catch (_) {}
  }

  static Future<List<String>> keysWithPrefix(String prefix) async {
    try {
      return (await _p).getKeys().where((k) => k.startsWith(prefix)).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Evict `{at, value}` cache entries older than [maxAge]. Runs once per launch so the read cache
  /// stays bounded on 2-3 GB phones instead of growing with every screen ever visited.
  static Future<int> pruneCache(String prefix, Duration maxAge) async {
    try {
      final p = await _p;
      final keys = p.getKeys().where((k) => k.startsWith(prefix)).toList();
      if (keys.isEmpty) return 0;
      final cutoff = DateTime.now().millisecondsSinceEpoch - maxAge.inMilliseconds;
      var removed = 0;
      for (final key in keys) {
        var stale = false;
        try {
          final raw = p.getString(key);
          if (raw != null) {
            final match = _leadingAtRe.firstMatch(raw);
            if (match != null) {
              final at = int.tryParse(match.group(1)!);
              if (at != null && at < cutoff) stale = true;
            } else {
              final decoded = await decodeJson(raw);
              final at = decoded is Map ? decoded['at'] : null; // non-{at,value} JSON is left alone, as in RN
              if (at is num && at < cutoff) stale = true;
            }
          }
        } catch (_) {
          stale = true; // unparseable = garbage
        }
        if (stale) {
          await p.remove(key);
          removed++;
        }
      }
      return removed;
    } catch (_) {
      return 0;
    }
  }
}

class StorageKeys {
  StorageKeys._();
  static const theme = 'svr:theme';
  static const cachePrefix = 'svr:cache:';
  static const offlineQueue = 'svr:offline-queue';
  static const pushToken = 'svr:push-token';
  static const splashSeen = 'svr:splash-seen';
}
