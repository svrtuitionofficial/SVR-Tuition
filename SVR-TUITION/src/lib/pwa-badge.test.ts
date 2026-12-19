import { describe, expect, it, vi } from 'vitest'
import { syncAppBadge } from './pwa-badge'

describe('syncAppBadge', () => {
  it('sets a positive integer badge count', async () => {
    const setAppBadge = vi.fn().mockResolvedValue(undefined)
    const clearAppBadge = vi.fn().mockResolvedValue(undefined)
    await syncAppBadge(4.8, { setAppBadge, clearAppBadge })
    expect(setAppBadge).toHaveBeenCalledWith(4)
    expect(clearAppBadge).not.toHaveBeenCalled()
  })

  it('clears the badge when count is zero or negative', async () => {
    const setAppBadge = vi.fn().mockResolvedValue(undefined)
    const clearAppBadge = vi.fn().mockResolvedValue(undefined)
    await syncAppBadge(0, { setAppBadge, clearAppBadge })
    await syncAppBadge(-2, { setAppBadge, clearAppBadge })
    expect(clearAppBadge).toHaveBeenCalledTimes(2)
    expect(setAppBadge).not.toHaveBeenCalled()
  })

  it('no-ops safely when unsupported or throwing', async () => {
    await expect(syncAppBadge(3, null)).resolves.toBeUndefined()
    await expect(
      syncAppBadge(3, { setAppBadge: vi.fn().mockRejectedValue(new Error('denied')) })
    ).resolves.toBeUndefined()
  })
})
