import 'dart:async';
import 'dart:io';
import 'dart:math';

class ApiError implements Exception {
  final int status;
  final String message;
  final Object? body;

  /// 429 only: how long the server asked us to wait (`Retry-After` header, or `retryAfter` in the JSON body).
  final Duration? retryAfter;

  ApiError(this.status, this.message, [this.body]) : retryAfter = null;

  /// Rate limited. [message] defaults to [rateLimitMessage] ("… try again in N s").
  ApiError.rateLimited(this.retryAfter, [this.body, String? message]) : status = 429, message = message ?? rateLimitMessage(retryAfter);

  /// The response was a web page (captive portal, CDN error page, login redirect), not an API answer.
  bool get isHtml => body is Map && (body as Map).containsKey('htmlPreview');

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

/// Longest `Retry-After` a GET sits out before giving up. Past this the error (with its retry button and the
/// wait spelled out) serves the user better than a spinner, and a retry before the window reopens is a sure 429.
const maxRetryAfterWait = Duration(seconds: 5);

/// `Retry-After` is seconds or an HTTP date (RFC 9110 §10.2.3); the backend repeats it as `retryAfter` in the body.
/// Clamped to 1 s – 1 h so a bad header (or a skewed phone clock against an HTTP date) cannot park a request.
Duration? parseRetryAfter(String? header, {Object? body, DateTime? now}) {
  final h = header?.trim() ?? '';
  num? seconds = num.tryParse(h);
  if (seconds == null && h.isNotEmpty) {
    try {
      seconds = HttpDate.parse(h).difference(now ?? DateTime.now()).inSeconds;
    } catch (_) {}
  }
  if (seconds == null && body is Map) {
    final b = body['retryAfter'];
    seconds = b is num ? b : num.tryParse('$b');
  }
  if (seconds == null || seconds.isNaN) return null;
  return Duration(seconds: seconds.clamp(1, 3600).ceil());
}

/// "Too many requests. Try again in 12 s." — the copy every rate-limited write shows.
String rateLimitMessage(Duration? wait) {
  if (wait == null) return 'Too many requests. Please wait a moment and try again.';
  final s = wait.inSeconds < 1 ? 1 : wait.inSeconds;
  return s < 90 ? 'Too many requests. Try again in $s s.' : 'Too many requests. Try again in ${(s / 60).ceil()} min.';
}

/// Retry [fn] on transient failure with jittered exponential backoff (400ms, 800ms by default).
/// A 429 waits for its `Retry-After` instead (up to [maxRetryAfterWait]; longer = fail now). A timeout is not
/// retried: the request already used its whole budget, and three of them is a 90 s spinner on a dead link.
Future<T> withRetry<T>(Future<T> Function() fn, {int retries = 2, int baseMs = 400}) async {
  final rng = Random();
  for (var attempt = 0;; attempt++) {
    try {
      return await fn();
    } catch (e) {
      if (!isTransientError(e) || e is TimeoutException || attempt >= retries) rethrow;
      var wait = Duration(milliseconds: baseMs * (1 << attempt) + rng.nextInt(100));
      final asked = e is ApiError ? e.retryAfter : null;
      if (asked != null) {
        if (asked > maxRetryAfterWait) rethrow;
        wait = asked + Duration(milliseconds: rng.nextInt(250));
      }
      await Future<void>.delayed(wait);
    }
  }
}

const networkErrorMessage = 'Unable to connect. Please check your internet connection and try again.';

// PostgREST / Postgres codes whose message is a schema detail, not something a parent or tutor can act on.
const _friendlyByCode = <String, String>{
  'PGRST301': 'Your session has expired. Please sign in again.',
  '42501': 'You do not have permission to do this.',
  '23505': 'This entry already exists.',
  '23503': 'This record is linked to other data and cannot be changed.',
};
const _internalCodes = {'42P01', '42703', '42883', 'PGRST202', 'PGRST204', 'PGRST205'};

/// Human message for any thrown error (Supabase exceptions expose `message`). Never raw exception text:
/// network failures read as "check your connection", programming errors and schema errors as [fallback].
String errorMessage(Object? e, [String fallback = 'Something went wrong.']) {
  if (e == null) return fallback;
  if (e is ApiError) return e.message;
  if (isNetworkError(e)) return networkErrorMessage;
  // TypeError, RangeError, StateError…: for the crash report, not for the user.
  if (e is Error) return fallback;
  // A response that could not be parsed ("Unexpected character …") is a server / proxy fault, not user copy.
  if (e is FormatException) return fallback;
  String? message;
  String? code;
  try {
    final m = (e as dynamic).message;
    if (m is String && m.isNotEmpty) message = m;
  } catch (_) {}
  try {
    code = (e as dynamic).code?.toString();
  } catch (_) {}
  if (_friendlyByCode[code] case final friendly?) return friendly;
  if (_internalCodes.contains(code)) return fallback;
  if (message != null) return message == 'JWT expired' ? _friendlyByCode['PGRST301']! : message;
  final s = e.toString();
  return s.isEmpty ? fallback : s.replaceFirst(RegExp(r'^\w+Exception: '), '');
}
