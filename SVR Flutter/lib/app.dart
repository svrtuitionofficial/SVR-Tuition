import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'auth/auth_provider.dart';
import 'core/disk_cache.dart';
import 'core/env.dart';
import 'core/storage.dart';
import 'core/supabase.dart';
import 'hooks/use_async_data.dart' show releaseMemoryCaches;
import 'lib/background_sync.dart';
import 'lib/device_profile.dart';
import 'lib/device_tier.dart';
import 'lib/offline_queue.dart';
import 'lib/push.dart';
import 'lib/upi_payment.dart';
import 'models/profile.dart';
import 'navigation/router.dart';
import 'shell/biometric_gate.dart';
import 'shell/error_boundary.dart';
import 'shell/offline_banner.dart';
import 'shell/push_prompt.dart';
import 'shell/route_memory.dart';
import 'shell/upload_progress_banner.dart';
import 'theme/theme.dart';
import 'ui/page_state.dart';
import 'ui/text.dart' show kMaxFontScale;
import 'ui/toast.dart';
import 'lib/app_update.dart';

const _cacheMaxAge = Duration(days: 14);

/// Disk budget for the offline read cache. Age alone does not bound it: an admin who opens every roster in a
/// fortnight can hold hundreds of megabytes, on the phones with the least storage to spare.
int cacheMaxBytes(DeviceTier tier) => 1024 * 1024 * switch (tier) { DeviceTier.low => 32, DeviceTier.mid => 64, DeviceTier.high => 128 };

final _rolePath = RegExp(r'^/(student|tutor|parent|admin)(?:[/?]|$)');

/// The in-app path a link opens, or null when it is not a role deep link (auth callbacks belong to AuthNotifier).
/// `svrtuition://student/homework/1?x=1` and `https://<site>/student/homework/1?x=1` both give
/// `/student/homework/1?x=1`.
String? rolePathFromLink(Uri uri) {
  final query = uri.hasQuery ? '?${uri.query}' : '';
  final path = uri.scheme == 'svrtuition' ? '/${uri.host}${uri.path}$query' : '${uri.path}$query';
  return _rolePath.hasMatch(path) ? path : null;
}

class SvrApp extends ConsumerWidget {
  const SvrApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(themeProvider);
    final c = theme.colors;
    final router = ref.watch(routerProvider);
    final configured = Env.isSupabaseConfigured;
    final overlay = systemOverlayFor(c, theme.isDark);

    final liteMotion = ref.watch(perfProvider.select((b) => b.level == PerfLevel.lite));
    final materialTheme = buildMaterialTheme(c, theme.isDark, liteMotion: liteMotion);
    if (!configured) {
      return MaterialApp(
        title: 'SVR Tuition',
        theme: materialTheme,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ErrorState(
                title: 'Configuration Required',
                error: 'Supabase project credentials are not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY via --dart-define-from-file=env.json.',
              ),
            ),
          ),
        ),
      );
    }

    return MaterialApp.router(
      title: 'SVR Tuition',
      debugShowCheckedModeBanner: false,
      theme: materialTheme,
      themeMode: theme.isDark ? ThemeMode.dark : ThemeMode.light,
      darkTheme: materialTheme,
      routerConfig: router,
      // System 200% font never breaks fixed rows: one clamp for the whole tree (AppText clamps too, for RichText callers).
      // The region covers every screen without an AppBar of its own (tab screens, splash, auth); it is applied
      // by the compositor, so a live theme switch restyles the system bars in the same frame.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlay,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: kMaxFontScale,
          child: ErrorBoundary(
            child: _Shell(router: router, child: child ?? const SizedBox.shrink()),
          ),
        ),
      ),
    );
  }
}

/// RN `Shell`: overlays + app-level lifecycle effects (foreground refresh, queue flush, push taps, deep links).
class _Shell extends ConsumerStatefulWidget {
  final GoRouter router;
  final Widget child;
  const _Shell({required this.router, required this.child});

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
    // Housekeeping (a prefs scan that JSON-decodes every cached entry + a directory walk) waits until the first
    // screens have painted instead of competing with them.
    Future.delayed(const Duration(seconds: 4), () {
      Storage.pruneCache(StorageKeys.cachePrefix, _cacheMaxAge).catchError((_) => 0);
      DiskCache.prune(_cacheMaxAge, maxBytes: cacheMaxBytes(deviceTier)).catchError((_) => 0);
    });

    // Play in-app update: once a day, after the first frame, Android Play builds only; never throws.
    scheduleAppUpdateCheck();

    // Push notification taps → navigate by the payload url (same deep links the web push used).
    _pushSub = pushOpenedUrls.listen((url) => openWebPath(ref, url));

    // svrtuition://student/... and https://svr-tuition.vercel.app/<role>/... role deep links.
    final links = AppLinks();
    void handle(Uri uri) {
      final path = rolePathFromLink(uri);
      if (path != null) openWebPath(ref, path);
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
  void didHaveMemoryPressure() => releaseMemoryCaches();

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
    // Only the two fields this shell reads: a whole-state watch rebuilt it on every token refresh and profile reload.
    final hasSession = ref.watch(authProvider.select((s) => s.session != null));
    final readyRole = ref.watch(authProvider.select((s) => s.readyRole));

    // Background queue flush only while signed in (unregistered in signOut).
    ref.listen<bool>(authProvider.select((s) => s.session != null), (prev, has) {
      if (has) registerBackgroundSync();
    });
    if (hasSession && !_syncRegistered) {
      _syncRegistered = true;
      registerBackgroundSync();
    }

    // Cold start after Android killed the app while a UPI app was in front: reopen Payments, where the
    // screen restores the same bill from the persisted pending-UPI record. Once per launch, students/parents only.
    if (!_upiResumeChecked && (readyRole == UserRole.student || readyRole == UserRole.parent)) {
      _upiResumeChecked = true;
      hasPendingUpi().then((yes) {
        if (yes) openWebPath(ref, '/${readyRole!.name}/payments');
      }).catchError((_) {});
    }

    return BiometricGate(
      child: Stack(
        children: [
          // Same widget slot signed in or out: the router below keeps its state when the session changes.
          OfflineBannerLayout(enabled: hasSession, child: widget.child),
          if (hasSession) const PushPrompt(),
          const UploadProgressBanner(),
          const ToastHost(),
          RouteMemory(
            changes: widget.router.routerDelegate,
            // Only a signed-in role screen is worth coming back to; the auth gate owns everything else.
            current: () {
              final loc = widget.router.routerDelegate.currentConfiguration.uri.toString();
              return _rolePath.hasMatch(loc) ? loc : null;
            },
            onRestore: (path) => openWebPath(ref, path),
          ),
        ],
      ),
    );
  }
}
