'use client'

import { useEffect, useState } from 'react'

export const LIST_PAGE_SIZE = 30

export interface Windowed<T> {
  visible: T[]
  remaining: number
  pageSize: number
  showMore: () => void
}

/**
 * Render a long list in pages inside an existing card layout (port of the Flutter app's `useWindowed`).
 * Resets to the first page whenever `items` (or `resetKeys`) change, so a search / filter never leaves the
 * window scrolled into rows that no longer exist. `items` should be memoised by the caller.
 */
export function useWindowed<T>(items: T[], pageSize = LIST_PAGE_SIZE, resetKeys?: unknown[]): Windowed<T> {
  const [count, setCount] = useState(pageSize)
  const keys = resetKeys ?? [items]
  useEffect(() => {
    setCount(pageSize)
  }, [...keys, pageSize])
  return {
    visible: items.length > count ? items.slice(0, count) : items,
    remaining: Math.max(0, Math.min(items.length, items.length - count)),
    pageSize,
    showMore: () => setCount((c) => c + pageSize),
  }
}
