import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../lib/error_reporter.dart';
import '../lib/isolates.dart';
import 'env.dart';
import 'retry.dart';
import 'supabase.dart';

export 'retry.dart';

/// One process-wide client: per-call `http.Client()` instances were never closed (socket leak).
final _client = http.Client();

/// Calls the existing Next.js API routes on the deployed backend with the
/// Supabase access token as a Bearer header (replaces browser cookie auth).
/// GET is retried on transient failure; writes are not (the offline queue owns write replay).
Future<T> api<T>(
  String path, {
  String? method,
  Object? body,
  http.MultipartRequest? formData,
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final token = await getAccessToken();
  final h = <String, String>{'Accept': 'application/json', ...?headers};
  if (token != null) h['Authorization'] = 'Bearer $token';
  final m = method ?? (body != null || formData != null ? 'POST' : 'GET');
  final uri = Uri.parse('${Env.apiUrl}$path');

  Future<T> request() async {
    // Timeout covers headers + body (RN aborts the whole fetch), not just the first byte.
    final http.Response res;
    if (formData != null) {
      formData.headers.addAll(h);
      res = await _client.send(formData).then(http.Response.fromStream).timeout(timeout);
    } else {
      String? encoded;
      if (body != null) {
        h['Content-Type'] = 'application/json';
        encoded = await encodeJson(body);
      }
      final req = http.Request(m, uri)..headers.addAll(h);
      if (encoded != null) req.body = encoded;
      res = await _client.send(req).then(http.Response.fromStream).timeout(timeout);
    }
    final contentType = res.headers['content-type'] ?? '';
    final text = utf8.decode(res.bodyBytes);
    final trimmed = text.trim();
    if (contentType.contains('text/html') || trimmed.startsWith('<!DOCTYPE') || trimmed.startsWith('<html')) {
      throw ApiError(res.statusCode == 0 ? 500 : res.statusCode, 'Received HTML response instead of JSON from API', {'htmlPreview': text.length > 120 ? text.substring(0, 120) : text});
    }
    Object? json;
    try {
      // Large responses (admin rosters, reports) decode off the UI isolate.
      json = text.isEmpty ? null : await decodeJson(text);
    } catch (_) {
      json = text;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String message = 'Request failed (${res.statusCode})';
      if (json is Map) {
        final e = json['error'] ?? json['message'];
        if (e != null) message = e.toString();
      }
      throw ApiError(res.statusCode, message, json);
    }
    // A 2xx whose body is not what the caller expects (plain text, empty body for a Map, a proxy page) is a
    // server fault the screen can show, not a TypeError that crashes it.
    if (json is T) return json;
    throw ApiError(res.statusCode, 'Unexpected response from the server. Please try again.', {'bodyPreview': text.length > 120 ? text.substring(0, 120) : text});
  }

  try {
    return m == 'GET' ? await withRetry(request) : await request();
  } catch (e) {
    _reportApiFailure(e, m, path);
    rethrow;
  }
}

/// Server faults (5xx, a missing route, a timeout) reach the admin's System Health screen, grouped per route.
/// Validation errors (4xx) and offline failures are the user's to see, not reported.
void _reportApiFailure(Object e, String method, String path) {
  final status = e is ApiError ? e.status : null;
  final timedOut = e is TimeoutException;
  if (!timedOut && (status == null || (status < 500 && status != 404))) return;
  final route = path.split('?').first.replaceAll(RegExp(r'[0-9a-f]{8}-[0-9a-f-]{27,}', caseSensitive: false), ':id');
  final detail = timedOut ? 'timed out' : 'HTTP $status${e is ApiError && e.message.isNotEmpty ? ': ${e.message}' : ''}';
  reportAppError(e, null, kind: 'api', message: '$method $route → $detail', context: {'path': route, 'method': method, 'status': ?status});
}

/// Check if a URL has the exact same origin as the configured API URL to prevent token leakage.
bool isApiOrigin(String targetUrl) {
  try {
    final t = Uri.parse(targetUrl);
    final e = Uri.parse(Env.apiUrl);
    return t.scheme.toLowerCase() == e.scheme.toLowerCase() && t.host.toLowerCase() == e.host.toLowerCase() && t.port == e.port;
  } catch (_) {
    return false;
  }
}

/// Resolve a signed `/api/files/view?token=` style URL to an absolute URL on the backend.
String absoluteApiUrl(String pathOrUrl) {
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(pathOrUrl)) return pathOrUrl;
  return '${Env.apiUrl}${pathOrUrl.startsWith('/') ? '' : '/'}$pathOrUrl';
}

/// Backend file routes redirect (302) to the real Drive/Storage URL after checking auth.
/// Follow the redirect with our Bearer token and return the final URL to open natively.
Future<String> resolveFileUrl(String pathOrUrl) async {
  final url = absoluteApiUrl(pathOrUrl);
  if (!isApiOrigin(url)) return url;
  final token = await getAccessToken();
  final req = http.Request('GET', Uri.parse(url))..followRedirects = false;
  if (token != null) req.headers['Authorization'] = 'Bearer $token';
  final res = await _client.send(req).timeout(const Duration(seconds: 30));
  final location = res.headers['location'];
  if (location != null && location.isNotEmpty) {
    unawaited(res.stream.drain<void>().catchError((_) {}));
    return location;
  }
  if (res.statusCode >= 200 && res.statusCode < 300) {
    unawaited(res.stream.drain<void>().catchError((_) {}));
    return url;
  }
  final text = await res.stream.bytesToString().timeout(const Duration(seconds: 30)).catchError((_) => '');
  var msg = 'Unable to open file (${res.statusCode})';
  try {
    final j = jsonDecode(text);
    if (j is Map && j['error'] != null) msg = j['error'].toString();
  } catch (_) {}
  throw ApiError(res.statusCode, msg);
}
