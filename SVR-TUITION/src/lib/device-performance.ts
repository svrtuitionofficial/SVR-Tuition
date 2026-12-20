'use client'

export type PerfTier = 'ultra' | 'high' | 'balanced' | 'lite'

export interface DevicePerformanceState {
  tier: PerfTier
  cores: number
  memoryGb: number
  isLowPower: boolean
  isSaveData: boolean
  prefersReducedMotion: boolean
  batteryLevel: number | null
}

const DEFAULT_STATE: DevicePerformanceState = {
  tier: 'balanced',
  cores: 8,
  memoryGb: 8,
  isLowPower: false,
  isSaveData: false,
  prefersReducedMotion: false,
  batteryLevel: null,
}

let cachedState: DevicePerformanceState = DEFAULT_STATE
const listeners = new Set<(state: DevicePerformanceState) => void>()

function notifyListeners() {
  listeners.forEach((listener) => listener(cachedState))
}

/**
 * Calculates device performance tier based on CPU cores, RAM, battery, network, and user preferences.
 * Fully optimized for 6GB and 6GB+ RAM phones with 120Hz/90Hz displays.
 */
export function calculateDevicePerfTier(): DevicePerformanceState {
  if (typeof window === 'undefined') return DEFAULT_STATE

  const nav = navigator as any
  const cores = Number(nav.hardwareConcurrency || 4)
  const memoryGb = Number(nav.deviceMemory || 4)
  const isSaveData = Boolean(nav.connection?.saveData)
  const isSlowNetwork = nav.connection?.effectiveType === '2g' || nav.connection?.effectiveType === 'slow-2g'
  const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches

  let isLowPower = false
  let batteryLevel: number | null = null

  if (cachedState.isLowPower) {
    isLowPower = true
  }
  if (cachedState.batteryLevel !== null) {
    batteryLevel = cachedState.batteryLevel
  }

  let tier: PerfTier = 'high'

  // Condition 1: Lite / Low-Power Tier
  if (
    prefersReducedMotion ||
    isLowPower ||
    isSaveData ||
    isSlowNetwork ||
    memoryGb <= 2 ||
    cores <= 2
  ) {
    tier = 'lite'
  }
  // Condition 2: Balanced Tier (Entry/Mid-range phones 3-4GB RAM)
  else if (cores <= 4 || memoryGb <= 4) {
    tier = 'balanced'
  }
  // Condition 3: Ultra Tier (Flagship 6GB RAM, 8GB+ RAM, 6+ CPU Cores, 120Hz Displays)
  else if (memoryGb >= 6 && cores >= 6) {
    tier = 'ultra'
  }
  // Condition 4: High Tier (Standard 4GB-6GB modern devices)
  else {
    tier = 'high'
  }

  const newState: DevicePerformanceState = {
    tier,
    cores,
    memoryGb,
    isLowPower,
    isSaveData,
    prefersReducedMotion,
    batteryLevel,
  }

  cachedState = newState

  // Apply to DOM so CSS rules activate with zero runtime overhead
  if (document?.documentElement) {
    document.documentElement.setAttribute('data-perf-tier', tier)
    if (isLowPower) {
      document.documentElement.setAttribute('data-battery-saver', 'true')
    } else {
      document.documentElement.removeAttribute('data-battery-saver')
    }
  }

  return newState
}

/**
 * Initialize dynamic listeners for battery, memory, connection, and motion preference changes.
 */
export function initDevicePerformanceObserver(): () => void {
  if (typeof window === 'undefined') return () => {}

  // Initial calculation
  calculateDevicePerfTier()

  // 1. Reduced Motion Preference Listener
  const motionQuery = window.matchMedia('(prefers-reduced-motion: reduce)')
  const onMotionChange = () => {
    calculateDevicePerfTier()
    notifyListeners()
  }
  motionQuery.addEventListener?.('change', onMotionChange)

  // 2. Battery API Listener (Low power detection)
  const nav = navigator as any
  let disposed = false
  let batteryCleanup = () => {}

  if (typeof nav.getBattery === 'function') {
    nav.getBattery().then((battery: any) => {
      if (disposed) return
      const updateBattery = () => {
        const isCharging = battery.charging
        const level = Number(battery.level ?? 1)
        const isLow = level <= 0.2 && !isCharging

        cachedState = {
          ...cachedState,
          batteryLevel: level,
          isLowPower: isLow,
        }
        calculateDevicePerfTier()
        notifyListeners()
      }

      updateBattery()
      battery.addEventListener('levelchange', updateBattery)
      battery.addEventListener('chargingchange', updateBattery)

      batteryCleanup = () => {
        battery.removeEventListener('levelchange', updateBattery)
        battery.removeEventListener('chargingchange', updateBattery)
      }
    }).catch(() => {
      // Ignore battery API restriction
    })
  }

  const connection = nav.connection
  connection?.addEventListener?.('change', onMotionChange)

  // Sample short interaction windows. Idle pages and hidden tabs need no frame loop.
  let frame: number | null = null
  let start = 0
  let count = 0
  let nextSample = 0
  const stop = () => {
    if (frame !== null) cancelAnimationFrame(frame)
    frame = null
    count = 0
  }
  const sample = (now: number) => {
    if (count === 0) start = now
    if (now - start < 1500) {
      count++
      frame = requestAnimationFrame(sample)
      return
    }
    const fps = count * 1000 / (now - start)
    frame = null
    count = 0
    nextSample = now + 4000
    const current = cachedState.tier
    const tier = fps < 20 ? 'lite'
      : fps < 28 && current !== 'lite' ? 'balanced'
      : fps < 38 && current === 'ultra' ? 'high' : current
    if (tier !== current) {
      cachedState = { ...cachedState, tier }
      document.documentElement.setAttribute('data-perf-tier', tier)
      notifyListeners()
    }
  }
  const onInteraction = () => {
    if (frame !== null || document.hidden || cachedState.tier === 'lite' || performance.now() < nextSample) return
    frame = requestAnimationFrame(sample)
  }
  const events = ['pointerdown', 'keydown', 'wheel'] as const
  for (const event of events) window.addEventListener(event, onInteraction, { passive: true })
  document.addEventListener('visibilitychange', stop)

  return () => {
    disposed = true
    motionQuery.removeEventListener?.('change', onMotionChange)
    connection?.removeEventListener?.('change', onMotionChange)
    document.removeEventListener('visibilitychange', stop)
    for (const event of events) window.removeEventListener(event, onInteraction)
    stop()
    batteryCleanup()
  }
}

export function subscribeToDevicePerformance(listener: (state: DevicePerformanceState) => void) {
  listeners.add(listener)
  listener(cachedState)
  return () => {
    listeners.delete(listener)
  }
}

export function getCachedDevicePerformance(): DevicePerformanceState {
  return cachedState
}
