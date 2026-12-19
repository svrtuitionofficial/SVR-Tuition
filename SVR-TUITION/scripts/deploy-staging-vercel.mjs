import fs from 'node:fs'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

export const DEPLOY_CONFIRMATION = 'DEPLOY_SVR_STAGING'
export const DEFAULT_FORBIDDEN_SUPABASE_REFS = ['vgdlqzytxbgphqfkqfyl']
export const DEFAULT_FORBIDDEN_APP_HOSTS = ['svr-tuition.vercel.app', 'www.svr-tuition.vercel.app']
export const DEFAULT_FORBIDDEN_PROJECT_NAMES = ['svr-tuition-app', 'svr-tuition']
export const PROD_EMAILS = new Set(['svr.tuition.official@gmail.com'])
export const GOOGLE_CREDENTIAL_KEYS = [
  'GOOGLE_SERVICE_ACCOUNT_EMAIL',
  'GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY',
  'GOOGLE_DRIVE_OAUTH_CLIENT_ID',
  'GOOGLE_DRIVE_OAUTH_CLIENT_SECRET',
  'GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN',
]
export const PROD_GOOGLE_IDS = new Set([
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
])

const PLACEHOLDER_RE = /(replace[_-]|your[_-]|placeholder|changeme|<[^>]+>)/i
const PROJECT_ID_RE = /^prj_[A-Za-z0-9]+$/
const ORG_ID_RE = /^[A-Za-z0-9_-]{8,}$/
const SUPABASE_REF_RE = /^[a-z0-9-]{8,40}$/
const SAFE_CLI_PATH_RE = /^[A-Za-z0-9._/\\-]+$/
const SAFE_SYSTEM_ENV_KEYS = [
  'PATH',
  'Path',
  'HOME',
  'USERPROFILE',
  'APPDATA',
  'LOCALAPPDATA',
  'TEMP',
  'TMP',
  'TMPDIR',
  'SystemRoot',
  'ComSpec',
  'PATHEXT',
  'XDG_CONFIG_HOME',
  'XDG_CACHE_HOME',
]

/**
 * @param {string[]} argv
 */
export function parseArgs(argv) {
  const out = {
    targetFile: 'staging.target.json',
    envFile: '.env.staging.local',
    localConfigFile: 'vercel.staging.json',
    projectJsonFile: '',
    vercelProjectApiJsonFile: '',
    buildOutputConfigFile: '',
    vercelBin: process.platform === 'win32' ? 'vercel.cmd' : 'vercel',
    remoteBuild: false,
    dryRun: true,
    execute: false,
    confirm: '',
    help: false,
  }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--help' || a === '-h') out.help = true
    else if (a === '--remote-build') out.remoteBuild = true
    else if (a === '--target' && i + 1 < argv.length) out.targetFile = argv[++i]
    else if (a === '--env-file' && i + 1 < argv.length) out.envFile = argv[++i]
    else if (a === '--local-config' && i + 1 < argv.length) out.localConfigFile = argv[++i]
    else if (a === '--project-json' && i + 1 < argv.length) out.projectJsonFile = argv[++i]
    else if (a === '--vercel-project-api-json' && i + 1 < argv.length) out.vercelProjectApiJsonFile = argv[++i]
    else if (a === '--build-output-config' && i + 1 < argv.length) out.buildOutputConfigFile = argv[++i]
    else if (a === '--vercel-bin' && i + 1 < argv.length) out.vercelBin = argv[++i]
    else if (a === '--dry-run') {
      out.dryRun = true
      out.execute = false
    } else if (a === '--execute') {
      out.execute = true
      out.dryRun = false
    } else if (a === '--confirm' && i + 1 < argv.length) out.confirm = argv[++i]
  }
  return out
}

/**
 * @param {string} content
 * @returns {Record<string, string>}
 */
export function parseDotEnv(content) {
  /** @type {Record<string, string>} */
  const out = {}
  for (const rawLine of content.split(/\r?\n/)) {
    const line = rawLine.trim()
    if (!line || line.startsWith('#')) continue
    const eq = line.indexOf('=')
    if (eq <= 0) continue
    const key = line.slice(0, eq).trim()
    let val = line.slice(eq + 1).trim()
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
      val = val.slice(1, -1)
    }
    out[key] = val
  }
  return out
}

function isPlaceholder(val) {
  const s = String(val ?? '').trim()
  return !s || PLACEHOLDER_RE.test(s)
}

function parseHttpsUrl(raw) {
  try {
    const u = new URL(String(raw ?? '').trim())
    return u.protocol === 'https:' ? u : null
  } catch {
    return null
  }
}

function extractJwtRef(token) {
  const parts = String(token ?? '').trim().split('.')
  if (parts.length !== 3 || !parts.every((p) => /^[A-Za-z0-9_-]+$/.test(p))) return null
  try {
    const claims = JSON.parse(Buffer.from(parts[1].replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8'))
    return typeof claims.ref === 'string' && claims.ref.trim() ? claims.ref.trim().toLowerCase() : null
  } catch {
    return null
  }
}

/**
 * Builds discrete Vercel CLI argv arrays with explicit --local-config and
 * NEVER embeds authentication tokens in argv (use VERCEL_TOKEN env var).
 *
 * @param {{ localConfigPath?: string }} [params]
 */
export function buildVercelStagingArgs({ localConfigPath = 'vercel.staging.json' } = {}) {
  return {
    buildArgs: ['build', '--prod', '--local-config', localConfigPath],
    deployArgs: ['deploy', '--prebuilt', '--prod', '--local-config', localConfigPath],
    remoteDeployArgs: ['deploy', '--prod', '--yes', '--local-config', localConfigPath],
  }
}

/**
 * @param {{
 *   targetConfig: Record<string, any> | null,
 *   envMap: Record<string, string>,
 *   vercelProjectPayload?: Record<string, any> | null,
 *   dotVercelProject?: Record<string, any> | null,
 *   localConfig?: Record<string, any> | null,
 *   buildOutputConfig?: Record<string, any> | null,
 * }} params
 */
export function validateStagingTarget({
  targetConfig,
  envMap,
  vercelProjectPayload = null,
  dotVercelProject = null,
  localConfig = null,
  buildOutputConfig = null,
}) {
  /** @type {string[]} */
  const errors = []
  /** @type {string[]} */
  const warnings = []

  if (!targetConfig || typeof targetConfig !== 'object') {
    return { ok: false, errors: ['Missing or invalid staging target configuration JSON'], warnings }
  }

  const projectName = String(targetConfig.vercelProjectName ?? '').trim()
  const projectId = String(targetConfig.vercelProjectId ?? '').trim()
  const orgId = String(targetConfig.vercelOrgId ?? '').trim()
  const expectedSupabaseRef = String(targetConfig.expectedSupabaseRef ?? '').trim().toLowerCase()
  const expectedAppUrlRaw = String(targetConfig.expectedAppUrl ?? '').trim()
  const requireUnlinkedGitRepo = targetConfig.requireUnlinkedGitRepo !== false
  const requireEmptyCrons = targetConfig.requireEmptyCrons !== false

  const forbiddenProjectIds = Array.isArray(targetConfig.forbiddenVercelProjectIds)
    ? [...new Set(targetConfig.forbiddenVercelProjectIds.map((v) => String(v ?? '').trim()).filter(Boolean))]
    : []
  const forbiddenProjectNames = new Set(
    [
      ...DEFAULT_FORBIDDEN_PROJECT_NAMES,
      ...(Array.isArray(targetConfig.forbiddenVercelProjectNames)
        ? targetConfig.forbiddenVercelProjectNames.map((v) => String(v ?? '').trim())
        : []),
    ]
      .filter(Boolean)
      .map((s) => s.toLowerCase())
  )
  const forbiddenSupabaseRefs = new Set(
    [
      ...DEFAULT_FORBIDDEN_SUPABASE_REFS,
      ...(Array.isArray(targetConfig.forbiddenSupabaseRefs)
        ? targetConfig.forbiddenSupabaseRefs.map((v) => String(v ?? '').trim())
        : []),
    ]
      .filter(Boolean)
      .map((s) => s.toLowerCase())
  )
  const forbiddenAppHosts = new Set(
    [
      ...DEFAULT_FORBIDDEN_APP_HOSTS,
      ...(Array.isArray(targetConfig.forbiddenAppHosts)
        ? targetConfig.forbiddenAppHosts.map((v) => String(v ?? '').trim())
        : []),
    ]
      .filter(Boolean)
      .map((s) => s.toLowerCase())
  )

  // 1. Explicit target project & dual production exclusion checks
  if (!projectName || isPlaceholder(projectName)) {
    errors.push('targetConfig.vercelProjectName is missing or placeholder')
  } else if (forbiddenProjectNames.has(projectName.toLowerCase())) {
    errors.push(`targetConfig.vercelProjectName ("${projectName}") matches a forbidden production project name`)
  }

  if (!PROJECT_ID_RE.test(projectId) || isPlaceholder(projectId)) {
    errors.push('targetConfig.vercelProjectId must be a valid non-placeholder Vercel project ID (prj_...)')
  }
  if (!ORG_ID_RE.test(orgId) || isPlaceholder(orgId)) {
    errors.push('targetConfig.vercelOrgId must be a valid non-placeholder Vercel org/team ID')
  }

  const validForbiddenIds = forbiddenProjectIds.filter((id) => PROJECT_ID_RE.test(id) && !isPlaceholder(id))
  if (validForbiddenIds.length < 2) {
    errors.push(
      'targetConfig.forbiddenVercelProjectIds must list at least 2 real production-linked Vercel project IDs (prj_...) so neither official project can be targeted'
    )
  }
  if (projectId && validForbiddenIds.includes(projectId)) {
    errors.push(`targetConfig.vercelProjectId (${projectId}) matches a forbidden production Vercel project ID`)
  }

  // 2. Explicit staging Supabase ref & app URL pin
  if (!SUPABASE_REF_RE.test(expectedSupabaseRef) || isPlaceholder(expectedSupabaseRef)) {
    errors.push('targetConfig.expectedSupabaseRef must be a valid non-placeholder Supabase project ref')
  } else if (forbiddenSupabaseRefs.has(expectedSupabaseRef)) {
    errors.push(`targetConfig.expectedSupabaseRef (${expectedSupabaseRef}) matches a forbidden production Supabase ref`)
  }

  const expectedAppUrl = parseHttpsUrl(expectedAppUrlRaw)
  if (!expectedAppUrl || isPlaceholder(expectedAppUrlRaw)) {
    errors.push('targetConfig.expectedAppUrl must be a valid https:// staging origin')
  } else if (forbiddenAppHosts.has(expectedAppUrl.hostname.toLowerCase())) {
    errors.push(`targetConfig.expectedAppUrl (${expectedAppUrl.hostname}) matches a forbidden production host`)
  }

  // 3. Optional .vercel/project.json identity proof
  if (dotVercelProject) {
    if (dotVercelProject.projectId !== projectId) {
      errors.push(
        `.vercel/project.json projectId (${dotVercelProject.projectId ?? 'missing'}) does not match targetConfig.vercelProjectId (${projectId})`
      )
    }
    if (dotVercelProject.orgId !== orgId) {
      errors.push(
        `.vercel/project.json orgId (${dotVercelProject.orgId ?? 'missing'}) does not match targetConfig.vercelOrgId (${orgId})`
      )
    }
  }

  // 4. Optional Vercel REST API GET /v9/projects/{id} proof (unlinked + clean env)
  if (vercelProjectPayload) {
    if (vercelProjectPayload.id !== projectId) {
      errors.push(
        `Vercel API project id (${vercelProjectPayload.id ?? 'missing'}) does not match targetConfig.vercelProjectId (${projectId})`
      )
    }
    const apiName = String(vercelProjectPayload.name ?? '').trim()
    if (apiName && forbiddenProjectNames.has(apiName.toLowerCase())) {
      errors.push(`Vercel API project name ("${apiName}") matches a forbidden production project name`)
    } else if (projectName && apiName && apiName !== projectName) {
      errors.push(`Vercel API project name ("${apiName}") does not match targetConfig.vercelProjectName ("${projectName}")`)
    }
    if (requireUnlinkedGitRepo && vercelProjectPayload.link) {
      const linkDesc = `${vercelProjectPayload.link.type ?? 'git'}:${vercelProjectPayload.link.repo ?? 'linked'}`
      errors.push(
        `Target Vercel project is Git-linked (${linkDesc}). Staging project must remain unlinked to prevent branch pushes or inherited repo settings.`
      )
    }
    if (Array.isArray(vercelProjectPayload.env)) {
      const allowRealEmail = String(envMap.STAGING_ALLOW_REAL_EMAIL ?? '').trim().toLowerCase() === 'true'
      const allowGoogleSync = String(envMap.STAGING_ALLOW_GOOGLE_SYNC ?? '').trim().toLowerCase() === 'true'
      for (const entry of vercelProjectPayload.env) {
        const key = String(entry?.key ?? '').trim()
        const val = String(entry?.value ?? '').trim()
        const valLower = val.toLowerCase()
        if (key === 'GMAIL_APP_PASSWORD' && !allowRealEmail) {
          errors.push('Target Vercel project contains GMAIL_APP_PASSWORD without STAGING_ALLOW_REAL_EMAIL=true')
        }
        if (GOOGLE_CREDENTIAL_KEYS.includes(key) && !allowGoogleSync) {
          errors.push(`Target Vercel project contains ${key} without STAGING_ALLOW_GOOGLE_SYNC=true`)
        }
        if (key === 'GMAIL_USER' && PROD_EMAILS.has(valLower)) {
          errors.push('Target Vercel project GMAIL_USER references production email account')
        }
        if (val && [...forbiddenSupabaseRefs].some((ref) => valLower.includes(ref))) {
          errors.push(`Target Vercel project env "${key}" references a forbidden production Supabase ref`)
        }
        if (val && [...forbiddenAppHosts].some((host) => valLower.includes(host))) {
          errors.push(`Target Vercel project env "${key}" references a forbidden production app host`)
        }
        if (key.startsWith('GOOGLE_') && val && PROD_GOOGLE_IDS.has(val)) {
          errors.push(`Target Vercel project env "${key}" references a production Google Drive/Sheets ID`)
        }
      }
    }
  }

  // 5. Local staging env isolation & exact backend identity proof
  for (const forbiddenDotEnvKey of ['VERCEL_TOKEN', 'VERCEL_ORG_ID', 'VERCEL_PROJECT_ID']) {
    if (String(envMap[forbiddenDotEnvKey] ?? '').trim()) {
      errors.push(`${forbiddenDotEnvKey} must not be stored in staging dotenv file (supply operator auth via shell env only)`)
    }
  }

  const rawAppEnv = String(envMap.APP_ENV ?? '').trim().toLowerCase()
  const rawPublicAppEnv = String(envMap.NEXT_PUBLIC_APP_ENV ?? '').trim().toLowerCase()
  if (rawAppEnv !== 'staging') {
    errors.push(`APP_ENV must be strictly "staging" (got "${rawAppEnv || 'unset'}")`)
  }
  if (rawPublicAppEnv !== 'staging') {
    errors.push(`NEXT_PUBLIC_APP_ENV must be strictly "staging" (got "${rawPublicAppEnv || 'unset'}")`)
  }

  const sbUrl = parseHttpsUrl(envMap.NEXT_PUBLIC_SUPABASE_URL)
  if (!sbUrl || isPlaceholder(envMap.NEXT_PUBLIC_SUPABASE_URL)) {
    errors.push('NEXT_PUBLIC_SUPABASE_URL must be a valid non-placeholder https:// URL')
  } else {
    const host = sbUrl.hostname.toLowerCase()
    if ([...forbiddenSupabaseRefs].some((ref) => host.includes(ref))) {
      errors.push(`NEXT_PUBLIC_SUPABASE_URL points to forbidden production host (${host})`)
    }
    const hostRef = host.match(/^([a-z0-9-]+)\.supabase\.(co|in)$/)?.[1] ?? null
    if (!hostRef) {
      errors.push(`NEXT_PUBLIC_SUPABASE_URL (${host}) must target a hosted *.supabase.co or *.supabase.in staging project`)
    } else if (expectedSupabaseRef && !isPlaceholder(expectedSupabaseRef) && hostRef !== expectedSupabaseRef) {
      errors.push(
        `NEXT_PUBLIC_SUPABASE_URL ref (${hostRef}) does not match targetConfig.expectedSupabaseRef (${expectedSupabaseRef})`
      )
    }
  }

  for (const key of ['NEXT_PUBLIC_SUPABASE_ANON_KEY', 'SUPABASE_SERVICE_ROLE_KEY']) {
    const val = String(envMap[key] ?? '').trim()
    if (isPlaceholder(val) || val.length < 20) {
      errors.push(`${key} is missing, placeholder, or invalid`)
    } else {
      const jwtRef = extractJwtRef(val)
      if (jwtRef && forbiddenSupabaseRefs.has(jwtRef)) {
        errors.push(`${key} JWT ref belongs to a forbidden production Supabase project`)
      } else if (jwtRef && expectedSupabaseRef && !isPlaceholder(expectedSupabaseRef) && jwtRef !== expectedSupabaseRef) {
        errors.push(`${key} JWT ref (${jwtRef}) does not match targetConfig.expectedSupabaseRef (${expectedSupabaseRef})`)
      }
    }
  }

  const envAppUrl = parseHttpsUrl(envMap.NEXT_PUBLIC_APP_URL)
  if (!envAppUrl || isPlaceholder(envMap.NEXT_PUBLIC_APP_URL)) {
    errors.push('NEXT_PUBLIC_APP_URL must be a valid non-placeholder https:// staging URL')
  } else {
    if (forbiddenAppHosts.has(envAppUrl.hostname.toLowerCase())) {
      errors.push(`NEXT_PUBLIC_APP_URL points to forbidden production host (${envAppUrl.hostname})`)
    }
    if (expectedAppUrl && envAppUrl.origin.toLowerCase() !== expectedAppUrl.origin.toLowerCase()) {
      errors.push(
        `NEXT_PUBLIC_APP_URL origin (${envAppUrl.origin}) does not match targetConfig.expectedAppUrl (${expectedAppUrl.origin})`
      )
    }
  }

  if (String(envMap.STAGING_DISABLE_CRONS ?? '').trim().toLowerCase() !== 'true') {
    errors.push('STAGING_DISABLE_CRONS must be strictly "true" for hosted staging deployments')
  }
  for (const secretKey of ['CRON_SECRET', 'FILE_ACCESS_SECRET']) {
    const val = String(envMap[secretKey] ?? '').trim()
    if (isPlaceholder(val) || val.length < 16) {
      errors.push(`${secretKey} must be a non-placeholder staging secret (>= 16 chars)`)
    }
  }

  const gmailUser = String(envMap.GMAIL_USER ?? '').trim().toLowerCase()
  if (gmailUser && PROD_EMAILS.has(gmailUser)) {
    errors.push('GMAIL_USER must not use production account (svr.tuition.official@gmail.com) in staging')
  }
  if (String(envMap.GMAIL_APP_PASSWORD ?? '').trim() && String(envMap.STAGING_ALLOW_REAL_EMAIL ?? '').trim().toLowerCase() !== 'true') {
    errors.push('GMAIL_APP_PASSWORD must not be present in staging unless STAGING_ALLOW_REAL_EMAIL=true')
  }
  if (String(envMap.STAGING_ALLOW_GOOGLE_SYNC ?? '').trim().toLowerCase() !== 'true') {
    for (const gKey of GOOGLE_CREDENTIAL_KEYS) {
      if (String(envMap[gKey] ?? '').trim()) {
        errors.push(`${gKey} must not be present in staging unless STAGING_ALLOW_GOOGLE_SYNC=true`)
      }
    }
  }
  for (const [k, v] of Object.entries(envMap)) {
    if (k.startsWith('GOOGLE_') && v && PROD_GOOGLE_IDS.has(v.trim())) {
      errors.push(`${k} references a production Google Drive/Sheets resource`)
    }
  }

  for (const flag of [
    'STAGING_ALLOW_REAL_EMAIL',
    'STAGING_ALLOW_REAL_PUSH',
    'STAGING_ALLOW_REAL_WHATSAPP',
    'NEXT_PUBLIC_STAGING_ALLOW_REAL_WHATSAPP',
    'STAGING_ALLOW_GOOGLE_SYNC',
    'STAGING_ALLOW_AI',
  ]) {
    if (String(envMap[flag] ?? '').trim().toLowerCase() === 'true') {
      warnings.push(`${flag}=true (real outbound side effects enabled in staging)`)
    }
  }

  // 6. Explicit empty crons check in vercel.staging.json and prebuilt output config
  if (requireEmptyCrons) {
    if (!localConfig || typeof localConfig !== 'object') {
      errors.push('Missing staging Vercel config (vercel.staging.json) required to suppress production crons')
    } else if (!Array.isArray(localConfig.crons) || localConfig.crons.length !== 0) {
      errors.push('vercel.staging.json must explicitly set "crons": [] so staging never registers scheduled cron jobs')
    }
    if (buildOutputConfig && typeof buildOutputConfig === 'object') {
      const outCrons = buildOutputConfig.crons
      if (Array.isArray(outCrons) && outCrons.length > 0) {
        errors.push(
          `.vercel/output/config.json contains ${outCrons.length} cron job(s); refusing to deploy prebuilt staging artifact`
        )
      }
    }
  }

  return {
    ok: errors.length === 0,
    errors,
    warnings,
  }
}

/**
 * Verifies no conflicting local or parent-root .vercel/project.json binding exists,
 * and optionally creates a new staging binding atomically with flag "wx" so an
 * existing binding can NEVER be overwritten.
 *
 * @param {{
 *   cwd: string,
 *   targetConfig: { vercelProjectId: string, vercelOrgId: string },
 *   allowCreate?: boolean,
 *   checkParent?: boolean,
 * }} params
 */
export function ensureSafeProjectBinding({ cwd, targetConfig, allowCreate = false, checkParent = true }) {
  const localBindingPath = path.join(cwd, '.vercel', 'project.json')
  const parentDir = path.dirname(cwd)
  const parentBindingPath = path.join(parentDir, '.vercel', 'project.json')

  if (checkParent && parentDir !== cwd && fs.existsSync(parentBindingPath)) {
    const parentJson = JSON.parse(fs.readFileSync(parentBindingPath, 'utf8'))
    if (parentJson.projectId !== targetConfig.vercelProjectId || parentJson.orgId !== targetConfig.vercelOrgId) {
      return {
        ok: false,
        action: 'blocked-parent-binding',
        error: `Existing parent .vercel/project.json (${parentBindingPath}) targets a different project (${parentJson.projectId ?? 'unknown'}); refusing to shadow or overwrite it.`,
      }
    }
  }

  if (fs.existsSync(localBindingPath)) {
    const localJson = JSON.parse(fs.readFileSync(localBindingPath, 'utf8'))
    if (localJson.projectId !== targetConfig.vercelProjectId || localJson.orgId !== targetConfig.vercelOrgId) {
      return {
        ok: false,
        action: 'blocked-existing-binding',
        error: `Existing local .vercel/project.json (${localBindingPath}) targets a different project (${localJson.projectId ?? 'unknown'}); refusing to replace the existing binding.`,
      }
    }
    return { ok: true, action: 'reused-verified', path: localBindingPath }
  }

  if (!allowCreate) {
    return { ok: true, action: 'absent-dry-run', path: localBindingPath }
  }

  fs.mkdirSync(path.dirname(localBindingPath), { recursive: true })
  fs.writeFileSync(
    localBindingPath,
    JSON.stringify({ projectId: targetConfig.vercelProjectId, orgId: targetConfig.vercelOrgId }, null, 2),
    { flag: 'wx' }
  )
  return { ok: true, action: 'created-exclusive', path: localBindingPath }
}

/**
 * Builds an isolated child-process env containing ONLY safe system variables,
 * validated staging variables, and Vercel CLI target/auth variables.
 *
 * @param {Record<string, string>} envMap
 * @param {Record<string, string>} baseEnv
 * @param {{ projectId: string, orgId: string, token: string }} vercelAuth
 */
export function buildIsolatedBuildEnv(envMap, baseEnv, vercelAuth) {
  /** @type {Record<string, string>} */
  const out = {}
  for (const key of SAFE_SYSTEM_ENV_KEYS) {
    if (typeof baseEnv[key] === 'string') out[key] = baseEnv[key]
  }
  for (const [k, v] of Object.entries(envMap)) {
    if (typeof v === 'string') out[k] = v
  }
  out.VERCEL_PROJECT_ID = vercelAuth.projectId
  out.VERCEL_ORG_ID = vercelAuth.orgId
  out.VERCEL_TOKEN = vercelAuth.token
  return out
}

function readJsonOrNull(filePath) {
  const abs = path.resolve(process.cwd(), filePath)
  if (!fs.existsSync(abs)) return { exists: false, data: null, abs }
  return { exists: true, data: JSON.parse(fs.readFileSync(abs, 'utf8')), abs }
}

function printHelp() {
  console.log(
    [
      'Usage: node scripts/deploy-staging-vercel.mjs [options]',
      '',
      'Safe default (--dry-run): validates staging target config, env isolation,',
      'vercel.staging.json (crons: []), optional .vercel/project.json, optional',
      'Vercel API project JSON, and optional .vercel/output/config.json without',
      'calling network APIs or deploying.',
      '',
      'Options:',
      '  --target <file>                  Staging target JSON (default: staging.target.json)',
      '  --env-file <file>                Staging dotenv file (default: .env.staging.local)',
      '  --local-config <file>            Vercel staging config (default: vercel.staging.json)',
      '  --project-json <file>            Optional .vercel/project.json to verify',
      '  --vercel-project-api-json <file> Optional saved GET /v9/projects/{id} JSON',
      '  --build-output-config <file>     Optional .vercel/output/config.json to verify',
      '  --vercel-bin <path>              Existing Vercel CLI binary (never auto-installed)',
      '  --dry-run                        Validate only (default)',
      '  --remote-build                   Build remotely on Vercel Linux builders (avoids Windows symlink EPERM and uses Vercel Sensitive env vars)',
      '  --execute                        Build & deploy to unlinked staging project',
      `  --confirm ${DEPLOY_CONFIRMATION}  Required with --execute`,
    ].join('\n')
  )
}

function runVercelCli(vercelBin, argv, options) {
  for (const a of argv) {
    if (!SAFE_CLI_PATH_RE.test(a)) {
      throw new Error(`Refusing unsafe Vercel CLI argument: ${a}`)
    }
  }
  const lower = vercelBin.toLowerCase()
  if (process.platform === 'win32' && (lower.endsWith('.cmd') || lower.endsWith('.bat'))) {
    if (!SAFE_CLI_PATH_RE.test(vercelBin)) {
      throw new Error(`Refusing unsafe Vercel CLI path: ${vercelBin}`)
    }
    return execFileSync(process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', vercelBin, ...argv], options)
  }
  return execFileSync(vercelBin, argv, options)
}

async function fetchVercelProjectMetadata(projectId, orgId, token) {
  const qs = orgId.startsWith('team_') ? `?teamId=${encodeURIComponent(orgId)}` : ''
  const res = await fetch(`https://api.vercel.com/v9/projects/${encodeURIComponent(projectId)}${qs}`, {
    headers: { Authorization: `Bearer ${token}` },
    signal: AbortSignal.timeout(15000),
  })
  if (!res.ok) {
    throw new Error(`Vercel API GET /v9/projects/${projectId} returned HTTP ${res.status}`)
  }
  return await res.json()
}

async function main() {
  const args = parseArgs(process.argv.slice(2))
  if (args.help) {
    printHelp()
    return
  }

  const targetRes = readJsonOrNull(args.targetFile)
  const localConfigRes = readJsonOrNull(args.localConfigFile)
  const envAbs = path.resolve(process.cwd(), args.envFile)
  const envMap = fs.existsSync(envAbs) ? parseDotEnv(fs.readFileSync(envAbs, 'utf8')) : {}
  const dotProjectPath = args.projectJsonFile || (fs.existsSync(path.resolve(process.cwd(), '.vercel/project.json')) ? '.vercel/project.json' : '')
  const dotProjectRes = dotProjectPath ? readJsonOrNull(dotProjectPath) : { exists: false, data: null }
  const apiProjectRes = args.vercelProjectApiJsonFile ? readJsonOrNull(args.vercelProjectApiJsonFile) : { exists: false, data: null }
  const buildOutputRes = args.buildOutputConfigFile ? readJsonOrNull(args.buildOutputConfigFile) : { exists: false, data: null }

  const cliArgs = buildVercelStagingArgs({ localConfigPath: args.localConfigFile })

  if (args.execute && args.confirm !== DEPLOY_CONFIRMATION) {
    console.log(
      JSON.stringify(
        {
          ok: false,
          mode: 'execute',
          errors: [`--execute requires exact --confirm ${DEPLOY_CONFIRMATION}`],
        },
        null,
        2
      )
    )
    process.exitCode = 1
    return
  }

  const initial = validateStagingTarget({
    targetConfig: targetRes.data,
    envMap,
    vercelProjectPayload: apiProjectRes.data,
    dotVercelProject: dotProjectRes.data,
    localConfig: localConfigRes.data,
    buildOutputConfig: buildOutputRes.data,
  })

  if (!targetRes.exists) initial.errors.unshift(`Staging target file not found: ${args.targetFile}`)
  if (!fs.existsSync(envAbs)) initial.errors.unshift(`Staging env file not found: ${args.envFile}`)
  if (args.projectJsonFile && !dotProjectRes.exists) initial.errors.unshift(`Project JSON not found: ${args.projectJsonFile}`)
  if (args.vercelProjectApiJsonFile && !apiProjectRes.exists) {
    initial.errors.unshift(`Vercel project API JSON not found: ${args.vercelProjectApiJsonFile}`)
  }
  if (args.buildOutputConfigFile && !buildOutputRes.exists) {
    initial.errors.unshift(`Build output config not found: ${args.buildOutputConfigFile}`)
  }

  // Verify existing local/parent .vercel/project.json bindings can never be overwritten
  const bindingPreview = targetRes.exists && targetRes.data && PROJECT_ID_RE.test(String(targetRes.data.vercelProjectId ?? ''))
    ? ensureSafeProjectBinding({ cwd: process.cwd(), targetConfig: targetRes.data, allowCreate: false, checkParent: true })
    : { ok: true, action: 'skipped' }
  if (!bindingPreview.ok && bindingPreview.error) {
    initial.errors.push(bindingPreview.error)
  }

  const ok = initial.errors.length === 0
  if (!args.execute || !ok) {
    const plannedCommands = args.remoteBuild
      ? [`${args.vercelBin} ${cliArgs.remoteDeployArgs.join(' ')}`]
      : [
          `${args.vercelBin} ${cliArgs.buildArgs.join(' ')}`,
          `${args.vercelBin} ${cliArgs.deployArgs.join(' ')}`,
        ]
    console.log(
      JSON.stringify(
        {
          ok,
          mode: args.execute ? 'execute' : 'dry-run',
          buildMode: args.remoteBuild ? 'remote' : 'prebuilt',
          plannedCommands,
          authMode: 'VERCEL_TOKEN env var (never passed in CLI argv)',
          warnings: initial.warnings,
          errors: initial.errors,
        },
        null,
        2
      )
    )
    if (!ok) process.exitCode = 1
    return
  }

  const token = String(process.env.VERCEL_TOKEN ?? '').trim()
  if (!token) {
    console.log(
      JSON.stringify(
        {
          ok: false,
          mode: 'execute',
          errors: ['VERCEL_TOKEN environment variable is required for --execute (never pass tokens as CLI flags)'],
        },
        null,
        2
      )
    )
    process.exitCode = 1
    return
  }

  // Live API identity proof: verify unlinked project & clean env BEFORE writing .vercel/project.json or building
  const target = targetRes.data
  const liveProject = await fetchVercelProjectMetadata(target.vercelProjectId, target.vercelOrgId, token)
  const liveCheck = validateStagingTarget({
    targetConfig: target,
    envMap,
    vercelProjectPayload: liveProject,
    dotVercelProject: dotProjectRes.data,
    localConfig: localConfigRes.data,
    buildOutputConfig: null,
  })
  if (!liveCheck.ok) {
    console.log(JSON.stringify({ ok: false, mode: 'execute', errors: liveCheck.errors, warnings: liveCheck.warnings }, null, 2))
    process.exitCode = 1
    return
  }

  // Verify existing Vercel CLI binary (never auto-install)
  try {
    runVercelCli(args.vercelBin, ['--version'], { stdio: 'ignore' })
  } catch {
    console.log(
      JSON.stringify(
        {
          ok: false,
          mode: 'execute',
          errors: [`Vercel CLI binary "${args.vercelBin}" not found. Install Vercel CLI manually or pass --vercel-bin.`],
        },
        null,
        2
      )
    )
    process.exitCode = 1
    return
  }

  // Exclusively create .vercel/project.json ONLY if no binding exists (never replaces existing bindings)
  const bindingRes = ensureSafeProjectBinding({
    cwd: process.cwd(),
    targetConfig: target,
    allowCreate: true,
    checkParent: true,
  })
  if (!bindingRes.ok) {
    console.log(JSON.stringify({ ok: false, mode: 'execute', errors: [bindingRes.error] }, null, 2))
    process.exitCode = 1
    return
  }
  const vercelDir = path.resolve(process.cwd(), '.vercel')

  const childEnv = buildIsolatedBuildEnv(envMap, /** @type {Record<string, string>} */ (process.env), {
    projectId: target.vercelProjectId,
    orgId: target.vercelOrgId,
    token,
  })

  if (args.remoteBuild) {
    // Remote Linux build on Vercel: avoids Windows symlink EPERM in vercel CLI builders
    // and uses Vercel's real encrypted/sensitive env vars (not pulled [SENSITIVE] placeholders).
    runVercelCli(args.vercelBin, cliArgs.remoteDeployArgs, { stdio: 'inherit', env: childEnv })
    return
  }

  // Step 1: Build locally with staging config (crons: [])
  runVercelCli(args.vercelBin, cliArgs.buildArgs, { stdio: 'inherit', env: childEnv })

  // Step 2: Verify prebuilt output config contains zero crons before deploy
  const outputConfigPath = path.join(vercelDir, 'output', 'config.json')
  if (!fs.existsSync(outputConfigPath)) {
    throw new Error('Missing .vercel/output/config.json after vercel build; aborting prebuilt deploy')
  }
  const outputConfig = JSON.parse(fs.readFileSync(outputConfigPath, 'utf8'))
  const postBuildCheck = validateStagingTarget({
    targetConfig: target,
    envMap,
    vercelProjectPayload: liveProject,
    dotVercelProject: { projectId: target.vercelProjectId, orgId: target.vercelOrgId },
    localConfig: localConfigRes.data,
    buildOutputConfig: outputConfig,
  })
  if (!postBuildCheck.ok) {
    console.log(JSON.stringify({ ok: false, mode: 'execute', errors: postBuildCheck.errors }, null, 2))
    process.exitCode = 1
    return
  }

  // Step 3: Deploy prebuilt artifact to verified unlinked staging project
  runVercelCli(args.vercelBin, cliArgs.deployArgs, { stdio: 'inherit', env: childEnv })
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith('deploy-staging-vercel.mjs')) {
  main().catch((err) => {
    console.error(JSON.stringify({ ok: false, errors: [err instanceof Error ? err.message : String(err)] }))
    process.exitCode = 1
  })
}
