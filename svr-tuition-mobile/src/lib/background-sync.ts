/**
 * Periodic background flush of the offline write queue (expo-background-task over WorkManager /
 * BGTaskScheduler). Foreground flush on app open remains the primary path; this catches the case
 * where a tutor marked attendance offline and did not reopen the app for hours.
 * OS floor is 15 min and the OS may run it far less often on battery-saver phones; that is fine.
 */
import * as BackgroundTask from 'expo-background-task'
import * as TaskManager from 'expo-task-manager'
import { flushOfflineQueue, getQueuedEntries } from './offline-queue'
import { captureException } from './monitoring'

export const BACKGROUND_SYNC_TASK = 'svr-offline-queue-flush'

TaskManager.defineTask(BACKGROUND_SYNC_TASK, async () => {
  try {
    if (!(await getQueuedEntries()).length) return BackgroundTask.BackgroundTaskResult.Success
    await flushOfflineQueue()
    return BackgroundTask.BackgroundTaskResult.Success
  } catch (e) {
    captureException(e, { where: 'background-sync' })
    return BackgroundTask.BackgroundTaskResult.Failed
  }
})

/** Idempotent; registration persists across restarts. Safe in Expo Go (status Restricted → no-op). */
export async function registerBackgroundSync() {
  try {
    if ((await BackgroundTask.getStatusAsync()) !== BackgroundTask.BackgroundTaskStatus.Available) return
    if (await TaskManager.isTaskRegisteredAsync(BACKGROUND_SYNC_TASK)) return
    await BackgroundTask.registerTaskAsync(BACKGROUND_SYNC_TASK, { minimumInterval: 30 })
  } catch {}
}

export async function unregisterBackgroundSync() {
  try {
    if (await TaskManager.isTaskRegisteredAsync(BACKGROUND_SYNC_TASK)) await BackgroundTask.unregisterTaskAsync(BACKGROUND_SYNC_TASK)
  } catch {}
}
