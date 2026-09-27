/// Periodic background flush of the offline write queue (workmanager over WorkManager /
/// BGTaskScheduler). Foreground flush on app open remains the primary path; this catches the case
/// where a tutor marked attendance offline and did not reopen the app for hours.
/// OS floor is 15 min and the OS may run it far less often on battery-saver phones; that is fine.
library;

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../core/env.dart';
import '../core/storage.dart';
import '../core/supabase.dart';
import 'monitoring.dart';
import 'offline_queue.dart';

const backgroundSyncTask = 'svr-offline-queue-flush';

/// Runs in a fresh background isolate: nothing from main() is initialised here.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      if (!Env.isSupabaseConfigured) return true; // nothing can be replayed without a backend session
      await Storage.init();
      await initSupabase();
      if ((await getQueuedEntries()).isEmpty) return true;
      await flushOfflineQueue();
      return true;
    } catch (e, st) {
      captureException(e, stack: st, context: {'where': 'background-sync'});
      return false;
    }
  });
}

/// Call once at app start (before runApp) so [registerBackgroundSync] has a dispatcher.
Future<void> initBackgroundSync() async {
  try {
    await Workmanager().initialize(callbackDispatcher);
  } catch (_) {}
}

/// Idempotent; registration persists across restarts (existing work is kept, not replaced).
Future<void> registerBackgroundSync() async {
  try {
    await Workmanager().registerPeriodicTask(
      backgroundSyncTask,
      backgroundSyncTask,
      frequency: const Duration(minutes: 30),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  } catch (_) {}
}

Future<void> unregisterBackgroundSync() async {
  try {
    await Workmanager().cancelByUniqueName(backgroundSyncTask);
  } catch (_) {}
}
