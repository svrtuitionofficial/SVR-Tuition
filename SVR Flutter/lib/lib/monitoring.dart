import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../core/env.dart';
import 'device_tier.dart';
import 'error_reporter.dart';

/// Crash + error reporting. No-op when SENTRY_DSN is empty or env config is invalid.
bool get monitoringEnabled => Env.isValidForEnvironment && Env.sentryDsn.startsWith('https://');

/// Wrap `runApp` so native + Dart errors are captured. Identity when disabled.
Future<void> runWithMonitoring(Future<void> Function() appRunner) async {
  if (!monitoringEnabled) return appRunner();
  await SentryFlutter.init(
    (o) {
      o.dsn = Env.sentryDsn;
      o.environment = Env.appEnv;
      o.tracesSampleRate = 0.2;
      // Never ship request bodies / headers: student and payment data live in them.
      o.sendDefaultPii = false;
      o.maxBreadcrumbs = deviceTier == DeviceTier.low ? 30 : 100;
      o.beforeBreadcrumb = (crumb, hint) => crumb?.category == 'console' ? null : crumb;
      o.debug = false;
      o.enableAutoSessionTracking = !kDebugMode;
    },
    appRunner: appRunner,
  );
  Sentry.configureScope((s) => s.setTag('device.tier', deviceTier.name));
}

void captureException(Object e, {StackTrace? stack, Map<String, Object?>? context}) {
  // Always reaches the admin's System Health screen, Sentry or not.
  reportAppError(e, stack, context: context);
  if (!monitoringEnabled) return;
  Sentry.captureException(e, stackTrace: stack, withScope: (s) {
    context?.forEach((k, v) => s.setContexts(k, v));
  });
}

/// Identify the account (id + role only, never name/email) so crashes group per role.
void setMonitoringUser({required String? id, required String? role}) {
  if (!monitoringEnabled) return;
  Sentry.configureScope((s) {
    s.setUser(id == null ? null : SentryUser(id: id));
    s.setTag('user.role', role ?? 'anonymous');
  });
}
