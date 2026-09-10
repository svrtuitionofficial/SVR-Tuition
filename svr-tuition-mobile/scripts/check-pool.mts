// Self-check for src/lib/pool.ts — run: node scripts/check-pool.ts
import assert from 'node:assert/strict'
import { runPool } from '../src/lib/pool.ts'

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

// 1. Concurrency cap + order preserved + rejection isolated.
{
  let inFlight = 0
  let peak = 0
  const results = await runPool([30, 10, 20, 5, 15], 2, async (ms, i) => {
    inFlight++
    peak = Math.max(peak, inFlight)
    await sleep(ms)
    inFlight--
    if (i === 2) throw new Error('boom')
    return ms * 2
  })
  assert.equal(peak, 2, 'never more than 2 in flight')
  assert.deepEqual(results.map((r) => r.status), ['fulfilled', 'fulfilled', 'rejected', 'fulfilled', 'fulfilled'])
  assert.deepEqual(results.flatMap((r) => (r.status === 'fulfilled' ? [r.value] : [])), [60, 20, 10, 30])
}

// 2. Abort stops picking new items; unpicked slots are rejected, not undefined.
{
  const ctrl = new AbortController()
  const started: number[] = []
  const results = await runPool([1, 2, 3, 4], 1, async (n) => {
    started.push(n)
    if (n === 2) ctrl.abort()
    await sleep(1)
    return n
  }, ctrl.signal)
  assert.deepEqual(started, [1, 2])
  assert.equal(results.filter((r) => r.status === 'fulfilled').length, 2)
  assert.equal(results.length, 4)
  assert.ok(results.every(Boolean))
}

// 3. Empty input and oversized concurrency are fine.
assert.deepEqual(await runPool([], 8, async () => 1), [])
assert.equal((await runPool([1], 8, async (n) => n))[0].status, 'fulfilled')

console.log('pool ok')
