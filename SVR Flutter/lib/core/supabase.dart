import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/device_profile.dart';
import 'env.dart';
import 'request_gate.dart';

/// Every Supabase query goes through HTTP with no deadline: on a stalled 2G link a dashboard would spin forever.
/// 12 s cap (to response headers) for data/auth calls; storage object uploads/downloads are exempt (a 5 MB proof on
/// 2G legitimately takes longer). REST/RPC calls share [requestGate] with `api()`; auth and storage skip it.
///
/// A REST/RPC 401 (token expired on the server while the phone's clock says it is still good — a phone with the
/// wrong date, or a request that raced the refresh timer) is refreshed once and repeated once.
class SupabaseHttpClient extends http.BaseClient {
  static const _requestTimeout = Duration(seconds: 12);
  final http.Client _inner;
  final RequestGate _gate;
  final Future<String?> Function({String? failedToken}) _refresh;

  SupabaseHttpClient({http.Client? inner, RequestGate? gate, Future<String?> Function({String? failedToken})? refresh})
      : _inner = inner ?? http.Client(),
        _gate = gate ?? requestGate,
        _refresh = refresh ?? refreshAccessToken;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final path = request.url.path;
    if (path.contains('/storage/v1/object')) return _inner.send(request);
    if (path.contains('/auth/v1/')) return _inner.send(request).timeout(_requestTimeout);
    // ponytail: the slot is released at response headers, not end of body — REST bodies are small next to latency.
    return _gate.run(() => _sendRest(request));
  }

  Future<http.StreamedResponse> _sendRest(http.BaseRequest request) async {
    final res = await _inner.send(request).timeout(_requestTimeout);
    if (res.statusCode != 401 || request is! http.Request) return res;
    final auth = request.headers['Authorization'] ?? '';
    final sent = auth.startsWith('Bearer ') ? auth.substring(7) : null;
    final fresh = await _refresh(failedToken: sent);
    if (fresh == null || fresh == sent) return res;
    unawaited(res.stream.drain<void>().catchError((_) {}));
    // A sent request is finalized; its fields stay readable, so the repeat is a copy with the new token.
    final again = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..headers['Authorization'] = 'Bearer $fresh'
      ..followRedirects = request.followRedirects
      ..bodyBytes = request.bodyBytes;
    return _inner.send(again).timeout(_requestTimeout);
  }

  @override
  void close() => _inner.close();
}

/// Same Supabase project as the web app. PKCE so Google OAuth / recovery codes can be exchanged natively
/// after the deep link returns. Session persisted by supabase_flutter (SharedPreferences).
Future<void> initSupabase() async {
  await Supabase.initialize(
    url: Env.supabaseUrl.isEmpty ? 'https://placeholder.supabase.co' : Env.supabaseUrl,
    anonKey: Env.supabaseAnonKey.isEmpty ? 'placeholder' : Env.supabaseAnonKey, // ignore: deprecated_member_use
    authOptions: const FlutterAuthClientOptions(authFlowType: AuthFlowType.pkce, autoRefreshToken: true, detectSessionInUri: false),
    realtimeClientOptions: RealtimeClientOptions(eventsPerSecond: perfBudget.realtimeEventsPerSecond),
    httpClient: SupabaseHttpClient(),
  );
  WidgetsBinding.instance.addObserver(_SupabaseLifecycle());
}

SupabaseClient get supabase => Supabase.instance.client;

// Monotonic, so neither throttle below can be fooled by the wall clock they exist to distrust.
final _sinceProactiveRefresh = Stopwatch();
final _sinceForcedRefresh = Stopwatch();

/// Whether [getAccessToken] should refresh before use: within 60 s of expiry by the phone's clock, and not
/// refreshed in the last 30 s. The second half is for a phone whose clock runs ahead: every token looks expired
/// the moment it arrives, and without it each API call would spend a round trip on a refresh.
bool shouldRefreshToken({required int? expiresAtSec, required int nowMs, required Duration? sinceLastRefresh}) {
  if (expiresAtSec == null || expiresAtSec * 1000 - nowMs >= 60 * 1000) return false;
  return sinceLastRefresh == null || sinceLastRefresh > const Duration(seconds: 30);
}

Future<String?> getAccessToken() async {
  final Session? s;
  try {
    s = supabase.auth.currentSession;
  } catch (_) {
    return null; // Supabase not initialised (missing env): unauthenticated call, same as RN's placeholder client.
  }
  if (s == null) return null;
  // Refresh if within 60s of expiry so API calls never carry a dead token.
  if (shouldRefreshToken(expiresAtSec: s.expiresAt, nowMs: DateTime.now().millisecondsSinceEpoch, sinceLastRefresh: _sinceProactiveRefresh.isRunning ? _sinceProactiveRefresh.elapsed : null)) {
    _sinceProactiveRefresh
      ..reset()
      ..start();
    try {
      final r = await supabase.auth.refreshSession();
      return r.session?.accessToken ?? s.accessToken;
    } catch (_) {}
  }
  return s.accessToken;
}

/// After a 401. Returns the token to repeat the request with, or null to let the 401 stand.
/// - Another request already refreshed since [failedToken] was sent: that token, no second refresh.
/// - Refreshed moments ago and the new token was rejected too: null (a real 401, not an expiry).
/// - Otherwise one refresh (gotrue shares it between concurrent callers). If the session itself is gone
///   (revoked, user deleted, password changed elsewhere) gotrue emits `signedOut`, which is the app's one
///   sign-out path: AuthNotifier clears local data and the router lands on the sign-in screen.
Future<String?> refreshAccessToken({String? failedToken}) async {
  final String? current;
  try {
    current = supabase.auth.currentSession?.accessToken;
  } catch (_) {
    return null;
  }
  if (current == null) return null;
  if (failedToken != null && current != failedToken) return current;
  if (_sinceForcedRefresh.isRunning && _sinceForcedRefresh.elapsed < const Duration(seconds: 10)) return null;
  _sinceForcedRefresh
    ..reset()
    ..start();
  try {
    return (await supabase.auth.refreshSession()).session?.accessToken;
  } catch (_) {
    return null;
  }
}

/// Keep token refresh alive only while app is foregrounded (Supabase mobile guidance).
class _SupabaseLifecycle extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // RN: refresh only while `active`; every other state (inactive/paused/hidden) stops it.
    if (state == AppLifecycleState.resumed) {
      supabase.auth.startAutoRefresh();
    } else {
      supabase.auth.stopAutoRefresh();
    }
  }
}

/// supabase_flutter (2.17+) already drops the realtime socket on `paused` — so an idle phone holds no Supabase
/// realtime connection — and on `resumed` reconnects and force-rejoins every joined channel. What it leaves is a
/// channel that errored while the socket stayed up: rejoin those. Never `subscribe()` again (it throws once a
/// channel has joined) and never touch `closed` channels (the screen unsubscribed on purpose).
void rejoinRealtime() {
  try {
    final rt = supabase.realtime;
    if (!rt.isConnected) return; // the lifecycle reconnect above rejoins everything once the socket is open
    for (final ch in supabase.getChannels()) {
      // ignore: invalid_use_of_internal_member
      if (ch.isErrored) ch.rejoin();
    }
  } catch (_) {}
}
