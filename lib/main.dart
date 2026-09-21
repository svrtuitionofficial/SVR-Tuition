import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'app.dart';
import 'core/env.dart';
import 'core/storage.dart';
import 'core/supabase.dart';
import 'lib/background_sync.dart';
import 'lib/device_profile.dart';
import 'lib/device_tier.dart';
import 'lib/monitoring.dart';
import 'lib/push.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await Storage.init();
  // Fast parallel startup with timeouts so native platform checks or slow network never freeze the cold start
  await Future.wait([
    initDeviceTier().timeout(const Duration(milliseconds: 800), onTimeout: () {}),
    initDeviceProfile().timeout(const Duration(milliseconds: 800), onTimeout: () {}),
    if (Env.isSupabaseConfigured) initSupabase().timeout(const Duration(milliseconds: 2500), onTimeout: () {}),
  ]);
  // Push + background sync are not needed for the first frame: defer them so a budget phone paints the
  // splash/landing sooner. Push tap payloads are still consumed (getInitialMessage runs inside initPush).
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    await initPush();
    await initBackgroundSync();
  });
  // Crash reporting wraps runApp so even provider-mount errors are captured. No-op without SENTRY_DSN.
  await runWithMonitoring(() async => runApp(const ProviderScope(child: SvrApp())));
}
