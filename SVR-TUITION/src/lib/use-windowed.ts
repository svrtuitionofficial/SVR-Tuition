'use client'

import { useEffect, useState } from 'react'

/** Rows mounted per page before a "Show more" tap (Flutter: `PerfBudget.listPageSize`, web budget ~30 rows). */
export const LIST_PAGE_SIZE = 30

export interface Windowed<T> {
  visible: T[]
  remaining: number
  pageSize: number
  showMore: () => void
}

/**
 * Render a long list in pages inside an existing scroll/card layout; resets when `items` changes
 * (search / filter). `items` must be referentially stable between renders (useMemo) or the window resets
 * every render. Port of the Flutter app's `useWindowed` hook.
 */
export function useWindowed<T>(items: T[], pageSize: number = LIST_PAGE_SIZE): Windowed<T> {
  const [count, setCount] = useState(pageSize)
  useEffect(() => {
    setCount(pageSize)
  }, [items, pageSize])
  return {
    visible: items.length > count ? items.slice(0, count) : items,
    remaining: Math.min(Math.max(items.length - count, 0), items.length),
    pageSize,
    showMore: () => setCount((c) => c + pageSize),
  }
}
