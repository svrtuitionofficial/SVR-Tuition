import 'dart:async';
import 'dart:io';
import 'dart:math';

class ApiError implements Exception {
  final int status;
  final String message;
  final Object? body;
  ApiError(this.status, this.message, [this.body]);

  @override
  String toString() => message;
}

bool isNetworkError(Object? err) {
  if (err == null) return false;
  if (err is ApiError) return false;
  if (err is SocketException || err is TimeoutException || err is HttpException) return true;
  final msg = err.toString();
  return RegExp(r'network request failed|failed to fetch|timeout|abort|SocketException|Connection (refused|reset|closed)|Failed host lookup|ClientException', caseSensitive: false).hasMatch(msg);
}

/// Transient = worth retrying: dropped connection, gateway 5xx, or rate limit. 4xx is a real answer.
bool isTransientError(Object? err) => isNetworkError(err) || (err is ApiError && (err.status >= 500 || err.status == 429));

/// Retry [fn] on transient failure with jittered exponential backoff (400ms, 800ms by default).
Future<T> withRetry<T>(Future<T> Function() fn, {int retries = 2, int baseMs = 400}) async {
  final rng = Random();
  for (var attempt = 0;; attempt++) {
    try {
      return await fn();
    } catch (e) {
      if (!isTransientError(e) || attempt >= retries) rethrow;
      await Future<void>.delayed(Duration(milliseconds: baseMs * (1 << attempt) + rng.nextInt(100)));
    }
  }
}

/// Human message for any thrown error (Supabase exceptions expose `message`).
String errorMessage(Object? e, [String fallback = 'Something went wrong.']) {
  if (e == null) return fallback;
  if (e is ApiError) return e.message;
  try {
    final m = (e as dynamic).message;
    if (m is String && m.isNotEmpty) return m;
  } catch (_) {}
  final s = e.toString();
  return s.isEmpty ? fallback : s.replaceFirst(RegExp(r'^\w+Exception: '), '');
}
