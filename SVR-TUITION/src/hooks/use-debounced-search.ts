'use client'

import { useState, useEffect, useTransition, useMemo } from 'react'

/**
 * A debounced search hook that reduces synchronous UI work during typing.
 * Uses React transitions for non-blocking list updates.
 * 
 * @param items - The full list of items to filter
 * @param filterFn - A function that takes an item and search term, returns true if item matches
 * @param debounceMs - Debounce delay in milliseconds (default: 300)
 * @returns Object with searchTerm, setSearchTerm, filteredItems, and isPending
 */
export function useDebouncedSearch<T>(
  items: T[],
  filterFn: (item: T, searchTerm: string) => boolean,
  debounceMs = 300
) {
  const [searchTerm, setSearchTerm] = useState('')
  const [debouncedTerm, setDebouncedTerm] = useState('')
  const [isPending, startTransition] = useTransition()

  // Debounce the search term
  useEffect(() => {
    const timer = setTimeout(() => {
      startTransition(() => {
        setDebouncedTerm(searchTerm)
      })
    }, debounceMs)

    return () => clearTimeout(timer)
  }, [searchTerm, debounceMs])

  // Filter items using the debounced term (inside a memoized computation)
  const filteredItems = useMemo(() => {
    if (!debouncedTerm.trim()) {
      return items
    }
    return items.filter((item) => filterFn(item, debouncedTerm))
  }, [items, debouncedTerm, filterFn])

  return {
    searchTerm,
    setSearchTerm,
    filteredItems,
    isPending,
  }
}

/**
 * Simple debounce hook for search values only (without filtering).
 * Useful when you handle filtering separately.
 */
export function useDebouncedValue<T>(value: T, delayMs = 300): T {
  const [debouncedValue, setDebouncedValue] = useState(value)

  useEffect(() => {
    const timer = setTimeout(() => {
      setDebouncedValue(value)
    }, delayMs)

    return () => clearTimeout(timer)
  }, [value, delayMs])

  return debouncedValue
}
