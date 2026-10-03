import { describe, expect, it } from 'vitest'
import { runPool } from './pool'

describe('runPool', () => {
  it('keeps input order and settles failures without throwing', async () => {
    const r = await runPool([1, 2, 3, 4, 5], 2, async (n) => {
      if (n === 3) throw new Error('nope')
      return n * 2
    })
    expect(r.map((s) => s.status)).toEqual(['fulfilled', 'fulfilled', 'rejected', 'fulfilled', 'fulfilled'])
    expect((r[1] as PromiseFulfilledResult<number>).value).toBe(4)
  })

  it('never runs more than `concurrency` workers at once', async () => {
    let active = 0
    let peak = 0
    await runPool(Array.from({ length: 10 }, (_, i) => i), 3, async () => {
      active++
      peak = Math.max(peak, active)
      await new Promise((r) => setTimeout(r, 2))
      active--
    })
    expect(peak).toBeLessThanOrEqual(3)
    expect(peak).toBeGreaterThan(1)
  })

  it('handles an empty list', async () => {
    expect(await runPool([], 4, async () => 1)).toEqual([])
  })
})
