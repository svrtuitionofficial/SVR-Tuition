import { afterEach, expect, test, vi } from 'vitest'
import { getCachedDevicePerformance, initDevicePerformanceObserver } from './device-performance'

function setup(cores: number, memory?: number) {
  const motion = Object.assign(new EventTarget(), { matches: false })
  const win = Object.assign(new EventTarget(), { matchMedia: () => motion })
  const doc = Object.assign(new EventTarget(), {
    hidden: false,
    documentElement: { setAttribute: vi.fn(), removeAttribute: vi.fn() },
  })
  const connection = Object.assign(new EventTarget(), { saveData: false })
  const nav = { hardwareConcurrency: cores, deviceMemory: memory, connection }
  const frames: FrameRequestCallback[] = []
  vi.stubGlobal('navigator', nav)
  vi.stubGlobal('window', win)
  vi.stubGlobal('document', doc)
  vi.stubGlobal('requestAnimationFrame', (cb: FrameRequestCallback) => frames.push(cb))
  vi.stubGlobal('cancelAnimationFrame', () => { frames.length = 0 })
  return { motion, doc, win, nav, frames }
}

afterEach(() => vi.unstubAllGlobals())

test('idle and hidden pages stop sampling and slow frames publish a new snapshot', () => {
  const { win, doc, frames, nav } = setup(8, 8)
  const dispose = initDevicePerformanceObserver()
  const initial = getCachedDevicePerformance()
  expect(frames).toHaveLength(0)
  win.dispatchEvent(new Event('wheel'))
  expect(frames).toHaveLength(1)
  doc.hidden = true
  doc.dispatchEvent(new Event('visibilitychange'))
  expect(frames).toHaveLength(0)
  doc.hidden = false
  win.dispatchEvent(new Event('pointerdown'))
  for (let t = 0; t <= 1500; t += 100) frames.shift()!(t)
  expect(initial.tier).toBe('ultra')
  expect(getCachedDevicePerformance().tier).toBe('lite')
  expect(frames).toHaveLength(0)
  dispose()
  nav.connection.dispatchEvent(new Event('change'))
  expect(getCachedDevicePerformance().tier).toBe('lite')
})

test('unknown RAM uses balanced defaults and reduced motion disables sampling', () => {
  const { win, motion, frames } = setup(8)
  const dispose = initDevicePerformanceObserver()
  expect(getCachedDevicePerformance().tier).toBe('balanced')
  motion.matches = true
  motion.dispatchEvent(new Event('change'))
  win.dispatchEvent(new Event('keydown'))
  expect(getCachedDevicePerformance().tier).toBe('lite')
  expect(frames).toHaveLength(0)
  dispose()
})

test('a late battery result cannot attach listeners after unmount', async () => {
  const { nav } = setup(8, 8)
  const battery = { level: 0, charging: false, addEventListener: vi.fn() }
  Object.assign(nav, { getBattery: async () => battery })
  initDevicePerformanceObserver()()
  await Promise.resolve()
  expect(battery.addEventListener).not.toHaveBeenCalled()
})
