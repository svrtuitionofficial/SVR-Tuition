/**
 * Staging environment detection, isolation validation, and outbound side-effect sandboxing.
 *
 * Rules:
 * - Staging MUST NEVER point at production Supabase, production app origin, production Google
 *   Drive/Sheets resources, or production UPI merchant details.
 * - Staging FAILS CLOSED if required settings are missing or match production identifiers.
 * - Outbound real-world side effects (email, push, WhatsApp, Google Drive/Sheets, AI) are
 *   sandboxed/blocked by default in staging unless explicitly opted in for an isolated test target.
 */

export type AppEnvironment = 'production' | 'staging' | 'development' | 'test'

export const PRODUCTION_IDENTIFIERS = {
  supabaseRefs: ['vgdlqzytxbgphqfkqfyl'] as const,
  appHosts: ['svr-tuition.vercel.app', 'www.svr-tuition.vercel.app'] as const,
  emails: ['svr.tuition.official@gmail.com'] as const,
  upiIds: ['9344628724@ybl', '9344628724@paytm'] as const,
  phones: ['9344628724'] as const,
  googleResourceIds: [
    '1_RCGOfbmk8AAw_Zgr5N12fvEQWQbLGM-1NqOg4JlVZY',
    '1nCW3lRIBF8XOEIdp-whjW-pnUS-zA5RuesLyGG5z5Ok',
    '1GFTHUjBpVD1Kua-ReIf6yhDmX0n5MtSl',
    '194Q8O2xBUu9zwcv1FBa6-Bpdq1xSgpCN',
    '1_K0D5eLenE8T78TSm3kNIqGLC3hR1Tk1',
    '1mTS-72r5f84SAvXxrZLSuWzAipo8YqmS',
    '1jnxDh2ovHhEeUCClSO7Kl-JSns9BIiZi',
    '1fyLQGRC1GDKNAaiIsdUBSSyImlr8hpbk',
    '18Tuwo77ttztDwtEg51In6Pr6XocMaOdG',
    '16iOdVjXcbCrykSKQYMsvd9ZPkZi8eTsG',
    '145jchqwhdcLY0zKcURf0fnHQJP9k3EUL',
    '121nyXd4VHJ_0sYRgaPHo12LAuPs6EMf1',
    '1kfOgEapbsY_c3jg8tViyGOrnkUL0rKgO',
    '1kuncpDEzaCpu_IT62cCI0gbWNzzkrOxo',
  ] as const,
} as const

const PLACEHOLDER_RE = /^(|your[_-].*|replace[_-].*|placeholder.*|<.*>|changeme.*)$/i
const LOOPBACK_HOSTS = new Set(['localhost', '127.0.0.1', '0.0.0.0', '[::1]', '::1'])

export class StagingConfigurationError extends Error {
  readonly errors: string[]

  constructor(errors: string[]) {
    super(`Staging configuration error (fail-closed): ${errors.join('; ')}`)
    this.name = 'StagingConfigurationError'
    this.errors = errors
  }
}

function normalizeEnvName(raw: string | undefined): AppEnvironment | null {
  const v = raw?.trim().toLowerCase()
  if (!v) return null
  if (v === 'production' || v === 'prod') return 'production'
  if (v === 'staging' || v === 'stage' || v === 'preview') return 'staging'
  if (v === 'development' || v === 'dev') return 'development'
  if (v === 'test') return 'test'
  return null
}

/**
 * Checks for unrecognized or conflicting APP_ENV / NEXT_PUBLIC_APP_ENV values so typos fail closed.
 */
export function getEnvironmentDiagnostics(env: Record<string, string | undefined> = defaultEnv()): string[] {
  const errors: string[] = []
  const rawApp = env.APP_ENV?.trim()
  const rawPublic = env.NEXT_PUBLIC_APP_ENV?.trim()
  const parsedApp = rawApp ? normalizeEnvName(rawApp) : null
  const parsedPublic = rawPublic ? normalizeEnvName(rawPublic) : null

  if (rawApp && !parsedApp) {
    errors.push(`Unrecognized APP_ENV "${rawApp}" (expected production, staging, development, or test)`)
  }
  if (rawPublic && !parsedPublic) {
    errors.push(`Unrecognized NEXT_PUBLIC_APP_ENV "${rawPublic}" (expected production, staging, development, or test)`)
  }
  if (parsedApp && parsedPublic && parsedApp !== parsedPublic) {
    errors.push(`Conflicting APP_ENV ("${parsedApp}") and NEXT_PUBLIC_APP_ENV ("${parsedPublic}")`)
  }
  return errors
}

export function shouldEnforceFailClosedConfig(env: Record<string, string | undefined> = defaultEnv()): boolean {
  return isStaging(env) || getEnvironmentDiagnostics(env).length > 0
}

function defaultEnv(): Record<string, string | undefined> {
  if (typeof window === 'undefined') return process.env
  return {
    NODE_ENV: process.env.NODE_ENV,
    NEXT_PUBLIC_APP_ENV: process.env.NEXT_PUBLIC_APP_ENV,
    NEXT_PUBLIC_SUPABASE_URL: process.env.NEXT_PUBLIC_SUPABASE_URL,
    NEXT_PUBLIC_SUPABASE_ANON_KEY: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY,
    NEXT_PUBLIC_APP_URL: process.env.NEXT_PUBLIC_APP_URL,
    NEXT_PUBLIC_STAGING_ALLOW_REAL_WHATSAPP: process.env.NEXT_PUBLIC_STAGING_ALLOW_REAL_WHATSAPP,
    NEXT_PUBLIC_STAGING_UPI_ID: process.env.NEXT_PUBLIC_STAGING_UPI_ID,
    NEXT_PUBLIC_STAGING_UPI_NAME: process.env.NEXT_PUBLIC_STAGING_UPI_NAME,
  }
}

/**
 * Resolves the active environment. Explicit APP_ENV / NEXT_PUBLIC_APP_ENV wins;
 * Vercel preview deployments automatically resolve to `staging`.
 */
export function getAppEnvironment(env: Record<string, string | undefined> = defaultEnv()): AppEnvironment {
  const explicit = normalizeEnvName(env.APP_ENV) ?? normalizeEnvName(env.NEXT_PUBLIC_APP_ENV)
  if (explicit) return explicit
  if (env.VERCEL_ENV?.trim().toLowerCase() === 'preview') return 'staging'
  if (env.NODE_ENV === 'test') return 'test'
  if (env.VERCEL_ENV?.trim().toLowerCase() === 'production' || env.NODE_ENV === 'production') return 'production'
  return 'development'
}

export function isStaging(env: Record<string, string | undefined> = defaultEnv()): boolean {
  return getAppEnvironment(env) === 'staging'
}

export function isPlaceholderValue(value: string | undefined | null): boolean {
  const trimmed = (value ?? '').trim()
  if (!trimmed) return true
  if (PLACEHOLDER_RE.test(trimmed)) return true
  return /YOUR-STAGING-PROJECT-REF|replace_with_|your_anon_key_here/i.test(trimmed)
}

export function isLoopbackUrl(rawUrl: string | undefined | null): boolean {
  if (!rawUrl) return false
  try {
    const parsed = new URL(rawUrl.trim())
    return LOOPBACK_HOSTS.has(parsed.hostname.toLowerCase())
  } catch {
    return false
  }
}

export function isProductionSupabaseUrl(rawUrl: string | undefined | null): boolean {
  if (!rawUrl) return false
  const trimmed = rawUrl.trim().toLowerCase()
  return PRODUCTION_IDENTIFIERS.supabaseRefs.some((ref) => trimmed.includes(ref))
}

export function isProductionAppUrl(rawUrl: string | undefined | null): boolean {
  if (!rawUrl) return false
  try {
    const host = new URL(rawUrl.trim()).hostname.toLowerCase()
    return (PRODUCTION_IDENTIFIERS.appHosts as readonly string[]).includes(host)
  } catch {
    return PRODUCTION_IDENTIFIERS.appHosts.some((h) => rawUrl.toLowerCase().includes(h))
  }
}

export function isProductionGoogleResourceId(id: string | undefined | null): boolean {
  const trimmed = (id ?? '').trim()
  if (!trimmed) return false
  return (PRODUCTION_IDENTIFIERS.googleResourceIds as readonly string[]).includes(trimmed)
}

export function extractSupabaseHostRef(rawUrl: string | undefined | null): string | null {
  const parsed = parseHttpUrl(rawUrl)
  if (!parsed) return null
  const host = parsed.hostname.toLowerCase()
  const match = host.match(/^([a-z0-9-]+)\.supabase\.(co|in)$/)
  return match ? match[1] : null
}

/**
 * Decodes an unverified Supabase JWT payload only to read its `ref` project claim
 * (never logs or exposes token contents). Returns null for opaque/non-JWT keys.
 */
export function extractSupabaseJwtRef(key: string | undefined | null): string | null {
  const trimmed = (key ?? '').trim()
  const parts = trimmed.split('.')
  if (parts.length !== 3 || !parts.every((p) => /^[A-Za-z0-9_-]+$/.test(p))) {
    return null
  }
  try {
    const padded = parts[1].replace(/-/g, '+').replace(/_/g, '/')
    const json = Buffer.from(padded, 'base64').toString('utf8')
    const claims = JSON.parse(json) as { ref?: unknown }
    return typeof claims.ref === 'string' && claims.ref.trim() ? claims.ref.trim().toLowerCase() : null
  } catch {
    return null
  }
}

const GOOGLE_CREDENTIAL_ENV_KEYS = [
  'GOOGLE_SERVICE_ACCOUNT_EMAIL',
  'GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY',
  'GOOGLE_DRIVE_OAUTH_CLIENT_ID',
  'GOOGLE_DRIVE_OAUTH_CLIENT_SECRET',
  'GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN',
] as const

function parseHttpUrl(raw: string | undefined | null): URL | null {
  if (!raw) return null
  try {
    const parsed = new URL(raw.trim())
    if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') return null
    return parsed
  } catch {
    return null
  }
}

const GOOGLE_ID_ENV_KEYS = [
  'GOOGLE_SHEETS_SPREADSHEET_ID',
  'GOOGLE_DRIVE_ROOT_FOLDER_ID',
  'GOOGLE_DRIVE_HOMEWORK_FOLDER_ID',
  'GOOGLE_DRIVE_HOMEWORK_SUBMISSIONS_FOLDER_ID',
  'GOOGLE_DRIVE_ANSWER_SUBMISSIONS_FOLDER_ID',
  'GOOGLE_DRIVE_QUESTION_PAPERS_FOLDER_ID',
  'GOOGLE_DRIVE_CHAT_FOLDER_ID',
  'GOOGLE_DRIVE_CHAT_ATTACHMENTS_FOLDER_ID',
  'GOOGLE_DRIVE_AVATARS_FOLDER_ID',
  'GOOGLE_DRIVE_MARKSHEETS_FOLDER_ID',
  'GOOGLE_DRIVE_PAYMENT_PROOFS_FOLDER_ID',
  'GOOGLE_DRIVE_TEST_PAPERS_FOLDER_ID',
  'GOOGLE_DRIVE_DOUBTS_FOLDER_ID',
  'GOOGLE_DRIVE_VOICE_FOLDER_ID',
  'GOOGLE_DRIVE_VOICE_NOTES_FOLDER_ID',
] as const

export interface StagingValidationResult {
  ok: boolean
  env: AppEnvironment
  errors: string[]
}

/**
 * Validates client-safe (NEXT_PUBLIC_*) staging settings. Safe to call in browser bundles.
 */
export function validateStagingClientConfig(env: Record<string, string | undefined> = defaultEnv()): StagingValidationResult {
  const currentEnv = getAppEnvironment(env)
  const envErrors = getEnvironmentDiagnostics(env)
  if (currentEnv !== 'staging') {
    return { ok: envErrors.length === 0, env: currentEnv, errors: envErrors }
  }

  const errors: string[] = [...envErrors]
  const supabaseUrlRaw = env.NEXT_PUBLIC_SUPABASE_URL?.trim()
  const supabaseUrl = parseHttpUrl(supabaseUrlRaw)

  if (!supabaseUrl || isPlaceholderValue(supabaseUrlRaw)) {
    errors.push('NEXT_PUBLIC_SUPABASE_URL must be a valid non-placeholder staging URL')
  } else {
    if (isProductionSupabaseUrl(supabaseUrlRaw)) {
      errors.push('NEXT_PUBLIC_SUPABASE_URL must not point to the production Supabase project')
    }
    if (supabaseUrl.protocol !== 'https:' && !isLoopbackUrl(supabaseUrlRaw)) {
      errors.push('NEXT_PUBLIC_SUPABASE_URL must use https:// (http:// is allowed only for loopback Docker Supabase)')
    }
  }

  const anonKey = env.NEXT_PUBLIC_SUPABASE_ANON_KEY?.trim() ?? ''
  const expectedSupabaseRef = extractSupabaseHostRef(supabaseUrlRaw)
  if (isPlaceholderValue(anonKey) || anonKey.length < 20) {
    errors.push('NEXT_PUBLIC_SUPABASE_ANON_KEY must be set to a valid staging anon key')
  } else {
    const anonRef = extractSupabaseJwtRef(anonKey)
    if (anonRef && (PRODUCTION_IDENTIFIERS.supabaseRefs as readonly string[]).includes(anonRef)) {
      errors.push('NEXT_PUBLIC_SUPABASE_ANON_KEY belongs to the production Supabase project')
    } else if (anonRef && expectedSupabaseRef && anonRef !== expectedSupabaseRef) {
      errors.push('NEXT_PUBLIC_SUPABASE_ANON_KEY project ref does not match NEXT_PUBLIC_SUPABASE_URL')
    }
  }

  const appUrlRaw = env.NEXT_PUBLIC_APP_URL?.trim() ?? ''
  const appUrl = parseHttpUrl(appUrlRaw)
  if (!appUrl || isPlaceholderValue(appUrlRaw)) {
    errors.push('NEXT_PUBLIC_APP_URL must be set to the staging app URL')
  } else if (isProductionAppUrl(appUrlRaw)) {
    errors.push('NEXT_PUBLIC_APP_URL must not point to production (svr-tuition.vercel.app)')
  }

  return { ok: errors.length === 0, env: currentEnv, errors }
}

/**
 * Validates full server-side staging settings (client settings + service-role/secrets + non-prod Google IDs).
 */
export function assertStagingServerConfig(env: Record<string, string | undefined> = process.env): StagingValidationResult {
  const clientResult = validateStagingClientConfig(env)
  if (clientResult.env !== 'staging') {
    return clientResult
  }

  const errors = [...clientResult.errors]
  const allowLocalOrigin = env.STAGING_ALLOW_LOCAL_ORIGIN?.trim().toLowerCase() === 'true'
  const appUrlRaw = env.NEXT_PUBLIC_APP_URL?.trim() ?? ''
  if (parseHttpUrl(appUrlRaw) && isLoopbackUrl(appUrlRaw) && !allowLocalOrigin) {
    errors.push('NEXT_PUBLIC_APP_URL cannot be localhost/loopback in staging unless STAGING_ALLOW_LOCAL_ORIGIN=true')
  }

  const serviceRole = env.SUPABASE_SERVICE_ROLE_KEY?.trim() ?? ''
  const expectedSupabaseRef = extractSupabaseHostRef(env.NEXT_PUBLIC_SUPABASE_URL)
  if (isPlaceholderValue(serviceRole) || serviceRole.length < 20) {
    errors.push('SUPABASE_SERVICE_ROLE_KEY must be set to a valid staging service role key')
  } else {
    const serviceRef = extractSupabaseJwtRef(serviceRole)
    if (serviceRef && (PRODUCTION_IDENTIFIERS.supabaseRefs as readonly string[]).includes(serviceRef)) {
      errors.push('SUPABASE_SERVICE_ROLE_KEY belongs to the production Supabase project')
    } else if (serviceRef && expectedSupabaseRef && serviceRef !== expectedSupabaseRef) {
      errors.push('SUPABASE_SERVICE_ROLE_KEY project ref does not match NEXT_PUBLIC_SUPABASE_URL')
    }
  }

  const gmailUser = env.GMAIL_USER?.trim().toLowerCase() ?? ''
  if (gmailUser && (PRODUCTION_IDENTIFIERS.emails as readonly string[]).includes(gmailUser)) {
    errors.push('GMAIL_USER must not use the production Gmail account in staging')
  }
  if (env.GMAIL_APP_PASSWORD?.trim() && env.STAGING_ALLOW_REAL_EMAIL?.trim().toLowerCase() !== 'true') {
    errors.push('GMAIL_APP_PASSWORD must not be present in staging unless STAGING_ALLOW_REAL_EMAIL=true')
  }

  if (env.STAGING_ALLOW_GOOGLE_SYNC?.trim().toLowerCase() !== 'true') {
    for (const key of GOOGLE_CREDENTIAL_ENV_KEYS) {
      if (env[key]?.trim()) {
        errors.push(`${key} must not be present in staging unless STAGING_ALLOW_GOOGLE_SYNC=true with isolated staging IDs`)
      }
    }
  }

  const cronSecret = env.CRON_SECRET?.trim() ?? ''
  if (isPlaceholderValue(cronSecret) || cronSecret.length < 16) {
    errors.push('CRON_SECRET must be set (>= 16 chars) in staging')
  }

  const fileSecret = env.FILE_ACCESS_SECRET?.trim() ?? ''
  if (isPlaceholderValue(fileSecret) || fileSecret.length < 16) {
    errors.push('FILE_ACCESS_SECRET must be set (>= 16 chars) in staging')
  }

  for (const key of GOOGLE_ID_ENV_KEYS) {
    const val = env[key]?.trim()
    if (val && isProductionGoogleResourceId(val)) {
      errors.push(`${key} must not reference a production Google Drive/Sheets resource`)
    }
  }

  return { ok: errors.length === 0, env: clientResult.env, errors }
}

export function requireValidStagingServerConfig(env: Record<string, string | undefined> = process.env): void {
  const result = assertStagingServerConfig(env)
  if (!result.ok) {
    throw new StagingConfigurationError(result.errors)
  }
}

export function requireValidStagingClientConfig(env: Record<string, string | undefined> = defaultEnv()): void {
  const result = validateStagingClientConfig(env)
  if (!result.ok) {
    throw new StagingConfigurationError(result.errors)
  }
}

export function isStagingEmailBlocked(env: Record<string, string | undefined> = defaultEnv()): boolean {
  return isStaging(env) && env.STAGING_ALLOW_REAL_EMAIL?.trim().toLowerCase() !== 'true'
}

export function isStagingPushBlocked(env: Record<string, string | undefined> = defaultEnv()): boolean {
  return isStaging(env) && env.STAGING_ALLOW_REAL_PUSH?.trim().toLowerCase() !== 'true'
}

export function isStagingWhatsAppBlocked(env: Record<string, string | undefined> = defaultEnv()): boolean {
  if (!isStaging(env)) return false
  return (
    env.STAGING_ALLOW_REAL_WHATSAPP?.trim().toLowerCase() !== 'true' &&
    env.NEXT_PUBLIC_STAGING_ALLOW_REAL_WHATSAPP?.trim().toLowerCase() !== 'true'
  )
}

export function isStagingGoogleSyncEnabled(env: Record<string, string | undefined> = process.env): boolean {
  if (!isStaging(env)) return true
  if (env.STAGING_ALLOW_GOOGLE_SYNC?.trim().toLowerCase() !== 'true') return false
  for (const key of GOOGLE_ID_ENV_KEYS) {
    if (isProductionGoogleResourceId(env[key])) return false
  }
  return true
}

export function isStagingAiEnabled(env: Record<string, string | undefined> = process.env): boolean {
  if (!isStaging(env)) return true
  return env.STAGING_ALLOW_AI?.trim().toLowerCase() === 'true'
}
