import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'app.dart';
import 'core/env.dart';
import 'core/storage.dart';
import 'core/supabase.dart';
import 'lib/background_sync.dart';
import 'lib/device_profile.dart';
import 'lib/error_reporter.dart';
import 'lib/monitoring.dart';
import 'lib/push.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // No orientation lock (Flutter adaptive guidance; Android 16 ignores locks on large screens anyway): every
  // layout reads the live window size (useLayout / MediaQuery.sizeOf) and the shell switches to a side rail
  // in landscape.
  await Storage.init();
  final ready = Env.isSupabaseConfigured && Env.isValidForEnvironment;
  // Fast parallel startup with timeouts so native platform checks or slow network never freeze the cold start
  await Future.wait([
    initDeviceProfile().timeout(const Duration(milliseconds: 1000), onTimeout: () {}),
    if (ready) initSupabase().timeout(const Duration(milliseconds: 2500), onTimeout: () {}),
  ]);
  // Unconditional: if the probe timed out above, the budget is still applied (Flutter's default is 100 MB).
  applyImageCacheBudget();
  // Push + background sync are not needed for the first frame. One frame later is still inside the splash ->
  // dashboard transition on a budget phone, so wait for the UI to settle. Tap payloads are buffered in push.dart.
  if (ready) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 1500), () async {
        await initPush();
        await initBackgroundSync();
      });
    });
  }
  // Crash reporting wraps runApp so even provider-mount errors are captured. No-op without SENTRY_DSN.
  await runWithMonitoring(() async {
    // After Sentry (when enabled) so both receive uncaught errors; the admin's Health screen gets them either way.
    initErrorReporting();
    runApp(const ProviderScope(child: SvrApp()));
  });
}
