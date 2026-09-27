// node --experimental-strip-types scripts/api-retry.check.ts
import assert from 'node:assert/strict'
import { ApiError, isTransientError, withRetry } from '../src/lib/retry.ts'

assert.equal(isTransientError(new TypeError('Network request failed')), true)
assert.equal(isTransientError(new ApiError(503, 'gateway')), true)
assert.equal(isTransientError(new ApiError(429, 'slow down')), true)
assert.equal(isTransientError(new ApiError(404, 'nope')), false)
assert.equal(isTransientError(new ApiError(401, 'auth')), false)

let calls = 0
const flaky = async () => { if (++calls < 3) throw new ApiError(502, 'bad gateway'); return 'ok' }
assert.equal(await withRetry(flaky, 2, 1), 'ok')
assert.equal(calls, 3, 'two retries then success')

calls = 0
await assert.rejects(withRetry(async () => { calls++; throw new ApiError(400, 'bad request') }, 2, 1), /bad request/)
assert.equal(calls, 1, '4xx is final: no retry')

calls = 0
await assert.rejects(withRetry(async () => { calls++; throw new TypeError('Network request failed') }, 2, 1), /Network/)
assert.equal(calls, 3, 'gives up after retries exhausted')

console.log('api-retry: all checks passed')
