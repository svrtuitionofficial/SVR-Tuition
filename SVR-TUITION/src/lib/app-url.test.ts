import { afterEach, describe, expect, it, vi } from 'vitest'
import { publicAppUrl } from './app-url'

describe('publicAppUrl', () => {
  afterEach(() => vi.unstubAllEnvs())

  it('never hands out localhost in production', () => {
    vi.stubEnv('NODE_ENV', 'production')
    vi.stubEnv('NEXT_PUBLIC_APP_URL', 'http://localhost:3000')
    vi.stubEnv('VERCEL_PROJECT_PRODUCTION_URL', 'svr-tuition.vercel.app')
    expect(publicAppUrl('http://localhost:3000')).toBe('https://svr-tuition.vercel.app')
    vi.stubEnv('VERCEL_PROJECT_PRODUCTION_URL', '')
    expect(publicAppUrl('https://preview.example.com')).toBe('https://preview.example.com')
    expect(publicAppUrl('http://127.0.0.1:3000')).toBe('https://svr-tuition.vercel.app')
  })

  it('uses a real configured URL and trims the trailing slash', () => {
    vi.stubEnv('NODE_ENV', 'production')
    vi.stubEnv('NEXT_PUBLIC_APP_URL', 'https://app.svrtuition.in/')
    expect(publicAppUrl('http://localhost:3000')).toBe('https://app.svrtuition.in')
  })

  it('allows localhost while developing', () => {
    vi.stubEnv('NODE_ENV', 'development')
    vi.stubEnv('NEXT_PUBLIC_APP_URL', 'http://localhost:3000')
    expect(publicAppUrl()).toBe('http://localhost:3000')
  })
})
