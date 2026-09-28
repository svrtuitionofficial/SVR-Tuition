/**
 * Shared cron hardening (Vercel Hobby: one run per job per day, maxDuration <= 60 s):
 * time budget, run lock, idempotency claims, bounded pools with backoff and one summary log line per run.
 * The DB pieces live in supabase/migrations/20260930_api_rate_limits.sql and fail OPEN while it is not applied
 * (the job then behaves exactly as before the migration).
 */

type DbError = { code?: string; message?: string } | null
// Service-role client, untyped: these tables are newer than src/types/database.ts.
type Db = any

/** Table / function missing: the migration has not been applied yet. */
export function isMissingDbObject(error: DbError | undefined): boolean {
  if (!error) return false
  return /^(42P01|42883|PGRST202|PGRST205)$/.test(error.code ?? '') || /does not exist|Could not find the (table|function)/i.test(error.message ?? '')
}

/** Stop starting new work this long before maxDuration so the run always ends cleanly. */
export const CRON_RESERVE_MS = 10_000

export function deadlineFor(startedAt: number, maxDurationSeconds: number, reserveMs = CRON_RESERVE_MS): number {
  return startedAt + maxDurationSeconds * 1000 - reserveMs
}

export const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms))

/**
 * Runs [fn] over [items] with at most [concurrency] in flight. No new item starts after [deadlineAt].
 * Each item's error is isolated (reported through onError) and never stops the others.
 * Returns how many items were started (a prefix of [items] when the deadline cut the run short).
 */
export async function runPool<T>(
  items: readonly T[],
  concurrency: number,
  fn: (item: T, index: number) => Promise<void>,
  opts: { deadlineAt?: number; onError?: (error: unknown, item: T) => void } = {}
): Promise<{ started: number; stoppedByDeadline: boolean }> {
  let next = 0
  let stoppedByDeadline = false
  const worker = async () => {
    while (next < items.length) {
      if (opts.deadlineAt !== undefined && Date.now() >= opts.deadlineAt) {
        stoppedByDeadline = true
        return
      }
      const i = next++
      try {
        await fn(items[i], i)
      } catch (error) {
        opts.onError?.(error, items[i])
      }
    }
  }
  await Promise.all(Array.from({ length: Math.max(1, Math.min(concurrency, items.length)) }, worker))
  return { started: next, stoppedByDeadline }
}

/** 429 / 5xx / network-ish failures are worth a retry; anything else is final. */
export function isTransientError(error: unknown): boolean {
  const e = error as { status?: number; statusCode?: number; responseCode?: number; code?: string; message?: string } | null
  const status = e?.status ?? e?.statusCode
  if (status === 429 || (typeof status === 'number' && status >= 500)) return true
  // SMTP 421/450/451/454 = try again later.
  if (e?.responseCode && [421, 450, 451, 454].includes(e.responseCode)) return true
  return /ECONNRESET|ETIMEDOUT|ECONNREFUSED|EAI_AGAIN|socket hang up|fetch failed/i.test(`${e?.code ?? ''} ${e?.message ?? ''}`)
}

/** Retries [fn] on transient errors with exponential backoff + jitter (default 3 retries: ~0.5 s, 1 s, 2 s). */
export async function withBackoff<T>(
  fn: () => Promise<T>,
  opts: { retries?: number; baseMs?: number; isRetryable?: (error: unknown) => boolean; deadlineAt?: number } = {}
): Promise<T> {
  const retries = opts.retries ?? 3
  const base = opts.baseMs ?? 500
  const retryable = opts.isRetryable ?? isTransientError
  for (let attempt = 0; ; attempt++) {
    try {
      return await fn()
    } catch (error) {
      const wait = base * 2 ** attempt + Math.floor(Math.random() * base)
      if (attempt >= retries || !retryable(error) || (opts.deadlineAt !== undefined && Date.now() + wait >= opts.deadlineAt)) throw error
      await sleep(wait)
    }
  }
}

/**
 * Overlap guard: only one live run per (job, period). Returns null when another run holds the lock.
 * Missing migration / DB error = run anyway (the idempotency claims still prevent double sends).
 */
export async function acquireCronLock(
  db: Db,
  job: string,
  period: string,
  ttlSeconds: number
): Promise<{ release: (summary: Record<string, unknown>) => Promise<void> } | null> {
  const noop = { release: async () => {} }
  if (!db?.rpc) return noop
  try {
    const { data, error } = await db.rpc('cron_try_lock', { p_job: job, p_period: period, p_ttl_seconds: ttlSeconds })
    if (error) {
      if (!isMissingDbObject(error)) console.warn(`[cron:${job}] lock unavailable, running unguarded:`, error.message)
      return noop
    }
    if (data !== true) return null
  } catch (error) {
    console.warn(`[cron:${job}] lock failed, running unguarded:`, error instanceof Error ? error.message : error)
    return noop
  }
  return {
    release: async (summary) => {
      try {
        await db.rpc('cron_unlock', { p_job: job, p_period: period, p_summary: summary })
      } catch {
        // The TTL frees it anyway.
      }
    },
  }
}

/**
 * Atomically claims [keys] for (job, period) and returns the ones this caller now owns. A key claimed before
 * (earlier run, Vercel retry, overlapping run) is left out. Missing table = everything is claimable (old behaviour).
 */
export async function claimItems(db: Db, job: string, period: string, keys: readonly string[]): Promise<Set<string>> {
  const all = new Set(keys)
  if (!keys.length || !db?.from) return all
  const claimed = new Set<string>()
  try {
    for (let i = 0; i < keys.length; i += 500) {
      const part = keys.slice(i, i + 500)
      const { data, error } = await db
        .from('cron_sent_items')
        .upsert(part.map((item_key) => ({ job, period, item_key })), { onConflict: 'job,period,item_key', ignoreDuplicates: true })
        .select('item_key')
      if (error) {
        if (!isMissingDbObject(error)) console.warn(`[cron:${job}] claim failed, sending without idempotency:`, error.message)
        return all
      }
      for (const row of (data ?? []) as Array<{ item_key: string }>) claimed.add(row.item_key)
    }
  } catch (error) {
    console.warn(`[cron:${job}] claim failed, sending without idempotency:`, error instanceof Error ? error.message : error)
    return all
  }
  return claimed
}

/** Gives claims back (the send failed before anything was delivered) so the next run retries them. */
export async function releaseItems(db: Db, job: string, period: string, keys: readonly string[]): Promise<void> {
  if (!keys.length || !db?.from) return
  try {
    for (let i = 0; i < keys.length; i += 200) {
      await db.from('cron_sent_items').delete().eq('job', job).eq('period', period).in('item_key', keys.slice(i, i + 200))
    }
  } catch {
    // Best effort.
  }
}

/** One structured line per run: `[cron] {"job":"…","ms":…,…}` (searchable in Vercel logs). */
export function logCronSummary(job: string, startedAt: number, summary: Record<string, unknown>): Record<string, unknown> {
  const line = { job, ms: Date.now() - startedAt, ...summary }
  console.log(`[cron] ${JSON.stringify(line)}`)
  return line
}

/** PostgREST caps a response at 1000 rows: keyset pages by [column] (unique, e.g. id) so nothing is truncated. */
export async function fetchAllByKey<T extends Record<string, unknown>>(
  build: (after: string | null, pageSize: number) => PromiseLike<{ data: T[] | null; error: DbError }>,
  key: keyof T & string,
  pageSize = 1000
): Promise<T[]> {
  const rows: T[] = []
  let after: string | null = null
  for (;;) {
    const { data, error } = await build(after, pageSize)
    if (error) throw new Error(error.message || 'query failed')
    const page = data ?? []
    rows.push(...page)
    if (page.length < pageSize) return rows
    after = String(page[page.length - 1][key])
  }
}
