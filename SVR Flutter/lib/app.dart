import 'lib/error_reporter.dart';
import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'auth/auth_provider.dart';
import 'core/disk_cache.dart';
import 'core/env.dart';
import 'core/storage.dart';
import 'core/supabase.dart';
import 'lib/background_sync.dart';
import 'lib/device_profile.dart';
import 'lib/offline_queue.dart';
import 'lib/push.dart';
import 'lib/upi_payment.dart';
import 'models/profile.dart';
import 'navigation/router.dart';
import 'shell/biometric_gate.dart';
import 'shell/error_boundary.dart';
import 'shell/offline_banner.dart';
import 'shell/push_prompt.dart';
import 'shell/upload_progress_banner.dart';
import 'theme/theme.dart';
import 'ui/page_state.dart';
import 'ui/text.dart' show kMaxFontScale;
import 'ui/toast.dart';

const _cacheMaxAge = Duration(days: 14);

class SvrApp extends ConsumerWidget {
  const SvrApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(themeProvider);
    final c = theme.colors;
    final router = ref.watch(routerProvider);
    errorRouteResolver = () => router.routerDelegate.currentConfiguration.uri.path;
    final configured = Env.isSupabaseConfigured;

    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: theme.isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: theme.isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: c.card,
      systemNavigationBarIconBrightness: theme.isDark ? Brightness.light : Brightness.dark,
    ));

    final liteMotion = ref.watch(perfProvider.select((b) => b.level == PerfLevel.lite));
    final materialTheme = buildMaterialTheme(c, theme.isDark, liteMotion: liteMotion);
    if (!configured || !Env.isValidForEnvironment) {
      return MaterialApp(
        title: Env.appLabel,
        theme: materialTheme,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ErrorState(
                title: 'Configuration Required',
                error: Env.configurationError,
              ),
            ),
          ),
        ),
      );
    }

    return MaterialApp.router(
      title: Env.appLabel,
      debugShowCheckedModeBanner: false,
      theme: materialTheme,
      themeMode: theme.isDark ? ThemeMode.dark : ThemeMode.light,
      darkTheme: materialTheme,
      routerConfig: router,
      // System 200% font never breaks fixed rows: one clamp for the whole tree (AppText clamps too, for RichText callers).
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: kMaxFontScale,
        child: ErrorBoundary(
          child: _Shell(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
  }
}

/// RN `Shell`: overlays + app-level lifecycle effects (foreground refresh, queue flush, push taps, deep links).
class _Shell extends ConsumerStatefulWidget {
  final Widget child;
  const _Shell({required this.child});

  @override
  ConsumerState<_Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<_Shell> with WidgetsBindingObserver {
  StreamSubscription<String>? _pushSub;
  StreamSubscription<Uri>? _linkSub;
  bool _upiResumeChecked = false;
  bool _syncRegistered = false;
  int _profileRefreshedAt = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    flushOfflineQueue().catchError((_) => const FlushResult(sent: 0, failed: 0, remaining: 0));
    // Keep cache directory traversal and legacy JSON decoding off the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Storage.pruneCache(StorageKeys.cachePrefix, _cacheMaxAge).catchError((_) => 0);
      DiskCache.prune(_cacheMaxAge).catchError((_) => 0);
    });

    // Push notification taps → navigate by the payload url (same deep links the web push used).
    _pushSub = pushOpenedUrls.listen((url) => openWebPath(ref, url));

    // <deepLinkScheme>://student/... and <apiUrl>/<role>/... role deep links.
    final links = AppLinks();
    void handle(Uri uri) {
      final path = uri.scheme == Env.deepLinkScheme || uri.scheme == 'svrtuition'
          ? '/${uri.host}${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}'
          : '${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
      if (RegExp(r'^/(student|tutor|parent|admin)(?:[/?]|$)').hasMatch(path)) openWebPath(ref, path);
    }

    links.getInitialLink().then((u) {
      if (u != null) handle(u);
    }).catchError((_) {});
    _linkSub = links.uriLinkStream.listen(handle);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pushSub?.cancel();
    _linkSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    () async {
      // Foreground: refresh session if close to expiry (AppShell keep-alive) + flush queued writes.
      try {
        final s = supabase.auth.currentSession;
        final exp = s?.expiresAt != null ? s!.expiresAt! * 1000 : 0;
        if (exp > 0 && exp - DateTime.now().millisecondsSinceEpoch <= 5 * 60 * 1000) await supabase.auth.refreshSession();
      } catch (_) {}
      // Pick up admin changes (deactivation, suspension, payment lock) made while the app was backgrounded.
      // Android reports a resume for every notification-shade dismiss and screen-on; once per 5 min is plenty.
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _profileRefreshedAt > 5 * 60 * 1000) {
        _profileRefreshedAt = now;
        ref.read(authProvider.notifier).refreshProfile().catchError((_) => null);
      }
      flushOfflineQueue().catchError((_) => const FlushResult(sent: 0, failed: 0, remaining: 0));
      rejoinRealtime();
    }();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final session = auth.session;

    // Background queue flush only while signed in (unregistered in signOut).
    ref.listen<bool>(authProvider.select((s) => s.session != null), (prev, has) {
      if (has) registerBackgroundSync();
    });
    if (session != null && !_syncRegistered) {
      _syncRegistered = true;
      registerBackgroundSync();
    }

    // Cold start after Android killed the app while a UPI app was in front: reopen Payments, where the
    // screen restores the same bill from the persisted pending-UPI record. Once per launch, students/parents only.
    final readyRole = auth.readyRole;
    if (!_upiResumeChecked && (readyRole == UserRole.student || readyRole == UserRole.parent)) {
      _upiResumeChecked = true;
      hasPendingUpi().then((yes) {
        if (yes) openWebPath(ref, '/${readyRole!.name}/payments');
      }).catchError((_) {});
    }

    return BiometricGate(
      child: Stack(
        children: [
          Column(
            children: [
              if (Env.isStaging) const _StagingBanner(),
              if (session != null) const RepaintBoundary(child: OfflineBanner()),
              Expanded(child: widget.child),
            ],
          ),
          if (session != null) const PushPrompt(),
          const UploadProgressBanner(),
          const ToastHost(),
        ],
      ),
    );
  }
}

class _StagingBanner extends StatelessWidget {
  const _StagingBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFF59E0B),
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 2, bottom: 3, left: 12, right: 12),
      child: const Text(
        'STAGING · Synthetic data only · Outbound sandboxed',
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Color(0xFF451A03), fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}
