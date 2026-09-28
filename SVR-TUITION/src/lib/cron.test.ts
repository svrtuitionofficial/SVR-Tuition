import { describe, expect, it } from 'vitest'
import { acquireCronLock, claimItems, deadlineFor, fetchAllByKey, runPool, withBackoff } from './cron'

describe('runPool', () => {
  it('caps concurrency and isolates item errors', async () => {
    let inFlight = 0
    let peak = 0
    const done: number[] = []
    const errors: number[] = []
    await runPool(
      Array.from({ length: 20 }, (_, i) => i),
      3,
      async (i) => {
        inFlight++
        peak = Math.max(peak, inFlight)
        await new Promise((r) => setTimeout(r, 2))
        inFlight--
        if (i === 5) throw new Error('boom')
        done.push(i)
      },
      { onError: (_, i) => errors.push(i) }
    )
    expect(peak).toBe(3)
    expect(done).toHaveLength(19)
    expect(errors).toEqual([5])
  })

  it('starts nothing new after the deadline', async () => {
    const res = await runPool([1, 2, 3], 2, async () => {}, { deadlineAt: Date.now() - 1 })
    expect(res).toEqual({ started: 0, stoppedByDeadline: true })
  })

  it('computes a deadline 10 s before maxDuration', () => {
    expect(deadlineFor(1000, 60)).toBe(1000 + 50_000)
  })
})

describe('withBackoff', () => {
  it('retries transient errors and gives up on permanent ones', async () => {
    let calls = 0
    const value = await withBackoff(
      async () => {
        calls++
        if (calls < 3) throw Object.assign(new Error('rate limited'), { status: 429 })
        return 'ok'
      },
      { baseMs: 1 }
    )
    expect(value).toBe('ok')
    expect(calls).toBe(3)

    let permanent = 0
    await expect(
      withBackoff(
        async () => {
          permanent++
          throw Object.assign(new Error('bad request'), { status: 400 })
        },
        { baseMs: 1 }
      )
    ).rejects.toThrow('bad request')
    expect(permanent).toBe(1)
  })
})

/** Minimal cron_sent_items stand-in: upsert with ignoreDuplicates returns only newly inserted rows. */
function sentItemsDb(existing: string[] = [], error: { code: string; message: string } | null = null) {
  const rows = new Set(existing)
  return {
    rows,
    from: () => ({
      upsert: (list: Array<{ item_key: string }>) => ({
        select: async () => {
          if (error) return { data: null, error }
          const inserted = list.filter((r) => !rows.has(r.item_key))
          inserted.forEach((r) => rows.add(r.item_key))
          return { data: inserted.map((r) => ({ item_key: r.item_key })), error: null }
        },
      }),
    }),
  }
}

describe('claimItems (idempotency markers)', () => {
  it('claims each key once: a retry or an overlapping run gets nothing', async () => {
    const db = sentItemsDb(['b'])
    expect([...(await claimItems(db, 'job', '2026-09-28', ['a', 'b', 'c']))]).toEqual(['a', 'c'])
    expect([...(await claimItems(db, 'job', '2026-09-28', ['a', 'b', 'c']))]).toEqual([])
  })

  it('fails open (everything claimable) before the migration', async () => {
    const db = sentItemsDb([], { code: 'PGRST205', message: "Could not find the table 'public.cron_sent_items'" })
    expect([...(await claimItems(db, 'job', 'p', ['a', 'b']))]).toEqual(['a', 'b'])
  })
})

describe('acquireCronLock', () => {
  it('refuses a second run while the lock is held', async () => {
    let held = false
    const db = {
      rpc: async (fn: string) => {
        if (fn === 'cron_try_lock') {
          if (held) return { data: false, error: null }
          held = true
          return { data: true, error: null }
        }
        held = false
        return { data: null, error: null }
      },
    }
    const first = await acquireCronLock(db, 'job', 'p', 70)
    expect(first).not.toBeNull()
    expect(await acquireCronLock(db, 'job', 'p', 70)).toBeNull()
    await first!.release({ ok: true })
    expect(await acquireCronLock(db, 'job', 'p', 70)).not.toBeNull()
  })

  it('runs unguarded when the RPC is missing', async () => {
    const db = { rpc: async () => ({ data: null, error: { code: 'PGRST202', message: 'Could not find the function' } }) }
    expect(await acquireCronLock(db, 'job', 'p', 70)).not.toBeNull()
  })
})

describe('fetchAllByKey', () => {
  it('pages past the 1000-row response cap by key', async () => {
    const all = Array.from({ length: 2500 }, (_, i) => ({ id: String(i).padStart(5, '0') }))
    const rows = await fetchAllByKey<{ id: string }>(async (after, size) => {
      const start = after ? all.findIndex((r) => r.id === after) + 1 : 0
      return { data: all.slice(start, start + size), error: null }
    }, 'id')
    expect(rows).toHaveLength(2500)
  })
})
