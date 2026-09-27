import { useCallback, useEffect, useRef, useState } from 'react'
import { useFocusEffect } from '@react-navigation/native'
import { storage, KEYS } from '../lib/storage'
import { isNetworkError } from '../lib/api'
import { deviceTier } from '../lib/device-tier'

type Options = {
  /** Persist last good result in AsyncStorage under this key (offline read-cache, replaces IndexedDB read cache). */
  cacheKey?: string
  /** Re-run fetcher when the screen regains focus (default true). */
  refetchOnFocus?: boolean
  enabled?: boolean
  deps?: unknown[]
}

export type AsyncData<T> = {
  data: T | null
  loading: boolean
  refreshing: boolean
  error: unknown
  /** true when data came from the offline cache because the network fetch failed */
  fromCache: boolean
  refetch: () => Promise<void>
  refresh: () => Promise<void>
  setData: React.Dispatch<React.SetStateAction<T | null>>
}

type Entry = { at: number; value: unknown }
// Process-lifetime layer over AsyncStorage: revisiting a screen paints synchronously, no disk read, no spinner.
// Bounded LRU (Map keeps insertion order): admin payloads are tens of MB; a 2 GB phone cannot hold every screen ever visited.
const mem = new Map<string, Entry>()
const MEM_MAX = { high: 120, mid: 60, low: 25 }[deviceTier]
function memSet(key: string, entry: Entry) {
  mem.delete(key)
  mem.set(key, entry)
  if (mem.size > MEM_MAX) mem.delete(mem.keys().next().value as string)
}
/** Sign-out: the next account must not paint the previous account's screens. */
export function clearMemoryCache() { mem.clear() }
const memKey = (k: string) => KEYS.cachePrefix + k

/**
 * Replaces useDataCache + server-component fetching.
 * Stale-while-revalidate: cached data shown immediately, fetch runs in background.
 */
export function useAsyncData<T>(fetcher: () => Promise<T>, opts: Options = {}): AsyncData<T> {
  const { cacheKey, refetchOnFocus = true, enabled = true, deps = [] } = opts
  const initial = cacheKey ? mem.get(memKey(cacheKey)) : undefined
  const [data, setData] = useState<T | null>(initial ? (initial.value as T) : null)
  const [loading, setLoading] = useState(enabled && !initial)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const cacheKeyRef = useRef(cacheKey)
  cacheKeyRef.current = cacheKey
  const [fromCache, setFromCache] = useState(!!initial)
  const mounted = useRef(true)
  const fetcherRef = useRef(fetcher)
  fetcherRef.current = fetcher
  const hydrated = useRef(!!initial)
  // Monotonic id so a slow fetch for an old key/deps cannot overwrite the result of a newer one.
  const runId = useRef(0)
  // The `run` the initial effect fired for; the focus effect skips that one so a memory hit doesn't fetch twice on mount.
  const initialRanFor = useRef<unknown>(null)

  useEffect(() => () => { mounted.current = false }, [])

  const run = useCallback(async (isRefresh: boolean) => {
    if (!enabled) return
    const id = ++runId.current
    if (isRefresh) setRefreshing(true)
    else if (!hydrated.current && !initial) setLoading(true)
    try {
      const result = await fetcherRef.current()
      if (!mounted.current || id !== runId.current) return
      setData(result)
      setError(null)
      setFromCache(false)
      hydrated.current = true
      if (cacheKey) {
        const entry = { at: Date.now(), value: result }
        memSet(memKey(cacheKey), entry)
        storage.setJSON(memKey(cacheKey), entry)
      }
    } catch (e) {
      if (!mounted.current || id !== runId.current) return
      if (cacheKey && isNetworkError(e)) {
        const cached = mem.get(memKey(cacheKey)) ?? (await storage.getJSON<Entry | null>(memKey(cacheKey), null))
        if (cached) {
          setData(cached.value as T)
          setFromCache(true)
          hydrated.current = true
          setError(null)
          return
        }
      }
      setError(e)
    } finally {
      if (mounted.current && id === runId.current) { setLoading(false); setRefreshing(false) }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [enabled, cacheKey, initial, ...deps])

  // Initial: hydrate from memory (sync) or disk (async) for an instant paint, then fetch.
  useEffect(() => {
    let cancelled = false
    const hit = cacheKey ? mem.get(memKey(cacheKey)) : undefined
    // deps/cacheKey changed after a previous load: show the new key's cached data, or nothing, never the old key's.
    if (hydrated.current || hit) {
      hydrated.current = !!hit
      setData(hit ? (hit.value as T) : null)
      setError(null)
      setFromCache(!!hit)
      if (hit) setLoading(false)
    }
    ;(async () => {
      if (cacheKey && !hit) {
        const cached = await storage.getJSON<Entry | null>(memKey(cacheKey), null)
        if (cached && !cancelled && mounted.current) {
          memSet(memKey(cacheKey), cached)
          setData(cached.value as T)
          setFromCache(true)
          setLoading(false)
          hydrated.current = true
        }
      }
      if (!cancelled) run(false)
    })()
    initialRanFor.current = run
    return () => { cancelled = true }
  }, [run, cacheKey])

  useFocusEffect(useCallback(() => {
    if (initialRanFor.current === run) { initialRanFor.current = null; return }
    // Focus revalidation runs silently in the background
    if (refetchOnFocus && hydrated.current) run(false)
  }, [refetchOnFocus, run]))

  // Optimistic edits write through to the cache so leaving and returning does not flash the pre-edit data.
  const setDataCached = useCallback<React.Dispatch<React.SetStateAction<T | null>>>((next) => {
    setData((prev) => {
      const value = typeof next === 'function' ? (next as (p: T | null) => T | null)(prev) : next
      const key = cacheKeyRef.current
      if (key && value !== null) {
        const entry = { at: Date.now(), value }
        memSet(memKey(key), entry)
        storage.setJSON(memKey(key), entry)
      }
      return value
    })
  }, [])

  return { data, loading, refreshing, error, fromCache, refetch: () => run(false), refresh: () => run(true), setData: setDataCached }
}
