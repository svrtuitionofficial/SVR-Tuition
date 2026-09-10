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
}

export const KEYS = {
  theme: 'svr:theme',
  cachePrefix: 'svr:cache:',
  offlineQueue: 'svr:offline-queue',
  pushToken: 'svr:push-token',
  splashSeen: 'svr:splash-seen',
}
