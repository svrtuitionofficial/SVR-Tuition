import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/device_profile.dart';
import 'env.dart';

/// Every Supabase query goes through HTTP with no deadline: on a stalled 2G link a dashboard would spin forever.
/// 30 s cap for data/auth calls; storage object uploads/downloads are exempt (a 5 MB proof on 2G legitimately takes longer).
class _TimeoutClient extends http.BaseClient {
  static const _requestTimeout = Duration(seconds: 12);
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final f = _inner.send(request);
    return request.url.path.contains('/storage/v1/object') ? f : f.timeout(_requestTimeout);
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
    httpClient: _TimeoutClient(),
  );
  WidgetsBinding.instance.addObserver(_SupabaseLifecycle());
}

SupabaseClient get supabase => Supabase.instance.client;

Future<String?> getAccessToken() async {
  final Session? s;
  try {
    s = supabase.auth.currentSession;
  } catch (_) {
    return null; // Supabase not initialised (missing env): unauthenticated call, same as RN's placeholder client.
  }
  if (s == null) return null;
  // Refresh if within 60s of expiry so API calls never carry a dead token.
  final exp = s.expiresAt;
  if (exp != null && exp * 1000 - DateTime.now().millisecondsSinceEpoch < 60 * 1000) {
    try {
      final r = await supabase.auth.refreshSession();
      return r.session?.accessToken ?? s.accessToken;
    } catch (_) {}
  }
  return s.accessToken;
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

/// Channels Android left `closed`/`errored` while the socket was frozen in the background never rejoin on their own.
void rejoinRealtime() {
  for (final ch in supabase.getChannels()) {
    // ignore: invalid_use_of_internal_member
    if (ch.isClosed || ch.isErrored) ch.subscribe();
  }
}
