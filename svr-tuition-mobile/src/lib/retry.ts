// Dependency-free so the Node self-check can import it without pulling in react-native.

export class ApiError extends Error {
  status: number
  body: unknown
  constructor(status: number, message: string, body?: unknown) {
    super(message)
    this.status = status
    this.body = body
  }
}

export function isNetworkError(err: unknown): boolean {
  if (err instanceof ApiError) return false
  const msg = err instanceof Error ? err.message : String(err)
  return /network request failed|failed to fetch|timeout|abort/i.test(msg)
}

/** Transient = worth retrying: dropped connection, gateway 5xx, or rate limit. 4xx is a real answer. */
export function isTransientError(err: unknown): boolean {
  return isNetworkError(err) || (err instanceof ApiError && (err.status >= 500 || err.status === 429))
}

/** Retry `fn` on transient failure with jittered exponential backoff (400ms, 800ms by default). */
export async function withRetry<T>(fn: () => Promise<T>, retries = 2, baseMs = 400): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    try {
      return await fn()
    } catch (e) {
      if (!isTransientError(e) || attempt >= retries) throw e
      await new Promise((r) => setTimeout(r, baseMs * 2 ** attempt + Math.random() * 100))
    }
  }
}
