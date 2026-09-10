/**
 * Run `worker` over `items` with at most `concurrency` in flight. Never rejects;
 * each slot is a PromiseSettledResult in input order. Stops picking new items once `signal` aborts.
 */
export async function runPool<T, R>(
  items: T[],
  concurrency: number,
  worker: (item: T, index: number) => Promise<R>,
  signal?: AbortSignal,
): Promise<PromiseSettledResult<R>[]> {
  const results: PromiseSettledResult<R>[] = new Array(items.length)
  let next = 0
  const lane = async () => {
    while (next < items.length && !signal?.aborted) {
      const i = next++
      try {
        results[i] = { status: 'fulfilled', value: await worker(items[i], i) }
      } catch (reason) {
        results[i] = { status: 'rejected', reason }
      }
    }
  }
  await Promise.all(Array.from({ length: Math.max(1, Math.min(concurrency, items.length)) }, lane))
  for (let i = 0; i < items.length; i++) results[i] ??= { status: 'rejected', reason: new Error('Aborted') }
  return results
}
