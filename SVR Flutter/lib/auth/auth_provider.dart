import 'dart:async';
import 'dart:io' show Platform;

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/api.dart';
import '../core/disk_cache.dart';
import '../core/env.dart';
import '../core/storage.dart';
import '../core/supabase.dart';
import '../hooks/use_async_data.dart' show clearMemoryCache;
import '../lib/background_sync.dart';
import '../lib/monitoring.dart';
import '../lib/push.dart';
import '../models/profile.dart';
import '../lib/my_batches.dart';
import 'roles.dart';

export 'roles.dart' show StudentDetails;

class AuthResult {
  final String? error;
  final String? success;
  const AuthResult({this.error, this.success});
  bool get ok => error == null;
}

const networkMsg = 'Unable to connect to the server. Please check your internet connection and try again.';

class AuthState {
  /// true until the persisted session has been read from storage.
  final bool initializing;
  final Session? session;
  final Profile? profile;
  /// Session came from a password-recovery link: show ResetPassword instead of the role stack.
  final bool passwordRecovery;

  const AuthState({this.initializing = true, this.session, this.profile, this.passwordRecovery = false});

  UserRole? get role => profile?.role;
  /// Nobody is held at the registration form any more: a student with blank details (added by the admin, or
  /// signed in with Google) gets in, the profile page lists what is missing and the dashboard reminds them
  /// now and then (lib/lib/profile_completion.dart).
  bool get needsProfileCompletion => false;
  /// Signed in with a usable role stack (deep links wait for this).
  UserRole? get readyRole => session != null && profile != null && !needsProfileCompletion && !passwordRecovery ? role : null;

  AuthState copyWith({bool? initializing, Session? session, bool clearSession = false, Profile? profile, bool clearProfile = false, bool? passwordRecovery}) => AuthState(
        initializing: initializing ?? this.initializing,
        session: clearSession ? null : (session ?? this.session),
        profile: clearProfile ? null : (profile ?? this.profile),
        passwordRecovery: passwordRecovery ?? this.passwordRecovery,
      );
}

Future<Profile?> fetchProfile(String userId) async {
  final data = await supabase.from('profiles').select().eq('id', userId).maybeSingle();
  return data == null ? null : Profile.fromJson(data);
}

/// Mirrors the web login action + proxy.ts auto-profile creation.
Future<Profile?> ensureProfile(Session session) async {
  var profile = await fetchProfile(session.user.id);
  if (profile == null) {
    final fullName = (session.user.userMetadata?['full_name'] as String?) ?? '';
    await supabase.from('profiles').upsert({'id': session.user.id, 'email': session.user.email ?? '', 'full_name': fullName, 'role': 'student', 'is_active': true}, onConflict: 'id');
    profile = await fetchProfile(session.user.id);
  }
  return profile;
}

class AuthNotifier extends Notifier<AuthState> {
  String? _profileLoadedFor;
  // signOut() cleans up itself; the listener cleans up for every sign-out it did not start.
  bool _signingOut = false;
  // supabase's `AuthState` is shadowed by ours; the element type is irrelevant for cancel().
  StreamSubscription<Object?>? _authSub;
  StreamSubscription<Uri>? _linkSub;
  // The same OAuth/recovery `code` can reach us twice (web auth result + app link). The PKCE verifier is
  // single-use, so a second exchange would fail — share one future per code.
  final _exchanges = <String, Future<AuthSessionUrlResponse>>{};

  @override
  AuthState build() {
    ref.onDispose(() {
      _authSub?.cancel();
      _linkSub?.cancel();
    });
    // Deferred: _init() touches `state` before its first await, which Riverpod rejects while build() is
    // still on the stack ("Tried to read the state of an uninitialized provider") — that killed authProvider,
    // took routerProvider down with it and left the app on a permanent splash.
    Future.microtask(_init);
    return const AuthState();
  }

  Future<void> _init() async {
    // Failsafe: Never keep the splash screen mounted for more than 2 seconds under any circumstance
    final safetyTimer = Timer(const Duration(milliseconds: 2000), () {
      if (state.initializing) {
        state = state.copyWith(initializing: false);
      }
    });

    try {
      // Inside the try: `supabase` throws if initSupabase() hit its startup timeout, and that must clear the
      // splash immediately rather than wait for the failsafe.
      final s = supabase.auth.currentSession;
      state = state.copyWith(session: s);
      // Subscribe before the (network) profile load so a recovery/OAuth event during it is not missed (RN subscribes synchronously).
      _authSub = supabase.auth.onAuthStateChange.listen((data) async {
        final event = data.event;
        final s = data.session;
        state = state.copyWith(session: s, clearSession: s == null);
        // PKCE recovery exchange emits passwordRecovery instead of signedIn.
        if (event == AuthChangeEvent.passwordRecovery) {
          state = state.copyWith(passwordRecovery: true);
        } else if (event == AuthChangeEvent.signedIn || event == AuthChangeEvent.signedOut) {
          state = state.copyWith(passwordRecovery: false);
        }
        if (event == AuthChangeEvent.signedOut) {
          state = state.copyWith(clearProfile: true);
          _profileLoadedFor = null;
          // Signed out by the server (session revoked, account deactivated, refresh token rejected): the same
          // local cleanup as the Sign Out button, so the next account never paints this one's screens. The
          // router's redirect then lands on the sign-in screen; nothing here signs out again (no loop).
          if (!_signingOut) unawaited(_clearLocalData(keepQueue: true));
          return;
        }
        if (s != null && _profileLoadedFor != s.user.id) await _loadProfileFor(s);
      });
      await _loadProfileFor(s);
    } catch (_) {
      // No Supabase client: land on the auth screens, where every action already reports the network error.
    } finally {
      safetyTimer.cancel();
      state = state.copyWith(initializing: false);
    }

    // Deep link: svrtuition://auth/callback?code=... (from web /auth/callback?source=android) or the
    // verified App Link https://svr-tuition.vercel.app/auth/callback?code=... (Google sign-in, password recovery).
    final links = AppLinks();
    Future<void> handle(Uri? uri) async {
      if (uri == null || !uri.toString().contains('auth/callback')) return;
      final code = uri.queryParameters['code'];
      if (code != null) {
        try {
          await _exchangeCode(code);
        } catch (_) {}
      }
    }

    try {
      await handle(await links.getInitialLink());
    } catch (_) {}
    _linkSub = links.uriLinkStream.listen(handle);
  }

  Future<AuthSessionUrlResponse> _exchangeCode(String code) {
    // Dedupe only has to cover the seconds where the web-auth result and the app link race; never grow.
    if (_exchanges.length > 2) _exchanges.clear();
    return _exchanges.putIfAbsent(code, () => supabase.auth.exchangeCodeForSession(code));
  }

  Future<Profile?> _loadProfileFor(Session? s) async {
    if (s == null) {
      state = state.copyWith(clearProfile: true, initializing: false);
      _profileLoadedFor = null;
      return null;
    }
    final cacheKey = '${StorageKeys.cachePrefix}profile:${s.user.id}';
    final cachedJson = await Storage.getJSON<Map<String, dynamic>?>(cacheKey, null);
    Profile? cached;
    if (cachedJson != null) {
      try {
        cached = Profile.fromJson(cachedJson);
      } catch (_) {
        // Written by an older build or cut short: a bad cache entry must not strand a signed-in user without
        // a profile on every launch. Drop it; the network load below rebuilds it.
        await Storage.remove(cacheKey);
      }
    }
    if (cached != null) {
      // Fast path: stale-while-revalidate. Unblock the splash screen immediately with the cached profile!
      state = state.copyWith(profile: cached, initializing: false);
      _profileLoadedFor = s.user.id;
    }
    try {
      // 4-second cap for startup network revalidation so slow cellular/DNS never freezes the splash screen
      final p = await ensureProfile(s).timeout(const Duration(seconds: 4));
      if (p != null && !p.isActive) {
        await Storage.remove(cacheKey);
        await supabase.auth.signOut(scope: SignOutScope.local);
        state = state.copyWith(clearProfile: true, initializing: false);
        return null;
      }
      if (p != null) await Storage.setJSON(cacheKey, p.toJson());
      // Same data → keep the same instance: Profile has identity equality, and a fresh instance rebuilds
      // every profileProvider watcher (≈38 screens) for nothing.
      state = state.copyWith(profile: _sameProfile(p) ? null : p, clearProfile: p == null, initializing: false);
      _profileLoadedFor = s.user.id;
      _syncMonitoring();
      return p;
    } catch (_) {
      // Keep any previously loaded or cached profile when network is unavailable or timed out
      final fallback = cached ?? state.profile;
      state = state.copyWith(profile: fallback, clearProfile: fallback == null, initializing: false);
      return fallback;
    }
  }

  bool _sameProfile(Profile? p) => p != null && state.profile != null && mapEquals(p.toJson(), state.profile!.toJson());

  void _syncMonitoring() {
    final s = state.session;
    final p = state.profile;
    if (s != null && p != null) setMonitoringUser(id: s.user.id, role: p.role.name);
  }

  Future<AuthResult> login(String emailRaw, String password) async {
    final email = emailRaw.trim().toLowerCase();
    if (email.isEmpty || password.isEmpty) return const AuthResult(error: 'Email and password are required.');
    AuthResponse res;
    try {
      res = await supabase.auth.signInWithPassword(email: email, password: password);
    } on AuthException catch (e) {
      if (e.message.toLowerCase().contains('invalid login credentials')) return const AuthResult(error: 'Invalid email or password.');
      if (isNetworkError(e)) return const AuthResult(error: networkMsg);
      return AuthResult(error: e.message);
    } catch (_) {
      return const AuthResult(error: networkMsg);
    }
    final session = res.session;
    if (session == null) return const AuthResult(error: 'Unable to load your account after sign in. Please try again.');
    try {
      final p = await ensureProfile(session);
      if (p != null && !p.isActive) {
        await supabase.auth.signOut(scope: SignOutScope.local);
        return const AuthResult(error: 'Your account is disabled. Please contact support.');
      }
      state = state.copyWith(session: session, profile: p);
      _profileLoadedFor = session.user.id;
      _syncMonitoring();
    } catch (_) {
      return const AuthResult(error: 'Unable to load your profile. Please try again.');
    }
    return const AuthResult();
  }

  Future<AuthResult> signup(StudentDetails d, {required String email, required String password}) async {
    final e = email.trim().toLowerCase();
    if (e.isEmpty || password.isEmpty) return const AuthResult(error: 'All fields are required.');
    final invalid = validateStudentDetails(d);
    if (invalid != null) return AuthResult(error: invalid);
    if (password.length < 6) return const AuthResult(error: 'Password must be at least 6 characters.');
    try {
      // Reuses the web signup action (admin client creates user with email_confirm) via /api/auth/signup.
      final r = await api<Map<String, dynamic>?>('/api/auth/signup', body: {
        'email': e,
        'password': password,
        'fullName': d.fullName,
        'phone': d.phone,
        'fatherName': d.fatherName,
        'fatherPhone': d.fatherPhone,
        'motherName': d.motherName,
        'motherPhone': d.motherPhone,
        'address': d.address,
        'dateOfBirth': d.dateOfBirth,
      });
      if (r?['error'] != null) return AuthResult(error: r!['error'].toString());
      return AuthResult(success: r?['success']?.toString() ?? 'Welcome to SVR Tuition! Your account has been created. Please sign in to continue.');
    } catch (err) {
      if (isNetworkError(err)) return const AuthResult(error: networkMsg);
      return AuthResult(error: errorMessage(err, 'Unable to create account right now. Please try again.'));
    }
  }

  /// Native account picker (Android Credential Manager / iOS Google SDK): tap an account, signed in, no browser.
  /// Null when it is not available here (no web client id configured, unsupported platform, or the Google
  /// Console setup is incomplete) so the caller falls back to the browser flow; an [AuthResult] otherwise.
  Future<AuthResult?> _nativeGoogleSignIn() async {
    if (Env.googleWebClientId.isEmpty || !(Platform.isAndroid || Platform.isIOS)) return null;
    final google = GoogleSignIn.instance;
    try {
      if (!_googleReady) {
        await google.initialize(serverClientId: Env.googleWebClientId);
        _googleReady = true;
      }
      if (!google.supportsAuthenticate()) return null;
      final account = await google.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) return null;
      final res = await supabase.auth.signInWithIdToken(provider: OAuthProvider.google, idToken: idToken);
      final session = res.session;
      if (session == null) return null;
      final p = await ensureProfile(session);
      if (p != null && !p.isActive) {
        await supabase.auth.signOut(scope: SignOutScope.local);
        await google.signOut().catchError((Object _) {});
        return const AuthResult(error: 'Your account is disabled. Please contact support.');
      }
      state = state.copyWith(session: session, profile: p);
      _profileLoadedFor = session.user.id;
      _syncMonitoring();
      return const AuthResult();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled || e.code == GoogleSignInExceptionCode.interrupted) return const AuthResult();
      // Misconfiguration (SHA / client id not registered yet) or no account on the phone: use the browser.
      captureException(e);
      return null;
    } catch (e) {
      if (isNetworkError(e)) return const AuthResult(error: networkMsg);
      captureException(e);
      return null;
    }
  }

  bool _googleReady = false;

  Future<AuthResult> signInWithGoogle() async {
    final native = await _nativeGoogleSignIn();
    if (native != null) return native;
    try {
      // Web callback route hands control back through svrtuition://auth/callback?code=...
      final callbackUrl = '${Env.apiUrl}/auth/callback?source=android';
      final url = await supabase.auth.getOAuthSignInUrl(
        provider: OAuthProvider.google,
        redirectTo: callbackUrl,
        queryParams: {'access_type': 'offline', 'prompt': 'select_account'},
      );
      String resultUrl;
      try {
        resultUrl = await FlutterWebAuth2.authenticate(url: url.url, callbackUrlScheme: 'svrtuition', options: const FlutterWebAuth2Options(preferEphemeral: false));
      } on PlatformException catch (e) {
        if (e.code == 'CANCELED') return const AuthResult();
        return const AuthResult(error: 'Google sign-in was not completed.');
      }
      final code = Uri.parse(resultUrl).queryParameters['code'];
      if (code == null) return const AuthResult(error: 'Google sign-in did not return a valid code.');
      final ex = await _exchangeCode(code);
      final session = ex.session;
      final p = await ensureProfile(session);
      if (p != null && !p.isActive) {
        await supabase.auth.signOut(scope: SignOutScope.local);
        return const AuthResult(error: 'Your account is disabled. Please contact support.');
      }
      state = state.copyWith(session: session, profile: p);
      _profileLoadedFor = session.user.id;
      _syncMonitoring();
      return const AuthResult();
    } catch (e) {
      return AuthResult(error: errorMessage(e, 'Failed to initialize Google Sign-In'));
    }
  }

  Future<AuthResult> completeProfile(StudentDetails d) async {
    final invalid = validateStudentDetails(d);
    if (invalid != null) return AuthResult(error: invalid);
    final user = supabase.auth.currentUser;
    if (user == null) return const AuthResult(error: 'Session expired. Please sign in with Google again.');
    final role = state.profile?.role.name ?? 'student';
    try {
      await supabase.from('profiles').upsert({
        'id': user.id,
        'email': user.email ?? '',
        'full_name': d.fullName,
        'phone': d.phone,
        'father_name': d.fatherName,
        'father_phone': d.fatherPhone,
        'mother_name': d.motherName,
        'mother_phone': d.motherPhone,
        'address': d.address,
        'date_of_birth': d.dateOfBirth,
        'role': role,
        'is_active': true,
      }, onConflict: 'id');
    } catch (_) {
      return const AuthResult(error: 'Failed to update profile details. Please try again.');
    }
    try {
      final p = await fetchProfile(user.id);
      if (p != null) {
        state = state.copyWith(profile: p);
        _syncMonitoring();
      }
    } catch (_) {}
    return const AuthResult();
  }

  Future<AuthResult> forgotPassword(String emailRaw) async {
    final email = emailRaw.trim().toLowerCase();
    if (email.isEmpty) return const AuthResult(error: 'Email is required.');
    // This client uses PKCE, so the verifier lives on this device: the web /reset-password page could never
    // exchange the code. Route through the web callback's android hand-off (→ svrtuition://auth/callback?code=)
    // and let the passwordRecovery auth event open the ResetPassword screen.
    try {
      await supabase.auth.resetPasswordForEmail(email, redirectTo: '${Env.apiUrl}/auth/callback?source=android&next=/reset-password');
    } catch (e) {
      return AuthResult(error: isNetworkError(e) ? networkMsg : errorMessage(e));
    }
    return const AuthResult(success: 'If an account exists for this email, a password reset link has been sent.');
  }

  Future<AuthResult> updatePassword(String password) async {
    if (password.length < 6) return const AuthResult(error: 'Password must be at least 6 characters.');
    try {
      await supabase.auth.updateUser(UserAttributes(password: password));
    } catch (e) {
      return AuthResult(error: errorMessage(e));
    }
    state = state.copyWith(passwordRecovery: false);
    return const AuthResult(success: 'Password updated successfully.');
  }

  /// Everything this account left on the device. [keepQueue]: a sign-out the user did not ask for keeps the
  /// offline write queue, so attendance marked without signal survives an expired session (the server still
  /// authorises every replayed write against whoever signs in next).
  Future<void> _clearLocalData({bool keepQueue = false}) async {
    // Whole read cache, not just the profile: a shared phone must not show the next user this account's data.
    await Storage.removeByPrefix(StorageKeys.cachePrefix);
    await DiskCache.clear();
    // Drafts and device records keyed outside the cache prefix would otherwise surface for the next account.
    for (final prefix in ['svr-quiz-attempt:', 'svr-quiz-builder-draft', 'absent-alerts:', 'svr:parent:', 'svr:pending-upi', 'user_gender_']) {
      await Storage.removeByPrefix(prefix);
    }
    clearMemoryCache();
    invalidateMyBatches();
    if (!keepQueue) {
      await Storage.remove(StorageKeys.offlineQueue);
      await unregisterBackgroundSync();
    }
    setMonitoringUser(id: null, role: null);
  }

  Future<void> signOut() async {
    _signingOut = true;
    try {
      try {
        await disablePushOnServer();
      } catch (_) {}
      await _clearLocalData();
      try {
        await supabase.auth.signOut(scope: SignOutScope.local);
      } catch (_) {}
      // The next Google sign-in shows the account picker again instead of reusing this account.
      if (_googleReady) await GoogleSignIn.instance.signOut().catchError((Object _) {});
      state = const AuthState(initializing: false);
      _profileLoadedFor = null;
    } finally {
      // After the event queue turn: gotrue delivers `signedOut` to the listener asynchronously.
      Future(() => _signingOut = false);
    }
  }

  Future<Profile?> refreshProfile() async {
    final s = state.session;
    if (s == null) return null;
    Profile? p;
    try {
      p = await fetchProfile(s.user.id);
    } catch (_) {
      return null;
    }
    if (p != null && !p.isActive) {
      // Deactivated by an admin mid-session: drop the session like a fresh login would.
      await signOut();
      return null;
    }
    if (p != null) {
      if (!_sameProfile(p)) state = state.copyWith(profile: p);
      await Storage.setJSON('${StorageKeys.cachePrefix}profile:${s.user.id}', p.toJson());
    }
    return p;
  }

  /// Optimistic local profile update (e.g. after the profile screen saves) without a refetch.
  void setProfile(Profile p) => state = state.copyWith(profile: p);

  Future<AuthResult> deleteAccount() async {
    try {
      final r = await api<Map<String, dynamic>?>('/api/account/delete', body: {'email': state.session?.user.email, 'userId': state.session?.user.id, 'reason': 'user_requested'});
      if (r?['error'] != null) return AuthResult(error: r!['error'].toString());
      await signOut();
      return AuthResult(success: r?['message']?.toString() ?? 'Your account and personal records have been permanently deleted.');
    } catch (e) {
      return AuthResult(error: isNetworkError(e) ? networkMsg : errorMessage(e, 'Failed to delete account.'));
    }
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(AuthNotifier.new);

/// Convenience selectors.
final sessionProvider = Provider<Session?>((ref) => ref.watch(authProvider.select((s) => s.session)));
final profileProvider = Provider<Profile?>((ref) => ref.watch(authProvider.select((s) => s.profile)));
final roleProvider = Provider<UserRole?>((ref) => ref.watch(authProvider.select((s) => s.role)));
final userIdProvider = Provider<String?>((ref) => ref.watch(authProvider.select((s) => s.session?.user.id)));
