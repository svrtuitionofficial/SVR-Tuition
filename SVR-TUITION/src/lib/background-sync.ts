/**
 * Background Sync API Registration Module
 * Registers sync events and periodic sync for offline queue and notifications
 */

import { listOfflineQueue } from '@/lib/offline-store';
import { flushOfflineQueue } from '@/lib/offline-queue';

// Type definitions for Background Sync API (still experimental in some browsers)
interface SyncManager {
  register(tag: string): Promise<void>;
  getTags(): Promise<string[]>;
}

interface SyncRegistration {
  sync?: SyncManager;
  periodicSync?: {
    register(tag: string, options?: { minInterval: number }): Promise<void>;
    getTags(): Promise<string[]>;
    unregister(tag: string): Promise<void>;
  };
}

/**
 * Initialize Background Sync
 * - Registers sync for offline queue processing
 * - Registers periodic sync for notifications/messages
 * Called once on app initialization
 */
export async function initializeBackgroundSync() {
  if (typeof window === 'undefined') return;
  if (!('serviceWorker' in navigator)) return;

  try {
    // Wait for service worker registration
    const registration = (await navigator.serviceWorker.ready) as unknown as SyncRegistration;

    // Register sync for offline queue (delegates back to canonical foreground queue)
    if ('SyncManager' in window && registration.sync) {
      await registerOfflineQueueSync(registration);
    }

    // Listen for SW flush requests so replay always runs with ownerId + navigator.locks.
    navigator.serviceWorker.addEventListener('message', (event: MessageEvent) => {
      if (event.data?.type === 'FLUSH_OFFLINE_QUEUE') {
        void flushOfflineQueue();
      }
    });
  } catch (error) {
    console.warn('Background Sync initialization failed:', error);
  }
}

/**
 * Register sync for offline queue processing
 */
async function registerOfflineQueueSync(registration: SyncRegistration) {
  try {
    // Check if there are pending items before registering
    const queue = await listOfflineQueue();
    if (queue && queue.length > 0 && registration.sync) {
      await registration.sync.register('sync-offline-queue');
      console.log(`Registered sync for ${queue.length} queued requests`);
    }
  } catch (error) {
    console.warn('Failed to register offline queue sync:', error);
  }
}

/**
 * Opt-in helper for periodic sync registration. Never called automatically on mount
 * so browsers are not prompted for Notification permission without a user gesture.
 */
export async function registerPeriodicSync(registration: SyncRegistration) {
  try {
    // Request permission from browser
    const permission = await (Notification as any).requestPermission?.();
    if (permission !== 'granted') {
      console.warn('Notification permission not granted for periodic sync');
      return;
    }

    if (!registration.periodicSync) return;

    // Unregister old tags if they exist
    const tags = await registration.periodicSync.getTags();
    for (const tag of tags) {
      if (tag.startsWith('fetch-')) {
        try {
          await registration.periodicSync.unregister(tag);
        } catch (e) {
          // Ignore unregister errors
        }
      }
    }

    // Register periodic sync with minimum interval (24 hours)
    // The browser may use a longer interval based on battery/network conditions
    await registration.periodicSync.register('fetch-notifications', {
      minInterval: 24 * 60 * 60 * 1000, // 24 hours
    });

    await registration.periodicSync.register('fetch-messages', {
      minInterval: 24 * 60 * 60 * 1000, // 24 hours
    });

    console.log('Periodic sync registered (24-hour interval)');
  } catch (error) {
    if ((error as Error).name === 'NotAllowedError') {
      console.warn('Periodic Background Sync permission denied');
    } else if ((error as Error).name === 'NotSupportedError') {
      console.warn('Periodic Background Sync not supported');
    } else {
      console.warn('Failed to register periodic sync:', error);
    }
  }
}

/**
 * Manually trigger sync for offline queue
 * Called after user actions or network recovery
 */
export async function triggerOfflineQueueSync() {
  if (typeof window === 'undefined') return;
  if (!('serviceWorker' in navigator)) return;

  try {
    const registration = (await navigator.serviceWorker.ready) as unknown as SyncRegistration;
    if ('SyncManager' in window && registration.sync) {
      await registration.sync.register('sync-offline-queue');
      console.log('Manual offline queue sync triggered');
    }
  } catch (error) {
    console.warn('Failed to trigger offline queue sync:', error);
  }
}

/**
 * Manually trigger sync for specific request type
 */
export async function triggerSpecificSync(syncTag: string) {
  if (typeof window === 'undefined') return;
  if (!('serviceWorker' in navigator)) return;

  try {
    const registration = (await navigator.serviceWorker.ready) as unknown as SyncRegistration;
    if ('SyncManager' in window && registration.sync) {
      await registration.sync.register(syncTag);
      console.log(`Manual sync triggered for: ${syncTag}`);
    }
  } catch (error) {
    console.warn(`Failed to trigger sync for ${syncTag}:`, error);
  }
}

/**
 * Listen for network status changes and trigger sync on recovery
 */
export function listenForNetworkRecovery() {
  if (typeof window === 'undefined') return;

  const onOnline = async () => {
    console.log('Network restored - triggering offline queue sync');
    await triggerOfflineQueueSync();
  };

  window.addEventListener('online', onOnline);

  // Return cleanup function
  return () => {
    window.removeEventListener('online', onOnline);
  };
}

/**
 * Listen for sync completion events from service worker
 */
export function listenForSyncCompletion(
  callback: (event: { tag: string; success: boolean }) => void
) {
  if (typeof window === 'undefined') return;
  if (!('serviceWorker' in navigator)) return;

  const handleMessage = (event: MessageEvent) => {
    if (event.data?.type === 'SYNC_COMPLETE') {
      callback({
        tag: event.data.tag,
        success: event.data.success,
      });
    }
  };

  navigator.serviceWorker.addEventListener('message', handleMessage);

  // Return cleanup function
  return () => {
    navigator.serviceWorker.removeEventListener('message', handleMessage);
  };
}

/**
 * Get list of pending syncs
 */
export async function getPendingSyncs(): Promise<string[]> {
  if (typeof window === 'undefined') return [];
  if (!('serviceWorker' in navigator)) return [];

  try {
    const registration = (await navigator.serviceWorker.ready) as unknown as SyncRegistration;
    if ('SyncManager' in window && registration.sync) {
      return (await registration.sync.getTags()) || [];
    }
  } catch (error) {
    console.warn('Failed to get pending syncs:', error);
  }

  return [];
}

/**
 * Get list of registered periodic sync tags
 */
export async function getPeriodicSyncTags(): Promise<string[]> {
  if (typeof window === 'undefined') return [];
  if (!('serviceWorker' in navigator)) return [];

  try {
    const registration = (await navigator.serviceWorker.ready) as unknown as SyncRegistration;
    if (registration.periodicSync) {
      return (await registration.periodicSync.getTags()) || [];
    }
  } catch (error) {
    console.warn('Failed to get periodic sync tags:', error);
  }

  return [];
}
