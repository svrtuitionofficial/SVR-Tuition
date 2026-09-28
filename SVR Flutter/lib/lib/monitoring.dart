import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../core/env.dart';
import 'device_tier.dart';

/// Crash + error reporting. No-op when SENTRY_DSN is empty, so dev builds and forks run exactly as before.
bool get monitoringEnabled => Env.sentryDsn.startsWith('https://');

/// Performance traces sampled per tier: a 2 GB phone pays for fewer transactions (and their uploads).
double tracesSampleRateFor(DeviceTier tier) => tier == DeviceTier.low ? 0.05 : 0.2;

// go_router hands every page `arguments` = path + query params (chat routes carry `?name=&email=`); the
// navigator observer copies them onto navigation transactions and breadcrumbs.
const _routeArgs = 'route_settings_arguments';

/// Use in place of `WidgetsFlutterBinding.ensureInitialized()`: Sentry's slow/frozen-frame tracking only hooks
/// its own binding. Plain binding when disabled.
void ensureMonitoringBinding() => monitoringEnabled ? SentryWidgetsFlutterBinding.ensureInitialized() : WidgetsFlutterBinding.ensureInitialized();

/// Wrap `runApp` so native + Dart errors are captured. Identity when disabled.
Future<void> runWithMonitoring(Future<void> Function() appRunner) async {
  if (!monitoringEnabled) return appRunner();
  await SentryFlutter.init(
    (o) {
      o.dsn = Env.sentryDsn;
      // Auto instrumentation: app start (cold/warm) + per-route TTID via SentryNavigatorObserver, frame delay.
      // TTFD stays off (needs reportFullyDisplayed() per screen); tap tracing off (needs a wrapper widget and
      // opens a transaction per tap: battery for little signal).
      o.tracesSampleRate = tracesSampleRateFor(deviceTier);
      o.enableAutoPerformanceTracing = true;
      o.enableTimeToFullDisplayTracing = false;
      o.enableUserInteractionTracing = false;
      // Never ship request bodies / headers: student and payment data live in them.
      o.sendDefaultPii = false;
      o.maxBreadcrumbs = deviceTier == DeviceTier.low ? 30 : 100;
      o.beforeBreadcrumb = (crumb, hint) => crumb?.category == 'console' ? null : crumb;
      o.beforeSendTransaction = (tx, hint) => _scrubRouteArgs(tx);
      o.debug = false;
      o.enableAutoSessionTracking = !kDebugMode;
    },
    appRunner: appRunner,
  );
  Sentry.configureScope((s) => s.setTag('device.tier', deviceTier.name));
}

SentryTransaction _scrubRouteArgs(SentryTransaction tx) {
  final trace = tx.contexts.trace;
  if (trace?.data?.containsKey(_routeArgs) ?? false) trace!.data = Map.of(trace.data!)..remove(_routeArgs);
  // ignore: deprecated_member_use
  final extra = tx.extra;
  // ignore: deprecated_member_use
  if (extra != null && extra.containsKey(_routeArgs)) tx.extra = Map.of(extra)..remove(_routeArgs);
  return tx;
}

/// Route-change observers for `GoRouter(observers:)`: one navigation transaction + TTID span per screen,
/// named by the route pattern (`/student/chat/:tutorId`, never the concrete id). Empty when disabled.
/// A fresh instance per call: an observer can only be attached to one Navigator.
List<NavigatorObserver> monitoringNavigatorObservers() => monitoringEnabled
    ? [SentryNavigatorObserver(routeNameExtractor: (s) => s == null ? null : RouteSettings(name: s.name))]
    : const [];

void captureException(Object e, {StackTrace? stack, Map<String, Object?>? context}) {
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
