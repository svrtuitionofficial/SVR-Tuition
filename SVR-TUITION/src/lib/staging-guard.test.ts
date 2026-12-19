import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'

const sendMailSpy = vi.fn()
vi.mock('nodemailer', () => ({
  default: { createTransport: () => ({ sendMail: sendMailSpy }) },
}))

import {
  assertStagingServerConfig,
  getAppEnvironment,
  isStaging,
  isStagingAiEnabled,
  isStagingEmailBlocked,
  isStagingGoogleSyncEnabled,
  isStagingPushBlocked,
  isStagingWhatsAppBlocked,
  PRODUCTION_IDENTIFIERS,
  requireValidStagingServerConfig,
  StagingConfigurationError,
  validateStagingClientConfig,
} from './staging-guard'
import { publicAppUrl } from './app-url'
import { isAuthorizedCronRequest } from './cron-auth'
import { aiProviders } from './ai-providers'
import { getConfiguredDriveRootFolderId, getConfiguredSpreadsheetId } from './google-config'
import { getGoogleAuth, isDriveConfigured, isGoogleConfigured } from './google-auth'
import { isPaymentReminderMailerConfigured, sendNoticeEmail, sendPaymentReminderEmail } from './gmail-reminders'
import { isReportCardMailerConfigured, sendReportCardEmail } from './report-card/send'
import { whatsAppLink } from './report-card/shared'
import { openWhatsApp, whatsAppUrl } from './whatsapp'
import { sendPushBatch } from './send-push'
import { GET as getAssetLinks } from '@/app/.well-known/assetlinks.json/route'
import {
  ALLOWED_REPOSITORY,
  STAGING_CI_WORKFLOW_PATH,
  validateEnvironmentProtection,
  validatePromotionInputs,
  validateStagingCiRuns,
  validateVercelProductionEnv,
} from '../../scripts/check-promotion-readiness.mjs'
import {
  buildIsolatedBuildEnv,
  buildVercelStagingArgs,
  ensureSafeProjectBinding,
  validateStagingTarget,
} from '../../scripts/deploy-staging-vercel.mjs'

function validStagingEnv(): Record<string, string> {
  return {
    APP_ENV: 'staging',
    NEXT_PUBLIC_APP_ENV: 'staging',
    NEXT_PUBLIC_SUPABASE_URL: 'https://staging-project-ref.supabase.co',
    NEXT_PUBLIC_SUPABASE_ANON_KEY: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.staging-anon-key',
    SUPABASE_SERVICE_ROLE_KEY: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.staging-service-key',
    NEXT_PUBLIC_APP_URL: 'https://svr-tuition-staging.vercel.app',
    CRON_SECRET: 'staging-cron-secret-123456',
    FILE_ACCESS_SECRET: 'staging-file-secret-123456',
  }
}

function stubStagingEnv(overrides: Record<string, string> = {}) {
  const merged = { ...validStagingEnv(), ...overrides }
  for (const [k, v] of Object.entries(merged)) {
    vi.stubEnv(k, v)
  }
}

describe('staging-guard', () => {
  beforeEach(() => {
    sendMailSpy.mockReset()
  })

  afterEach(() => {
    vi.unstubAllEnvs()
    vi.restoreAllMocks()
  })

  it('detects staging explicitly and via Vercel preview', () => {
    expect(getAppEnvironment({ APP_ENV: 'staging', NODE_ENV: 'production' })).toBe('staging')
    expect(getAppEnvironment({ NEXT_PUBLIC_APP_ENV: 'staging', NODE_ENV: 'development' })).toBe('staging')
    expect(getAppEnvironment({ VERCEL_ENV: 'preview', NODE_ENV: 'production' })).toBe('staging')
    expect(getAppEnvironment({ NODE_ENV: 'test' })).toBe('test')
    expect(isStaging({ VERCEL_ENV: 'preview' })).toBe(true)
    expect(isStaging({ APP_ENV: 'production', VERCEL_ENV: 'preview' })).toBe(false)
  })

  it('fails closed when required staging settings are missing or placeholders', () => {
    const res = assertStagingServerConfig({
      APP_ENV: 'staging',
      NEXT_PUBLIC_SUPABASE_URL: 'https://YOUR-STAGING-PROJECT-REF.supabase.co',
      NEXT_PUBLIC_SUPABASE_ANON_KEY: 'your_anon_key_here',
      SUPABASE_SERVICE_ROLE_KEY: '',
      NEXT_PUBLIC_APP_URL: '',
      CRON_SECRET: 'short',
      FILE_ACCESS_SECRET: '',
    })

    expect(res.ok).toBe(false)
    expect(res.errors.length).toBeGreaterThanOrEqual(5)
    expect(() => requireValidStagingServerConfig({ APP_ENV: 'staging' })).toThrow(StagingConfigurationError)
  })

  it('rejects production Supabase, production app URL, and production Google resource IDs in staging', () => {
    const env = validStagingEnv()
    env.NEXT_PUBLIC_SUPABASE_URL = `https://${PRODUCTION_IDENTIFIERS.supabaseRefs[0]}.supabase.co`
    env.NEXT_PUBLIC_APP_URL = `https://${PRODUCTION_IDENTIFIERS.appHosts[0]}`
    env.GOOGLE_SHEETS_SPREADSHEET_ID = PRODUCTION_IDENTIFIERS.googleResourceIds[0]

    const res = assertStagingServerConfig(env)
    expect(res.ok).toBe(false)
    expect(res.errors.some((e) => e.includes('production Supabase'))).toBe(true)
    expect(res.errors.some((e) => e.includes('svr-tuition.vercel.app'))).toBe(true)
    expect(res.errors.some((e) => e.includes('GOOGLE_SHEETS_SPREADSHEET_ID'))).toBe(true)
  })

  it('allows loopback staging only when STAGING_ALLOW_LOCAL_ORIGIN=true', () => {
    const base = {
      ...validStagingEnv(),
      NEXT_PUBLIC_SUPABASE_URL: 'http://127.0.0.1:54321',
      NEXT_PUBLIC_APP_URL: 'http://localhost:3000',
    }
    expect(assertStagingServerConfig(base).ok).toBe(false)
    expect(assertStagingServerConfig({ ...base, STAGING_ALLOW_LOCAL_ORIGIN: 'true' }).ok).toBe(true)
    expect(validateStagingClientConfig(validStagingEnv()).ok).toBe(true)
  })

  it('never falls back to production URL in publicAppUrl during staging', () => {
    vi.stubEnv('APP_ENV', 'staging')
    vi.stubEnv('NEXT_PUBLIC_APP_URL', '')
    vi.stubEnv('VERCEL_URL', '')
    vi.stubEnv('VERCEL_PROJECT_PRODUCTION_URL', 'svr-tuition.vercel.app')

    expect(() => publicAppUrl('https://svr-tuition.vercel.app')).toThrow(StagingConfigurationError)

    vi.stubEnv('VERCEL_URL', 'svr-tuition-git-staging.vercel.app')
    expect(publicAppUrl()).toBe('https://svr-tuition-git-staging.vercel.app')
  })

  it('fails closed on cron auth in staging even when NODE_ENV is not production', () => {
    stubStagingEnv({ NODE_ENV: 'development', CRON_SECRET: '' })
    const req = new NextRequest('https://svr-tuition-staging.vercel.app/api/cron/daily-reminders')
    expect(isAuthorizedCronRequest(req)).toBe(false)

    stubStagingEnv({ NODE_ENV: 'development' })
    const authedReq = new NextRequest('https://svr-tuition-staging.vercel.app/api/cron/daily-reminders', {
      headers: { authorization: `Bearer ${validStagingEnv().CRON_SECRET}` },
    })
    expect(isAuthorizedCronRequest(authedReq)).toBe(true)
  })

  it('blocks Google Drive/Sheets defaults and outbound calls in staging unless opted in with isolated IDs', () => {
    stubStagingEnv({
      GOOGLE_SERVICE_ACCOUNT_EMAIL: 'staging-sa@example.iam.gserviceaccount.com',
      GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY: '-----BEGIN PRIVATE KEY-----\nfake\n-----END PRIVATE KEY-----',
    })

    expect(getConfiguredSpreadsheetId()).toBe('')
    expect(getConfiguredDriveRootFolderId()).toBe('')
    expect(isGoogleConfigured()).toBe(false)
    expect(isDriveConfigured()).toBe(false)
    expect(() => getGoogleAuth(['https://www.googleapis.com/auth/spreadsheets'])).toThrow(StagingConfigurationError)

    vi.stubEnv('STAGING_ALLOW_GOOGLE_SYNC', 'true')
    vi.stubEnv('GOOGLE_SHEETS_SPREADSHEET_ID', 'staging-sheet-id-123')
    expect(isGoogleConfigured()).toBe(true)
    expect(getConfiguredSpreadsheetId()).toBe('staging-sheet-id-123')

    vi.stubEnv('GOOGLE_SHEETS_SPREADSHEET_ID', PRODUCTION_IDENTIFIERS.googleResourceIds[0])
    expect(isStagingGoogleSyncEnabled()).toBe(false)
    expect(() => getConfiguredSpreadsheetId()).toThrow(StagingConfigurationError)
  })

  it('sandboxes outbound Gmail, report card emails, WhatsApp, Push, and AI in staging', async () => {
    stubStagingEnv({
      GMAIL_USER: 'staging@example.invalid',
      GMAIL_APP_PASSWORD: 'fake-app-password',
      GEMINI_API_KEY: 'fake-gemini-key',
    })

    expect(isStagingEmailBlocked()).toBe(true)
    expect(isStagingPushBlocked()).toBe(true)
    expect(isStagingWhatsAppBlocked()).toBe(true)
    expect(isStagingAiEnabled()).toBe(false)

    expect(isPaymentReminderMailerConfigured()).toBe(false)
    expect(isReportCardMailerConfigured()).toBe(false)
    await sendPaymentReminderEmail({
      to: 'student@example.invalid',
      recipientName: 'Test Student',
      studentName: 'Test Student',
      month: 9,
      year: 2026,
      amountPaise: 150000,
      dueDate: null,
      appUrl: 'https://svr-tuition-staging.vercel.app',
    })
    await sendNoticeEmail({ to: 'student@example.invalid', subject: 'Notice', text: 'Hello' })
    await sendReportCardEmail(
      ['student@example.invalid'],
      {
        studentId: 's1',
        studentName: 'Test Student',
        studentEmail: 'student@example.invalid',
        month: 9,
        year: 2026,
        monthLabel: 'September 2026',
        summary: 'Summary',
        attendance: null,
        overallPercent: null,
        grade: null,
        fee: null,
        marks: [],
      } as never,
      new Uint8Array([1, 2, 3])
    )
    expect(sendMailSpy).not.toHaveBeenCalled()

    expect(whatsAppUrl('9876543210', 'Hi')).toBeNull()
    expect(openWhatsApp('9876543210', 'Hi')).toBe(false)
    expect(whatsAppLink('9876543210', 'Hi')).toBeNull()
    expect(aiProviders(process.env)).toEqual([])

    const fetchSpy = vi.spyOn(globalThis, 'fetch')
    const pushResults = await sendPushBatch([
      { userId: 'u1', payload: { title: 'Test', body: 'Hello', url: '/student' } },
    ])
    expect(pushResults).toEqual([
      { userId: 'u1', success: false, suppressed: true, error: 'Suppressed in staging sandbox' },
    ])
    expect(fetchSpy).not.toHaveBeenCalled()
  })

  it('fails closed in createAdminClient when staging env is invalid or points to production', async () => {
    vi.resetModules()
    stubStagingEnv({ NEXT_PUBLIC_SUPABASE_URL: `https://${PRODUCTION_IDENTIFIERS.supabaseRefs[0]}.supabase.co` })
    const { createAdminClient } = await import('./supabase/admin')
    expect(createAdminClient()).toBeNull()
  })

  it('fails closed on unrecognized or conflicting APP_ENV / NEXT_PUBLIC_APP_ENV values', async () => {
    expect(assertStagingServerConfig({ APP_ENV: 'stagng' }).ok).toBe(false)
    expect(validateStagingClientConfig({ NEXT_PUBLIC_APP_ENV: 'unknown_env' }).ok).toBe(false)
    expect(assertStagingServerConfig({ APP_ENV: 'staging', NEXT_PUBLIC_APP_ENV: 'production' }).ok).toBe(false)

    vi.stubEnv('APP_ENV', 'stagng')
    expect(() => publicAppUrl()).toThrow(StagingConfigurationError)

    vi.resetModules()
    const { createAdminClient } = await import('./supabase/admin')
    expect(createAdminClient()).toBeNull()
  })

  it('blocks cron requests when STAGING_DISABLE_CRONS=true', () => {
    stubStagingEnv({ STAGING_DISABLE_CRONS: 'true' })
    const authedReq = new NextRequest('https://svr-tuition-staging.vercel.app/api/cron/daily-reminders', {
      headers: { authorization: `Bearer ${validStagingEnv().CRON_SECRET}` },
    })
    expect(isAuthorizedCronRequest(authedReq)).toBe(false)
  })

  it('serves staging package name and empty fingerprints in assetlinks.json during staging', async () => {
    stubStagingEnv()
    const res = await getAssetLinks()
    const body = await res.json()
    expect(body[0].target.package_name).toBe('com.svrtuition.app.staging')
    expect(body[0].target.sha256_cert_fingerprints).toEqual([])
  })

  it('validates promotion readiness gates and pending migrations fail-closed', () => {
    expect(
      validatePromotionInputs({
        repo: 'Ajith-Anand-R/SVR-TUITION',
        sourceSha: 'abc1234',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        pendingMigrations: [],
        confirmDbMigrations: false,
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        repo: 'svrtuitionofficial/SVR-Tuition',
        sourceSha: 'abc1234',
        expectedBaseSha: '8e5c874',
        isDescendantOfBase: false,
        commitCount: 1,
        expectedCommitCount: '1',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        pendingMigrations: [],
        confirmDbMigrations: false,
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        repo: 'svrtuitionofficial/SVR-Tuition',
        sourceSha: 'abc1234',
        expectedBaseSha: '8e5c874',
        isDescendantOfBase: true,
        commitCount: 4,
        expectedCommitCount: '1',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        pendingMigrations: [],
        confirmDbMigrations: false,
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        repo: 'svrtuitionofficial/SVR-Tuition',
        sourceSha: 'abc1234',
        expectedBaseSha: '8e5c874',
        isDescendantOfBase: true,
        commitCount: 1,
        expectedCommitCount: '1',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        pendingMigrations: [],
        confirmDbMigrations: false,
      }).ok
    ).toBe(true)

    expect(
      validatePromotionInputs({
        sourceSha: 'abc1234',
        confirmPromote: 'WRONG',
        pendingMigrations: [],
        confirmDbMigrations: false,
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        sourceSha: 'abc1234',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        pendingMigrations: ['SVR-TUITION/supabase/migrations/20261219_new.sql'],
        confirmDbMigrations: false,
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        sourceSha: 'abc1234',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        pendingMigrations: ['SVR-TUITION/supabase/migrations/20261219_new.sql'],
        confirmDbMigrations: true,
      }).ok
    ).toBe(true)

    expect(
      validatePromotionInputs({
        repo: ALLOWED_REPOSITORY,
        sourceSha: '8e5c874e2cc0267bf1137a15a41aa383be164637',
        expectedBaseSha: '8e5c874e2cc0267bf1137a15a41aa383be164637',
        isDescendantOfBase: true,
        commitCount: 0,
        expectedCommitCount: '0',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        requireFullSha: true,
      }).ok
    ).toBe(true)

    // Negative tests for untrusted shell/arg injection payloads and non-canonical values
    expect(
      validatePromotionInputs({
        repo: ALLOWED_REPOSITORY,
        sourceSha: '8e5c874; rm -rf /',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        repo: ALLOWED_REPOSITORY,
        sourceSha: '8e5c874',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        requireFullSha: true,
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        repo: ALLOWED_REPOSITORY,
        sourceSha: '8e5c874e2cc0267bf1137a15a41aa383be164637',
        confirmPromote: 'PROMOTE_TO_PRODUCTION ',
        requireFullSha: true,
      }).ok
    ).toBe(false)

    expect(
      validatePromotionInputs({
        repo: ALLOWED_REPOSITORY,
        sourceSha: '8e5c874e2cc0267bf1137a15a41aa383be164637',
        expectedBaseSha: '8e5c874e2cc0267bf1137a15a41aa383be164637',
        isDescendantOfBase: true,
        commitCount: 1,
        expectedCommitCount: '0x1',
        confirmPromote: 'PROMOTE_TO_PRODUCTION',
        requireFullSha: true,
      }).ok
    ).toBe(false)

    expect(validateEnvironmentProtection({ protection_rules: [] }).ok).toBe(false)
    expect(validateEnvironmentProtection({ protection_rules: [{ type: 'required_reviewers', reviewers: [{ id: 1 }] }] }).ok).toBe(true)

    // CI gate identification tests: workflow path/ID, exact 40-char SHA, status/conclusion, and repository match
    const exactSha = '8e5c874e2cc0267bf1137a15a41aa383be164637'
    const validWorkflowPayload = { id: 4242, path: STAGING_CI_WORKFLOW_PATH, state: 'active' }
    const validRun = {
      id: 9001,
      name: 'Staging CI Checks',
      path: STAGING_CI_WORKFLOW_PATH,
      workflow_id: 4242,
      head_sha: exactSha,
      status: 'completed',
      conclusion: 'success',
      repository: { full_name: ALLOWED_REPOSITORY },
      head_repository: { full_name: ALLOWED_REPOSITORY },
    }

    expect(
      validateStagingCiRuns({
        runsPayload: { workflow_runs: [validRun] },
        expectedSha: exactSha,
        workflowPayload: validWorkflowPayload,
      }).ok
    ).toBe(true)

    // Rejects spoofed workflow sharing the same display name ("Staging CI Checks") but wrong path/id
    expect(
      validateStagingCiRuns({
        runsPayload: {
          workflow_runs: [
            { ...validRun, path: '.github/workflows/spoofed.yml', workflow_id: 9999 },
          ],
        },
        expectedSha: exactSha,
        workflowPayload: validWorkflowPayload,
      }).ok
    ).toBe(false)

    // Rejects run whose workflow_id mismatches the canonical staging-ci.yml workflow id
    expect(
      validateStagingCiRuns({
        runsPayload: { workflow_runs: [{ ...validRun, workflow_id: 9999 }] },
        expectedSha: exactSha,
        workflowPayload: validWorkflowPayload,
      }).ok
    ).toBe(false)

    // Rejects run for a different commit SHA or short non-40-char SHA
    expect(
      validateStagingCiRuns({
        runsPayload: {
          workflow_runs: [{ ...validRun, head_sha: '0000000000000000000000000000000000000000' }],
        },
        expectedSha: exactSha,
        workflowPayload: validWorkflowPayload,
      }).ok
    ).toBe(false)
    expect(
      validateStagingCiRuns({
        runsPayload: { workflow_runs: [validRun] },
        expectedSha: '8e5c874',
        workflowPayload: validWorkflowPayload,
      }).ok
    ).toBe(false)

    // Rejects failed/incomplete run or run from a fork head_repository
    expect(
      validateStagingCiRuns({
        runsPayload: { workflow_runs: [{ ...validRun, conclusion: 'failure' }] },
        expectedSha: exactSha,
        workflowPayload: validWorkflowPayload,
      }).ok
    ).toBe(false)
    expect(
      validateStagingCiRuns({
        runsPayload: {
          workflow_runs: [
            { ...validRun, head_repository: { full_name: 'Ajith-Anand-R/SVR-TUITION' } },
          ],
        },
        expectedSha: exactSha,
        workflowPayload: validWorkflowPayload,
      }).ok
    ).toBe(false)

    expect(
      validateVercelProductionEnv({
        envMap: { APP_ENV: 'staging', NEXT_PUBLIC_SUPABASE_URL: 'https://vgdlqzytxbgphqfkqfyl.supabase.co' },
        prodProjectId: 'prj_prod',
        stagingProjectId: 'prj_stage',
      }).ok
    ).toBe(false)

    expect(
      validateVercelProductionEnv({
        envMap: { NEXT_PUBLIC_SUPABASE_URL: 'https://svr-staging.supabase.co' },
        prodProjectId: 'prj_prod',
        stagingProjectId: 'prj_stage',
      }).ok
    ).toBe(false)

    expect(
      validateVercelProductionEnv({
        envMap: { NEXT_PUBLIC_SUPABASE_URL: 'https://vgdlqzytxbgphqfkqfyl.supabase.co' },
        prodProjectId: 'prj_prod',
        stagingProjectId: 'prj_stage',
        excludedProjectIds: ['prj_prod'],
      }).ok
    ).toBe(false)

    expect(
      validateVercelProductionEnv({
        envMap: { NEXT_PUBLIC_SUPABASE_URL: 'https://vgdlqzytxbgphqfkqfyl.supabase.co' },
        prodProjectId: 'prj_prod',
        stagingProjectId: 'prj_stage',
        requireAutodeployDisabled: true,
      }).ok
    ).toBe(false)

    expect(
      validateVercelProductionEnv({
        envMap: {
          APP_ENV: 'production',
          NEXT_PUBLIC_SUPABASE_URL: 'https://vgdlqzytxbgphqfkqfyl.supabase.co',
          VERCEL_DISABLE_GIT_AUTODEPLOY: '1',
        },
        prodProjectId: 'prj_prod',
        stagingProjectId: 'prj_stage',
        excludedProjectIds: ['prj_secondary'],
        requireAutodeployDisabled: true,
      }).ok
    ).toBe(true)
  })

  it('rejects JWT key ref mismatches and inherited production Gmail/Google credentials in staging', () => {
    const prodJwt = `eyJhbGciOiJIUzI1NiJ9.${Buffer.from(JSON.stringify({ ref: 'vgdlqzytxbgphqfkqfyl', role: 'service_role' })).toString('base64url')}.sig`
    const stagingJwt = `eyJhbGciOiJIUzI1NiJ9.${Buffer.from(JSON.stringify({ ref: 'staging-project-ref', role: 'service_role' })).toString('base64url')}.sig`

    const badJwtRes = assertStagingServerConfig({
      ...validStagingEnv(),
      SUPABASE_SERVICE_ROLE_KEY: prodJwt,
    })
    expect(badJwtRes.ok).toBe(false)
    expect(badJwtRes.errors.some((e) => e.includes('SUPABASE_SERVICE_ROLE_KEY belongs to the production'))).toBe(true)

    const mismatchJwtRes = assertStagingServerConfig({
      ...validStagingEnv(),
      NEXT_PUBLIC_SUPABASE_URL: 'https://other-staging-ref.supabase.co',
      SUPABASE_SERVICE_ROLE_KEY: stagingJwt,
    })
    expect(mismatchJwtRes.ok).toBe(false)
    expect(mismatchJwtRes.errors.some((e) => e.includes('does not match NEXT_PUBLIC_SUPABASE_URL'))).toBe(true)

    const bleedRes = assertStagingServerConfig({
      ...validStagingEnv(),
      GMAIL_USER: 'svr.tuition.official@gmail.com',
      GMAIL_APP_PASSWORD: 'inherited-prod-password',
      GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN: 'inherited-prod-oauth',
    })
    expect(bleedRes.ok).toBe(false)
    expect(bleedRes.errors.some((e) => e.includes('GMAIL_USER'))).toBe(true)
    expect(bleedRes.errors.some((e) => e.includes('GMAIL_APP_PASSWORD'))).toBe(true)
    expect(bleedRes.errors.some((e) => e.includes('GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN'))).toBe(true)
  })

  it('validates unlinked Vercel staging target isolation and rejects production projects, Git links, and crons', () => {
    const stagingRef = 'svrstagingref123456'
    const stagingJwt = `eyJhbGciOiJIUzI1NiJ9.${Buffer.from(JSON.stringify({ ref: stagingRef, role: 'anon' })).toString('base64url')}.sig`
    const validTarget = {
      vercelProjectName: 'svr-tuition-staging',
      vercelProjectId: 'prj_staging123456',
      vercelOrgId: 'team_stagingorg1',
      forbiddenVercelProjectIds: ['prj_prodapp111111', 'prj_prodweb222222'],
      forbiddenVercelProjectNames: ['svr-tuition-app', 'svr-tuition'],
      expectedSupabaseRef: stagingRef,
      forbiddenSupabaseRefs: ['vgdlqzytxbgphqfkqfyl'],
      expectedAppUrl: 'https://svr-tuition-staging.vercel.app',
      forbiddenAppHosts: ['svr-tuition.vercel.app', 'www.svr-tuition.vercel.app'],
      requireUnlinkedGitRepo: true,
      requireEmptyCrons: true,
    }
    const validEnv = {
      ...validStagingEnv(),
      NEXT_PUBLIC_SUPABASE_URL: `https://${stagingRef}.supabase.co`,
      NEXT_PUBLIC_SUPABASE_ANON_KEY: stagingJwt,
      SUPABASE_SERVICE_ROLE_KEY: stagingJwt,
      STAGING_DISABLE_CRONS: 'true',
    }
    const unlinkedProjectPayload = {
      id: 'prj_staging123456',
      name: 'svr-tuition-staging',
      env: [{ key: 'STAGING_DISABLE_CRONS', value: 'true' }],
    }
    const cleanLocalConfig = { framework: 'nextjs', crons: [] }
    const cleanBuildOutput = { version: 3, crons: [] }

    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: validEnv,
        vercelProjectPayload: unlinkedProjectPayload,
        dotVercelProject: { projectId: 'prj_staging123456', orgId: 'team_stagingorg1' },
        localConfig: cleanLocalConfig,
        buildOutputConfig: cleanBuildOutput,
      }).ok
    ).toBe(true)

    // Rejects targeting either production-linked Vercel project
    expect(
      validateStagingTarget({
        targetConfig: { ...validTarget, vercelProjectId: 'prj_prodapp111111' },
        envMap: validEnv,
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)
    expect(
      validateStagingTarget({
        targetConfig: { ...validTarget, forbiddenVercelProjectIds: ['prj_prodapp111111'] },
        envMap: validEnv,
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)

    // Rejects Git-linked target Vercel project and inherited prod credentials
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: validEnv,
        vercelProjectPayload: {
          ...unlinkedProjectPayload,
          link: { type: 'github', repo: 'svrtuitionofficial/SVR-Tuition' },
        },
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: validEnv,
        vercelProjectPayload: {
          ...unlinkedProjectPayload,
          env: [{ key: 'GMAIL_APP_PASSWORD', value: '' }],
        },
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)

    // Rejects mismatched .vercel/project.json identity
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: validEnv,
        dotVercelProject: { projectId: 'prj_prodweb222222', orgId: 'team_stagingorg1' },
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)

    // Rejects non-matching Supabase ref or missing STAGING_DISABLE_CRONS
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: { ...validEnv, NEXT_PUBLIC_SUPABASE_URL: 'https://otherref123456.supabase.co' },
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: { ...validEnv, STAGING_DISABLE_CRONS: 'false' },
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)

    // Rejects non-empty crons in vercel.staging.json OR leaked into .vercel/output/config.json
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: validEnv,
        localConfig: { crons: [{ path: '/api/cron/engagement', schedule: '0 3 * * *' }] },
      }).ok
    ).toBe(false)
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: validEnv,
        localConfig: cleanLocalConfig,
        buildOutputConfig: { crons: [{ path: '/api/cron/engagement', schedule: '0 3 * * *' }] },
      }).ok
    ).toBe(false)

    // Verifies CLI args use --local-config and never leak tokens in argv, and isolated env drops stray prod secrets
    const cli = buildVercelStagingArgs({ localConfigPath: 'vercel.staging.json' })
    expect(cli.buildArgs).toContain('vercel.staging.json')
    expect(cli.deployArgs).toContain('--prebuilt')
    expect([...cli.buildArgs, ...cli.deployArgs].some((a) => a.includes('token'))).toBe(false)

    const childEnv = buildIsolatedBuildEnv(
      validEnv,
      { PATH: '/usr/bin', GMAIL_APP_PASSWORD: 'stray-prod-password', SUPABASE_SERVICE_ROLE_KEY: 'stray-prod-key' },
      { projectId: 'prj_staging123456', orgId: 'team_stagingorg1', token: 'tok_staging' }
    )
    expect(childEnv.GMAIL_APP_PASSWORD).toBeUndefined()
    expect(childEnv.SUPABASE_SERVICE_ROLE_KEY).toBe(stagingJwt)
    expect(childEnv.VERCEL_TOKEN).toBe('tok_staging')

    // Rejects operator VERCEL_* secrets inside staging dotenv file
    expect(
      validateStagingTarget({
        targetConfig: validTarget,
        envMap: { ...validEnv, VERCEL_TOKEN: 'should-not-be-in-dotenv' },
        localConfig: cleanLocalConfig,
      }).ok
    ).toBe(false)

    // Refuses to overwrite existing local or parent .vercel/project.json bindings
    const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'svr-binding-test-'))
    try {
      const childDir = path.join(tmpRoot, 'SVR-TUITION')
      fs.mkdirSync(path.join(childDir, '.vercel'), { recursive: true })
      const prodBinding = JSON.stringify({ projectId: 'prj_prodapp111111', orgId: 'team_stagingorg1' })
      fs.writeFileSync(path.join(childDir, '.vercel', 'project.json'), prodBinding)
      const blockedLocal = ensureSafeProjectBinding({ cwd: childDir, targetConfig: validTarget, allowCreate: true })
      expect(blockedLocal.ok).toBe(false)
      expect(fs.readFileSync(path.join(childDir, '.vercel', 'project.json'), 'utf8')).toBe(prodBinding)

      // Clean child dir with conflicting parent monorepo root binding also fails closed
      const cleanChild = path.join(tmpRoot, 'clean-child')
      fs.mkdirSync(cleanChild, { recursive: true })
      fs.mkdirSync(path.join(tmpRoot, '.vercel'), { recursive: true })
      fs.writeFileSync(path.join(tmpRoot, '.vercel', 'project.json'), prodBinding)
      const blockedParent = ensureSafeProjectBinding({ cwd: cleanChild, targetConfig: validTarget, allowCreate: true })
      expect(blockedParent.ok).toBe(false)
      expect(fs.existsSync(path.join(cleanChild, '.vercel', 'project.json'))).toBe(false)

      // Clean dir without any conflicting binding creates binding exclusively once
      fs.rmSync(path.join(tmpRoot, '.vercel'), { recursive: true, force: true })
      const created = ensureSafeProjectBinding({ cwd: cleanChild, targetConfig: validTarget, allowCreate: true })
      expect(created.ok).toBe(true)
      expect(created.action).toBe('created-exclusive')
    } finally {
      fs.rmSync(tmpRoot, { recursive: true, force: true })
    }
  })
})
