import * as Device from 'expo-device'

/**
 * Rough capability bucket from RAM (primary) and Expo's year-class (fallback).
 * Drives download parallelism and animation budget. Unknown (emulators) → 'mid'.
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

/** Parallel file downloads per batch. */
export const downloadConcurrency = { high: 6, mid: 4, low: 2 }[deviceTier]

/** Multiplier for animation durations and stagger delays. */
export const motionScale = { high: 1, mid: 0.8, low: 0.55 }[deviceTier]
