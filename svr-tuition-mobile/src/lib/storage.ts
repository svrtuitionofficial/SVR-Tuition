import AsyncStorage from '@react-native-async-storage/async-storage'

// localStorage/IndexedDB replacement. Namespaced keys so role data never collides.
export const storage = {
  async getJSON<T>(key: string, fallback: T): Promise<T> {
    try {
      const raw = await AsyncStorage.getItem(key)
      return raw ? (JSON.parse(raw) as T) : fallback
    } catch {
      return fallback
    }
  },
  async setJSON(key: string, value: unknown): Promise<void> {
    try { await AsyncStorage.setItem(key, JSON.stringify(value)) } catch {}
  },
  async remove(key: string): Promise<void> {
    try { await AsyncStorage.removeItem(key) } catch {}
  },
  /** Drop every key under `prefix` (sign-out wipes the whole read cache, not just the profile). */
  async removeByPrefix(prefix: string): Promise<void> {
    try {
      const keys = (await AsyncStorage.getAllKeys()).filter((k) => k.startsWith(prefix))
      if (keys.length) await AsyncStorage.multiRemove(keys)
    } catch {}
  },
  /**
   * Evict `{at, value}` cache entries older than `maxAgeMs`. Runs once per launch so the read cache
   * stays bounded on 2-3 GB phones instead of growing with every screen ever visited.
   */
  async pruneCache(prefix: string, maxAgeMs: number): Promise<number> {
    try {
      const keys = (await AsyncStorage.getAllKeys()).filter((k) => k.startsWith(prefix))
      if (!keys.length) return 0
      const cutoff = Date.now() - maxAgeMs
      const stale: string[] = []
      for (const [key, raw] of await AsyncStorage.multiGet(keys)) {
        try {
          const at = raw ? (JSON.parse(raw) as { at?: number }).at : undefined
          if (typeof at === 'number' && at < cutoff) stale.push(key)
        } catch { stale.push(key) } // unparseable = garbage
      }
      if (stale.length) await AsyncStorage.multiRemove(stale)
      return stale.length
    } catch {
      return 0
    }
  },
}

export const KEYS = {
  theme: 'svr:theme',
  cachePrefix: 'svr:cache:',
  offlineQueue: 'svr:offline-queue',
  pushToken: 'svr:push-token',
  splashSeen: 'svr:splash-seen',
}
