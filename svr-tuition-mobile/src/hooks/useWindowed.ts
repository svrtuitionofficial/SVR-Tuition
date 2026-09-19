import { useEffect, useState } from 'react'

/**
 * Render a long list in pages inside an existing ScrollView/Card layout (where a FlatList would be nested in a
 * ScrollView and lose virtualization anyway). Caps mounted rows on 2-3 GB phones; resets when the list changes
 * (search / filter), so filtering never leaves the user deep in a stale window.
 * ponytail: paging, not recycling. If a list here routinely passes ~500 rows, move the screen to a single
 * FlatList with the filters as ListHeaderComponent.
 */
export function useWindowed<T>(items: T[], pageSize = 40) {
  const [count, setCount] = useState(pageSize)
  useEffect(() => { setCount(pageSize) }, [items, pageSize])
  return {
    visible: items.length > count ? items.slice(0, count) : items,
    remaining: Math.max(0, items.length - count),
    showMore: () => setCount((c) => c + pageSize),
  }
}
