import 'dart:convert';
import 'dart:isolate';

import 'device_profile.dart';

/// JSON decode that moves to a background isolate once the payload is big enough that parsing would
/// drop frames on the UI thread (threshold from the device budget: 32 KB on lite, 256 KB on ultra).
/// Small payloads decode inline — spawning an isolate costs ~1-2 ms itself.
Future<Object?> decodeJson(String text) {
  if (text.length < perfBudget.isolateJsonThresholdBytes) return Future.value(jsonDecode(text));
  return Isolate.run(() => jsonDecode(text));
}

/// JSON encode that moves to a background isolate for big values (offline-cache writes of multi-MB admin
/// payloads). Size is estimated by walking at most [_encodeNodeCap] nodes — far cheaper than encoding.
Future<String> encodeJson(Object? value) {
  if (!_isLarge(value)) return Future.value(jsonEncode(value));
  return Isolate.run(() => jsonEncode(value));
}

const _encodeNodeCap = 2000;

bool _isLarge(Object? root) {
  var n = 0;
  bool walk(Object? x) {
    n += x is String ? 1 + x.length ~/ 64 : 1;
    if (n > _encodeNodeCap) return true;
    if (x is Map) return x.values.any(walk);
    if (x is List) return x.any(walk);
    return false;
  }

  return walk(root);
}

/// Run a pure CPU-heavy function (CSV/ICS/report building, quiz parsing of long pastes) off the UI thread
/// when the input is large. [size] is any proxy for work (bytes, rows). Closures must not capture widgets.
Future<T> runHeavy<T>(T Function() fn, {required int size}) {
  if (size < perfBudget.isolateJsonThresholdBytes) return Future.value(fn());
  return Isolate.run(fn);
}
