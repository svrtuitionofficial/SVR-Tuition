'use client'

import { useState, useEffect, useCallback, useRef } from 'react'

interface CacheEntry<T> {
  data: T
  timestamp: number
}

interface UseDataCacheOptions<T> {
  /** Time-to-live in milliseconds (default: 30000 = 30s) */
  ttl?: number
  /** If true, returns stale data while revalidating (default: true) */
  staleWhileRevalidate?: boolean
  /** Initial data to use before first fetch */
  initialData?: T
  /** Key to identify this cache entry (for cache invalidation) */
  cacheKey?: string
}

interface UseDataCacheResult<T> {
  data: T | undefined
  error: Error | undefined
  isLoading: boolean
  isValidating: boolean
  isStale: boolean
  mutate: () => Promise<void>
  invalidate: () => void
}

// Global cache store (survives component remounts within session)
const globalCache = new Map<string, CacheEntry<unknown>>()

/**
 * Client-side caching hook with stale-while-revalidate behavior.
 * Perfect for admin list data that doesn't change frequently.
 * 
 * @param fetcher - Async function to fetch data
 * @param options - Cache options (ttl, staleWhileRevalidate, initialData, cacheKey)
 * @returns Object with data, error, loading states, and mutate function
 * 
 * @example
 * const { data: students, isLoading, mutate } = useDataCache(
 *   () => fetch('/api/admin/users?role=student').then(r => r.json()),
 *   { ttl: 60000, cacheKey: 'admin-students' }
 * )
 */
export function useDataCache<T>(
  fetcher: () => Promise<T>,
  options: UseDataCacheOptions<T> = {}
): UseDataCacheResult<T> {
  const {
    ttl = 30000, // 30 seconds default
    staleWhileRevalidate = true,
    initialData,
    cacheKey,
  } = options

  const [data, setData] = useState<T | undefined>(initialData)
  const [error, setError] = useState<Error | undefined>()
  const [isLoading, setIsLoading] = useState(!initialData)
  const [isValidating, setIsValidating] = useState(false)
  const [isStale, setIsStale] = useState(false)

  const fetcherRef = useRef(fetcher)

  useEffect(() => {
    fetcherRef.current = fetcher
  }, [fetcher])

  // Check cache on mount
  useEffect(() => {
    if (cacheKey) {
      const cached = globalCache.get(cacheKey) as CacheEntry<T> | undefined
      if (cached) {
        setData(cached.data)
        const age = Date.now() - cached.timestamp
        setIsStale(age > ttl)
        setIsLoading(false)
      }
    }
  }, [cacheKey, ttl])

  const fetchData = useCallback(async (isRevalidation = false) => {
    if (isRevalidation) {
      setIsValidating(true)
    } else {
      setIsLoading(true)
    }
    setError(undefined)

    try {
      const result = await fetcherRef.current()
      setData(result)
      setIsStale(false)
      
      // Update global cache
      if (cacheKey) {
        globalCache.set(cacheKey, {
          data: result,
          timestamp: Date.now(),
        })
      }
    } catch (err) {
      setError(err instanceof Error ? err : new Error(String(err)))
    } finally {
      setIsLoading(false)
      setIsValidating(false)
    }
  }, [cacheKey])

  // Initial fetch or revalidation based on cache state
  useEffect(() => {
    if (cacheKey) {
      const cached = globalCache.get(cacheKey) as CacheEntry<T> | undefined
      if (cached) {
        const age = Date.now() - cached.timestamp
        if (age <= ttl) {
          // Fresh data, no fetch needed
          setData(cached.data)
          setIsLoading(false)
          return
        }
        // Stale data - revalidate
        if (staleWhileRevalidate) {
          setData(cached.data)
          setIsLoading(false)
          setIsStale(true)
          void fetchData(true)
        } else {
          void fetchData(false)
        }
        return
      }
    }
    // No cache, fetch fresh
    void fetchData(false)
  }, [cacheKey, ttl, staleWhileRevalidate, fetchData])

  const mutate = useCallback(async () => {
    await fetchData(true)
  }, [fetchData])

  const invalidate = useCallback(() => {
    if (cacheKey) {
      globalCache.delete(cacheKey)
    }
    setIsStale(true)
    void fetchData(false)
  }, [cacheKey, fetchData])

  return {
    data,
    error,
    isLoading,
    isValidating,
    isStale,
    mutate,
    invalidate,
  }
}

/**
 * Invalidate a specific cache entry by key.
 * Useful for invalidating cache after mutations.
 */
export function invalidateCache(cacheKey: string): void {
  globalCache.delete(cacheKey)
}

/**
 * Invalidate all cache entries.
 */
export function invalidateAllCache(): void {
  globalCache.clear()
}

/**
 * Pre-populate cache with data (useful for SSR hydration).
 */
export function setCache<T>(cacheKey: string, data: T): void {
  globalCache.set(cacheKey, {
    data,
    timestamp: Date.now(),
  })
}
