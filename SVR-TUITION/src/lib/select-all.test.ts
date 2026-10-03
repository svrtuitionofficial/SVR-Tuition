import { describe, expect, it } from 'vitest'
import { idChunks, selectAll } from './select-all'

describe('selectAll', () => {
  it('pages until a short page and preserves order', async () => {
    const total = 2300
    const calls: [number, number][] = []
    const rows = await selectAll<number>(async (from, to) => {
      calls.push([from, to])
      const data: number[] = []
      for (let i = from; i <= Math.min(to, total - 1); i++) data.push(i)
      return { data, error: null }
    })
    expect(rows).toHaveLength(total)
    expect(rows[0]).toBe(0)
    expect(rows[total - 1]).toBe(total - 1)
    expect(calls).toEqual([
      [0, 999],
      [1000, 1999],
      [2000, 2999],
    ])
  })

  it('is one round trip under 1000 rows', async () => {
    let calls = 0
    const rows = await selectAll<number>(async () => {
      calls++
      return { data: [1, 2, 3], error: null }
    })
    expect(rows).toEqual([1, 2, 3])
    expect(calls).toBe(1)
  })

  it('throws the page error', async () => {
    await expect(selectAll(async () => ({ data: null, error: new Error('boom') }))).rejects.toThrow('boom')
  })
})

describe('idChunks', () => {
  it('splits at 200 by default', () => {
    const ids = Array.from({ length: 450 }, (_, i) => `id${i}`)
    const chunks = idChunks(ids)
    expect(chunks.map((c) => c.length)).toEqual([200, 200, 50])
    expect(idChunks([])).toEqual([])
    expect(idChunks([1, 2, 3], 2)).toEqual([[1, 2], [3]])
  })
})
