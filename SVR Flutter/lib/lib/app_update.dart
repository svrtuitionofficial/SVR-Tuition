import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';

import '../core/storage.dart';
import '../navigation/router.dart' show rootNavigatorKey;

/// Google Play in-app updates (Android only). Every failure is swallowed: sideloaded / debug / non-Play
/// installs and devices without the Play Store throw from the plugin and simply get no prompt.
const _kCheckedAt = 'svr:app-update-checked-at';
const _checkEvery = Duration(hours: 24);

/// Whether a Play check is due: never checked, 24 h since the last one, or the clock went backwards.
bool updateCheckDue(num? lastCheckedMs, int nowMs) => lastCheckedMs == null || nowMs < lastCheckedMs || nowMs - lastCheckedMs >= _checkEvery.inMilliseconds;

enum UpdateFlow { none, immediate, flexible }

/// Priority ≥ 4 (set per release in the Play Developer API) or a build 14+ days stale forces the full-screen
/// flow when Play allows it; anything else downloads in the background.
UpdateFlow pickUpdateFlow(AppUpdateInfo info) {
  if (info.updateAvailability != UpdateAvailability.updateAvailable) return UpdateFlow.none;
  final urgent = info.updatePriority >= 4 || (info.clientVersionStalenessDays ?? 0) >= 14;
  if (urgent && info.immediateUpdateAllowed) return UpdateFlow.immediate;
  return info.flexibleUpdateAllowed ? UpdateFlow.flexible : UpdateFlow.none;
}

Future<void> checkForAppUpdate(BuildContext context) async {
  if (kDebugMode || !Platform.isAndroid) return;
  try {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!updateCheckDue(await Storage.getJSON<num?>(_kCheckedAt, null), now)) return;
    // Stamped before asking Play, so a build that throws is not re-asked on every launch.
    await Storage.setJSON(_kCheckedAt, now);
    final info = await InAppUpdate.checkForUpdate();
    // Downloaded on an earlier run but never installed: offer the restart straight away.
    if (info.installStatus == InstallStatus.downloaded) {
      if (context.mounted) _offerRestart(context);
      return;
    }
    switch (pickUpdateFlow(info)) {
      case UpdateFlow.immediate:
        await InAppUpdate.performImmediateUpdate();
      case UpdateFlow.flexible:
        // Completes once the download has finished (or throws / returns a denial).
        if (await InAppUpdate.startFlexibleUpdate() == AppUpdateResult.success && context.mounted) _offerRestart(context);
      case UpdateFlow.none:
        break;
    }
  } catch (_) {
    // Not installed from Play, Play services missing, or the user backed out: nothing to offer.
  }
}

void _offerRestart(BuildContext context) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
    behavior: SnackBarBehavior.floating,
    duration: const Duration(seconds: 30),
    content: const Text('Update ready'),
    action: SnackBarAction(label: 'Restart', onPressed: () => InAppUpdate.completeFlexibleUpdate().catchError((_) {})),
  ));
}

/// Call once from the app shell (e.g. its `initState`). Runs a few seconds after the first frame so the Play
/// round trip never competes with startup work, against the root navigator (lives as long as the app).
void scheduleAppUpdateCheck() {
  if (kDebugMode || !Platform.isAndroid) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Future.delayed(const Duration(seconds: 5), () {
      final ctx = rootNavigatorKey.currentContext;
      if (ctx != null && ctx.mounted) checkForAppUpdate(ctx);
    });
  });
}
