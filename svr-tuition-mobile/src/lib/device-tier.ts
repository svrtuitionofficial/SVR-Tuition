import { Platform } from 'react-native'
import * as Device from 'expo-device'

/**
 * Capability bucket from RAM (primary) and Expo's year-class (fallback). One source of truth for
 * every "how much can this phone take" decision: animation budget, list windowing, download
 * parallelism, image cache policy. Unknown (emulators, web) → 'mid'.
 *
 *   low  : < 3 GB or pre-2017 — Android Go / ₹5k phones, iPhone 6/6s/7, SE (1st gen)
 *   mid  : 3–6 GB or 2017–2019 — most Indian mid-range Androids, iPhone 8/X/XR/11
 *   high : ≥ 6 GB or 2020+   — flagships, iPhone 12 and newer, Pro/Pro Max
 */
export type DeviceTier = 'high' | 'mid' | 'low'

const GB = 1024 ** 3
const mem = Device.totalMemory ?? 0
const year = Device.deviceYearClass ?? 0

export const deviceTier: DeviceTier =
  !mem && !year ? 'mid'
  : mem >= 6 * GB || year >= 2020 ? 'high'
  : mem >= 3 * GB || year >= 2017 ? 'mid'
  : 'low'

export const isLowEnd = deviceTier === 'low'

/** Parallel file downloads per batch. */
export const downloadConcurrency = { high: 6, mid: 4, low: 2 }[deviceTier]

/** Multiplier for animation durations and stagger delays. */
export const motionScale = { high: 1, mid: 0.8, low: 0.55 }[deviceTier]

/** Children beyond this index mount without an entrance animation (each Reveal is a native animated node). */
export const staggerLimit = { high: 24, mid: 12, low: 5 }[deviceTier]

/** Page size for useWindowed / "show more" lists. */
export const listPageSize = { high: 60, mid: 40, low: 20 }[deviceTier]

/**
 * FlatList/SectionList tuning. Spread onto any virtualized list: `<FlatList {...listPerf} …/>`.
 * Low tier renders fewer rows per batch and clips off-screen subviews (Android frees the views).
 */
export const listPerf = {
  high: { initialNumToRender: 12, maxToRenderPerBatch: 10, windowSize: 7, updateCellsBatchingPeriod: 50 },
  mid: { initialNumToRender: 10, maxToRenderPerBatch: 6, windowSize: 5, updateCellsBatchingPeriod: 50 },
  low: { initialNumToRender: 6, maxToRenderPerBatch: 4, windowSize: 3, updateCellsBatchingPeriod: 100, removeClippedSubviews: Platform.OS === 'android' },
}[deviceTier] as {
  initialNumToRender: number
  maxToRenderPerBatch: number
  windowSize: number
  updateCellsBatchingPeriod: number
  removeClippedSubviews?: boolean
}

/**
 * expo-image defaults. Low tier skips the in-memory bitmap cache (disk only) so a 100-avatar list
 * does not hold decoded bitmaps in a 1-2 GB heap; higher tiers keep memory-disk for instant repaint.
 */
export const imagePerf = {
  cachePolicy: (isLowEnd ? 'disk' : 'memory-disk') as 'disk' | 'memory-disk',
  allowDownscaling: true,
  transition: isLowEnd ? 0 : 150,
}
