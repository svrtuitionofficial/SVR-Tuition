import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import type { NextRequest } from 'next/server'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { isAuthorizedCronRequest } from './cron-auth'

const fakeReq = (headers: Record<string, string> = {}) =>
  ({ headers: new Headers(headers) }) as unknown as NextRequest

describe('isAuthorizedCronRequest', () => {
  const saved = { ...process.env }

  beforeEach(() => {
    process.env = { ...saved, NODE_ENV: 'production', CRON_SECRET: 'super-secret-value' }
    delete process.env.APP_ENV
    delete process.env.NEXT_PUBLIC_APP_ENV
    delete process.env.VERCEL_ENV
    delete process.env.STAGING_DISABLE_CRONS
  })

  afterEach(() => {
    process.env = { ...saved }
  })

  it('rejects missing or wrong secrets in production', () => {
    expect(isAuthorizedCronRequest(fakeReq())).toBe(false)
    expect(isAuthorizedCronRequest(fakeReq({ authorization: 'Bearer wrong' }))).toBe(false)
    expect(isAuthorizedCronRequest(fakeReq({ 'x-cron-secret': 'wrong' }))).toBe(false)
  })

  it('accepts Bearer token and x-cron-secret matching CRON_SECRET', () => {
    expect(isAuthorizedCronRequest(fakeReq({ authorization: 'Bearer super-secret-value' }))).toBe(true)
    expect(isAuthorizedCronRequest(fakeReq({ 'x-cron-secret': 'super-secret-value' }))).toBe(true)
  })

  it('fails closed in production when CRON_SECRET is unset', () => {
    delete process.env.CRON_SECRET
    expect(isAuthorizedCronRequest(fakeReq())).toBe(false)
  })

  it('blocks all cron execution on staging when STAGING_DISABLE_CRONS=true', () => {
    process.env.APP_ENV = 'staging'
    process.env.STAGING_DISABLE_CRONS = 'true'
    expect(isAuthorizedCronRequest(fakeReq({ authorization: 'Bearer super-secret-value' }))).toBe(false)
  })
})

describe('vercel.json & vercel.staging.json cron integrity', () => {
  it('ensures every scheduled cron route exists on disk and staging registers zero crons', () => {
    const prod = JSON.parse(readFileSync('vercel.json', 'utf8')) as { crons: Array<{ path: string; schedule: string }>; regions?: string[] }
    const staging = JSON.parse(readFileSync('vercel.staging.json', 'utf8')) as { crons: unknown[]; regions?: string[] }

    expect(prod.regions).toEqual(['bom1'])
    expect(staging.regions).toEqual(['bom1'])
    expect(staging.crons).toEqual([])
    expect(prod.crons.length).toBe(8)

    for (const cron of prod.crons) {
      const routeFile = path.join('src', 'app', cron.path.replace(/^\//, ''), 'route.ts')
      expect(existsSync(routeFile), `Missing route handler for ${cron.path}`).toBe(true)
    }
  })
})
