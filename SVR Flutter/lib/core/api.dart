import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../lib/isolates.dart';
import 'env.dart';
import 'request_gate.dart';
import 'retry.dart';
import 'supabase.dart';

export 'retry.dart';

/// One process-wide client: per-call `http.Client()` instances were never closed (socket leak).
http.Client _client = http.Client();

/// Test seams: a fake transport and token source. Production never assigns these.
@visibleForTesting
set apiClient(http.Client client) => _client = client;
@visibleForTesting
Future<String?> Function() apiTokenProvider = getAccessToken;
@visibleForTesting
Future<String?> Function({String? failedToken}) apiTokenRefresher = refreshAccessToken;

/// A web page where JSON was expected: a captive portal (hotel / school Wi-Fi sign-in page), a CDN error page,
/// or a redirect to the site's login page. Never a parse error for the user to read.
String _htmlMessage(int status) => status >= 500
    ? 'The server is temporarily unavailable. Please try again in a moment.'
    : status >= 400
        ? 'Request failed ($status)'
        : 'This network returned a web page instead of data. If you are on public Wi-Fi, open its sign-in page first, then try again.';

/// Calls the existing Next.js API routes on the deployed backend with the
/// Supabase access token as a Bearer header (replaces browser cookie auth).
/// GET is retried on transient failure; writes are not (the offline queue owns write replay).
///
/// 429: throws [ApiError.rateLimited] carrying the server's `Retry-After`; a GET waits it out when it is short
/// ([maxRetryAfterWait]), a write surfaces "Too many requests. Try again in N s." at once.
/// 401: the token is refreshed once and the request repeated once (the server rejected it before doing any
/// work, so this is safe for writes). A refresh that fails on an invalid session signs the user out through
/// the auth listener; nothing here loops.
Future<T> api<T>(
  String path, {
  String? method,
  Object? body,
  http.MultipartRequest? formData,
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 30),
}) async {
  var token = await apiTokenProvider();
  final m = method ?? (body != null || formData != null ? 'POST' : 'GET');
  final uri = Uri.parse('${Env.apiUrl}$path');
  final encoded = body == null ? null : jsonEncode(body);

  Future<T> request() async {
    final h = <String, String>{'Accept': 'application/json', ...?headers};
    if (token != null) h['Authorization'] = 'Bearer $token';
    // Timeout covers headers + body (RN aborts the whole fetch), not just the first byte.
    final http.Response res;
    if (formData != null) {
      formData.headers.addAll(h);
      res = await _client.send(formData).then(http.Response.fromStream).timeout(timeout);
    } else {
      if (encoded != null) h['Content-Type'] = 'application/json';
      final req = http.Request(m, uri)..headers.addAll(h);
      if (encoded != null) req.body = encoded;
      res = await _client.send(req).then(http.Response.fromStream).timeout(timeout);
    }
    final status = res.statusCode;
    final contentType = res.headers['content-type'] ?? '';
    // allowMalformed: a portal page in Latin-1 must reach the HTML check below, not die as a FormatException.
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    final trimmed = text.trimLeft();
    if (contentType.contains('text/html') || trimmed.startsWith('<!DOCTYPE') || trimmed.startsWith('<!doctype') || trimmed.startsWith('<html')) {
      throw ApiError(status == 0 ? 500 : status, _htmlMessage(status), {'htmlPreview': text.length > 120 ? text.substring(0, 120) : text});
    }
    Object? json;
    try {
      // Large responses (admin rosters, reports) decode off the UI isolate.
      json = text.isEmpty ? null : await decodeJson(text);
    } catch (_) {
      json = text;
    }
    if (status == 429) throw ApiError.rateLimited(parseRetryAfter(res.headers['retry-after'], body: json), json);
    if (status < 200 || status >= 300) {
      String message = status >= 500 ? 'The server is having trouble ($status). Please try again in a moment.' : 'Request failed ($status)';
      if (json is Map) {
        final e = json['error'] ?? json['message'];
        if (e != null && e.toString().trim().isNotEmpty) message = e.toString();
      }
      throw ApiError(status, message, json);
    }
    return json as T;
  }

  // Each attempt takes its own slot (a retry's backoff never holds one); multipart uploads bypass the gate.
  Future<T> gated() => formData != null ? request() : requestGate.run(request);
  Future<T> authed() async {
    try {
      return await gated();
    } on ApiError catch (e) {
      // A multipart body is a stream that has been consumed: it cannot be sent twice.
      if (e.status != 401 || token == null || formData != null) rethrow;
      final fresh = await apiTokenRefresher(failedToken: token);
      if (fresh == null || fresh == token) rethrow;
      token = fresh;
      return gated();
    }
  }

  return m == 'GET' ? withRetry(authed) : authed();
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
