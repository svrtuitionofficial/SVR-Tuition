import { useEffect, useState } from 'react'
import { listPageSize } from '../lib/device-tier'

/**
 * Render a long list in pages inside an existing ScrollView/Card layout (where a FlatList would be nested in a
 * ScrollView and lose virtualization anyway). Caps mounted rows on 2-3 GB phones; resets when the list changes
 * (search / filter), so filtering never leaves the user deep in a stale window.
 * `items` must be referentially stable between renders (useMemo/useState) or the window resets every render.
 * Page size follows the device tier (20 / 40 / 60) unless given.
 * ponytail: paging, not recycling. If a list here routinely passes ~500 rows, move the screen to a single
 * FlatList with the filters as ListHeaderComponent.
 */
export function useWindowed<T>(items: T[], pageSize = listPageSize) {
  const [count, setCount] = useState(pageSize)
  useEffect(() => { setCount(pageSize) }, [items, pageSize])
  return {
    visible: items.length > count ? items.slice(0, count) : items,
    remaining: Math.max(0, items.length - count),
    pageSize,
    showMore: () => setCount((c) => c + pageSize),
  }
}
