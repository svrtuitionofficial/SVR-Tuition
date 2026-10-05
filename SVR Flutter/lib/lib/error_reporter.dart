/// Every crash, unhandled error and failed backend call is reported to the admin's System Health screen
/// (`report_app_error` RPC → `app_error_reports`). Works with or without Sentry.
///
/// - Deduped: one fingerprint per error site; repeats only bump a counter (server side too).
/// - Throttled: at most [_maxPerSession] reports per app run and one per fingerprint per 10 minutes.
/// - Offline-safe: reports that cannot be sent (offline, signed out, migration not applied yet) wait in local
///   storage and go out on the next [flushErrorReports].
/// - Private: no request bodies, no query strings, no names — message, trimmed stack, route path, app version.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/storage.dart';
import '../core/supabase.dart';

const _pendingKey = 'svr:error-reports:pending';
const _maxPending = 30;
const _maxPerSession = 40;
const _repeatWindow = Duration(minutes: 10);

/// Set by the app shell so reports carry the current screen path (no query string).
String Function()? errorRouteResolver;

final _lastSent = <String, DateTime>{};
var _sentThisSession = 0;
String? _appVersion;
var _flushing = false;

/// Stable short id for an error site: type + first frame inside this app + message shape (digits/ids masked).
String errorFingerprint(Object error, StackTrace? stack, {String kind = 'error'}) {
  final type = error.runtimeType.toString();
  final frame = (stack?.toString() ?? '').split('\n').map((l) => l.trim()).firstWhere(
        (l) => l.contains('package:svr_tuition/'),
        orElse: () => '',
      );
  // "#3 Foo.bar (package:svr_tuition/x.dart:12:7)" → "Foo.bar x.dart:12"
  final site = frame.replaceAll(RegExp(r'^#\d+\s+'), '').replaceAll(RegExp(r'\(package:svr_tuition/'), '').replaceAll(RegExp(r':\d+\)$'), '');
  final shape = error.toString().replaceAll(RegExp(r'[0-9a-f]{8}-[0-9a-f-]{27,}', caseSensitive: false), '<id>').replaceAll(RegExp(r'\d+'), '#');
  final source = '$kind|$type|$site|${shape.length > 120 ? shape.substring(0, 120) : shape}';
  // FNV-1a 64-bit, hex.
  var h = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = (BigInt.one << 64) - BigInt.one;
  for (final u in source.codeUnits) {
    h = ((h ^ BigInt.from(u)) * prime) & mask;
  }
  return h.toRadixString(16).padLeft(16, '0');
}

String _trimStack(StackTrace? st) {
  if (st == null) return '';
  final lines = st.toString().split('\n').where((l) => l.trim().isNotEmpty).take(25).join('\n');
  return lines.length > 7000 ? lines.substring(0, 7000) : lines;
}

String? _route() {
  try {
    final r = errorRouteResolver?.call();
    if (r == null || r.isEmpty) return null;
    final path = r.split('?').first;
    return path.length > 300 ? path.substring(0, 300) : path;
  } catch (_) {
    return null;
  }
}

Map<String, Object?> _payload(String fingerprint, String kind, String message, String stack, Map<String, Object?>? context) => {
      'p_fingerprint': fingerprint,
      'p_kind': kind,
      'p_message': message.length > 2000 ? message.substring(0, 2000) : message,
      'p_stack': stack.isEmpty ? null : stack,
      'p_route': _route(),
      'p_context': {
        for (final e in (context ?? const <String, Object?>{}).entries)
          if (e.value is String || e.value is num || e.value is bool || e.value is Map) e.key: e.value,
      },
      'p_app_version': _appVersion,
      'p_platform': kIsWeb ? 'web' : Platform.operatingSystem,
      'p_device': kIsWeb ? null : Platform.operatingSystemVersion.length > 120 ? Platform.operatingSystemVersion.substring(0, 120) : Platform.operatingSystemVersion,
    };

/// Report one problem. [kind]: crash (uncaught), error (caught), api (backend call), freeze, report (user-sent).
/// Never throws.
void reportAppError(Object error, StackTrace? stack, {String kind = 'error', Map<String, Object?>? context, String? message}) {
  try {
    if (_sentThisSession >= _maxPerSession) return;
    final fp = errorFingerprint(error, stack, kind: kind);
    final last = _lastSent[fp];
    final now = DateTime.now();
    if (kind != 'report' && last != null && now.difference(last) < _repeatWindow) return;
    _lastSent[fp] = now;
    _sentThisSession++;
    final text = message ?? '${error.runtimeType}: $error';
    unawaited(_send(_payload(fp, kind, text, _trimStack(stack), context)));
  } catch (_) {}
}

/// A user's own "Report a problem" message (always sent, not deduped).
Future<bool> reportProblem(String description, {Map<String, Object?>? context}) async {
  final text = description.trim();
  if (text.isEmpty) return false;
  final fp = errorFingerprint('report:${DateTime.now().microsecondsSinceEpoch}', null, kind: 'report');
  return _send(_payload(fp, 'report', text, '', context), queueOnFailure: true);
}

Future<bool> _send(Map<String, Object?> payload, {bool queueOnFailure = true}) async {
  try {
    _appVersion ??= await PackageInfo.fromPlatform().then((p) => '${p.version}+${p.buildNumber}').timeout(const Duration(seconds: 2));
    payload['p_app_version'] ??= _appVersion;
  } catch (_) {}
  try {
    if (supabase.auth.currentSession == null) throw StateError('signed out');
    await supabase.rpc('report_app_error', params: payload).timeout(const Duration(seconds: 10));
    return true;
  } catch (_) {
    if (queueOnFailure) await _queue(payload);
    return false;
  }
}

Future<void> _queue(Map<String, Object?> payload) async {
  try {
    final list = [...await Storage.getJSON<List<dynamic>>(_pendingKey, const []), payload];
    await Storage.setJSON(_pendingKey, list.length > _maxPending ? list.sublist(list.length - _maxPending) : list);
  } catch (_) {}
}

/// Send reports saved while offline / signed out. Called on start-up and after sign-in.
Future<void> flushErrorReports() async {
  if (_flushing) return;
  _flushing = true;
  try {
    final pending = await Storage.getJSON<List<dynamic>>(_pendingKey, const []);
    if (pending.isEmpty || supabase.auth.currentSession == null) return;
    await Storage.setJSON(_pendingKey, const []);
    for (final p in pending) {
      if (p is Map) await _send(Map<String, Object?>.from(p), queueOnFailure: false);
    }
  } catch (_) {
  } finally {
    _flushing = false;
  }
}

/// Route uncaught Flutter + platform errors here as well (chained after any existing handler, e.g. Sentry).
void initErrorReporting() {
  final prevFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    prevFlutter?.call(details);
    if (prevFlutter == null) FlutterError.presentError(details);
    // Layout overflow warnings are painted as stripes, not crashes — still worth knowing about.
    reportAppError(details.exception, details.stack, kind: 'crash', context: {
      if (details.library != null) 'library': details.library,
      if (details.context != null) 'during': details.context.toString(),
    });
  };
  final prevPlatform = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    reportAppError(error, stack, kind: 'crash');
    return prevPlatform?.call(error, stack) ?? false;
  };
  unawaited(Future<void>.delayed(const Duration(seconds: 8), flushErrorReports));
}
