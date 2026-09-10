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
  tier: 'ultra',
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
  const cores = Number(nav.hardwareConcurrency || 6)
  const memoryGb = Number(nav.deviceMemory || 6)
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
  let batteryCleanup = () => {}

  if (typeof nav.getBattery === 'function') {
    nav.getBattery().then((battery: any) => {
      const updateBattery = () => {
        const isCharging = battery.charging
        const level = Number(battery.level || 1)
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

  // 3. Network SaveData Listener
  if (nav.connection) {
    const onConnectionChange = () => {
      calculateDevicePerfTier()
      notifyListeners()
    }
    nav.connection.addEventListener?.('change', onConnectionChange)
  }

  // 4. Frame Drop Monitor for 60Hz/120Hz Displays
  let frameCount = 0
  let lastTime = performance.now()
  let dropDetectionId: number | null = null

  const monitorFrames = (now: number) => {
    frameCount++
    if (now - lastTime >= 1500) {
      const fps = (frameCount * 1000) / (now - lastTime)
      frameCount = 0
      lastTime = now

      // Dynamic graceful degradation if device heats up or thermal throttles
      if (fps < 38 && cachedState.tier === 'ultra') {
        cachedState.tier = 'high'
        if (document?.documentElement) {
          document.documentElement.setAttribute('data-perf-tier', 'high')
        }
        notifyListeners()
      } else if (fps < 28 && cachedState.tier === 'high') {
        cachedState.tier = 'balanced'
        if (document?.documentElement) {
          document.documentElement.setAttribute('data-perf-tier', 'balanced')
        }
        notifyListeners()
      } else if (fps < 20 && cachedState.tier === 'balanced') {
        cachedState.tier = 'lite'
        if (document?.documentElement) {
          document.documentElement.setAttribute('data-perf-tier', 'lite')
        }
        notifyListeners()
      }
    }
    dropDetectionId = requestAnimationFrame(monitorFrames)
  }

  dropDetectionId = requestAnimationFrame(monitorFrames)

  return () => {
    motionQuery.removeEventListener?.('change', onMotionChange)
    batteryCleanup()
    if (dropDetectionId) cancelAnimationFrame(dropDetectionId)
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
