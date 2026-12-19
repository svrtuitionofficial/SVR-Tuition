import fs from 'node:fs'
import path from 'node:path'

const PROD_SUPABASE_REFS = ['vgdlqzytxbgphqfkqfyl']
const PROD_APP_HOSTS = ['svr-tuition.vercel.app', 'www.svr-tuition.vercel.app']
const PROD_EMAILS = new Set(['svr.tuition.official@gmail.com'])
const GOOGLE_CREDENTIAL_KEYS = [
  'GOOGLE_SERVICE_ACCOUNT_EMAIL',
  'GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY',
  'GOOGLE_DRIVE_OAUTH_CLIENT_ID',
  'GOOGLE_DRIVE_OAUTH_CLIENT_SECRET',
  'GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN',
]
const PROD_GOOGLE_IDS = new Set([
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

const LOOPBACK_HOSTS = new Set(['localhost', '127.0.0.1', '0.0.0.0', '[::1]', '::1'])
const PLACEHOLDER_RE = /^(|your[_-].*|replace[_-].*|placeholder.*|<.*>|changeme.*)$/i

function parseArgs(argv) {
  let envFile = null
  let ping = false
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--env-file' && argv[i + 1]) {
      envFile = argv[++i]
    } else if (argv[i] === '--ping') {
      ping = true
    }
  }
  return { envFile, ping }
}

function parseDotEnv(content) {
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

function isPlaceholder(v) {
  const s = (v ?? '').trim()
  return !s || PLACEHOLDER_RE.test(s) || /YOUR-STAGING-PROJECT-REF|replace_with_|your_anon_key_here/i.test(s)
}

function parseUrl(raw) {
  try {
    const u = new URL((raw ?? '').trim())
    return u.protocol === 'http:' || u.protocol === 'https:' ? u : null
  } catch {
    return null
  }
}

function extractJwtRef(token) {
  const parts = (token ?? '').trim().split('.')
  if (parts.length !== 3 || !parts.every((p) => /^[A-Za-z0-9_-]+$/.test(p))) return null
  try {
    const claims = JSON.parse(Buffer.from(parts[1].replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8'))
    return typeof claims.ref === 'string' && claims.ref.trim() ? claims.ref.trim().toLowerCase() : null
  } catch {
    return null
  }
}

async function main() {
  const { envFile, ping } = parseArgs(process.argv.slice(2))
  let env = { ...process.env }

  if (envFile) {
    const resolved = path.resolve(process.cwd(), envFile)
    if (!fs.existsSync(resolved)) {
      console.error(`Staging env file not found: ${resolved}`)
      process.exit(1)
    }
    env = { ...env, ...parseDotEnv(fs.readFileSync(resolved, 'utf8')) }
  }

  const errors = []
  const warnings = []

  const rawAppEnv = (env.APP_ENV || '').trim().toLowerCase()
  const rawPublicAppEnv = (env.NEXT_PUBLIC_APP_ENV || '').trim().toLowerCase()
  const validNames = new Set(['production', 'prod', 'staging', 'stage', 'preview', 'development', 'dev', 'test'])
  if (rawAppEnv && !validNames.has(rawAppEnv)) {
    errors.push(`Unrecognized APP_ENV "${rawAppEnv}"`)
  }
  if (rawPublicAppEnv && !validNames.has(rawPublicAppEnv)) {
    errors.push(`Unrecognized NEXT_PUBLIC_APP_ENV "${rawPublicAppEnv}"`)
  }

  const appEnv = (rawAppEnv || rawPublicAppEnv || (env.VERCEL_ENV === 'preview' ? 'staging' : '')).trim().toLowerCase()
  if (appEnv !== 'staging' && appEnv !== 'stage' && appEnv !== 'preview') {
    errors.push(`APP_ENV / NEXT_PUBLIC_APP_ENV must resolve to "staging" (got "${appEnv || 'unset'}")`)
  }
  if (rawAppEnv && rawPublicAppEnv && rawAppEnv !== rawPublicAppEnv) {
    errors.push(`Conflicting APP_ENV ("${rawAppEnv}") and NEXT_PUBLIC_APP_ENV ("${rawPublicAppEnv}")`)
  }

  const allowLocal = (env.STAGING_ALLOW_LOCAL_ORIGIN || '').trim().toLowerCase() === 'true'
  const supabaseUrl = parseUrl(env.NEXT_PUBLIC_SUPABASE_URL)
  if (!supabaseUrl || isPlaceholder(env.NEXT_PUBLIC_SUPABASE_URL)) {
    errors.push('NEXT_PUBLIC_SUPABASE_URL is missing or placeholder')
  } else {
    if (PROD_SUPABASE_REFS.some((ref) => supabaseUrl.hostname.toLowerCase().includes(ref))) {
      errors.push(`NEXT_PUBLIC_SUPABASE_URL points to production host (${supabaseUrl.hostname})`)
    }
    if (supabaseUrl.protocol !== 'https:' && !LOOPBACK_HOSTS.has(supabaseUrl.hostname.toLowerCase())) {
      errors.push(`NEXT_PUBLIC_SUPABASE_URL must use https:// (got ${supabaseUrl.protocol})`)
    }
  }

  const expectedRef = supabaseUrl ? (supabaseUrl.hostname.toLowerCase().match(/^([a-z0-9-]+)\.supabase\.(co|in)$/)?.[1] ?? null) : null
  for (const key of ['NEXT_PUBLIC_SUPABASE_ANON_KEY', 'SUPABASE_SERVICE_ROLE_KEY']) {
    const val = (env[key] || '').trim()
    if (isPlaceholder(val) || val.length < 20) {
      errors.push(`${key} is missing, placeholder, or invalid`)
    } else {
      const ref = extractJwtRef(val)
      if (ref && PROD_SUPABASE_REFS.includes(ref)) {
        errors.push(`${key} belongs to the production Supabase project`)
      } else if (ref && expectedRef && ref !== expectedRef) {
        errors.push(`${key} project ref does not match NEXT_PUBLIC_SUPABASE_URL`)
      }
    }
  }

  const gmailUser = (env.GMAIL_USER || '').trim().toLowerCase()
  if (gmailUser && PROD_EMAILS.has(gmailUser)) {
    errors.push('GMAIL_USER must not use production account (svr.tuition.official@gmail.com) in staging')
  }
  if ((env.GMAIL_APP_PASSWORD || '').trim() && (env.STAGING_ALLOW_REAL_EMAIL || '').trim().toLowerCase() !== 'true') {
    errors.push('GMAIL_APP_PASSWORD must not be present in staging unless STAGING_ALLOW_REAL_EMAIL=true')
  }
  if ((env.STAGING_ALLOW_GOOGLE_SYNC || '').trim().toLowerCase() !== 'true') {
    for (const gKey of GOOGLE_CREDENTIAL_KEYS) {
      if ((env[gKey] || '').trim()) {
        errors.push(`${gKey} must not be present in staging unless STAGING_ALLOW_GOOGLE_SYNC=true`)
      }
    }
  }

  const appUrl = parseUrl(env.NEXT_PUBLIC_APP_URL)
  if (!appUrl || isPlaceholder(env.NEXT_PUBLIC_APP_URL)) {
    errors.push('NEXT_PUBLIC_APP_URL is missing or placeholder')
  } else {
    if (PROD_APP_HOSTS.includes(appUrl.hostname.toLowerCase())) {
      errors.push(`NEXT_PUBLIC_APP_URL points to production host (${appUrl.hostname})`)
    }
    if (LOOPBACK_HOSTS.has(appUrl.hostname.toLowerCase()) && !allowLocal) {
      errors.push('NEXT_PUBLIC_APP_URL is loopback without STAGING_ALLOW_LOCAL_ORIGIN=true')
    }
  }

  for (const secretKey of ['CRON_SECRET', 'FILE_ACCESS_SECRET']) {
    const val = (env[secretKey] || '').trim()
    if (isPlaceholder(val) || val.length < 16) {
      errors.push(`${secretKey} must be configured (>= 16 chars)`)
    }
  }

  for (const [k, v] of Object.entries(env)) {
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
    if ((env[flag] || '').trim().toLowerCase() === 'true') {
      warnings.push(`${flag}=true (real outbound side effects enabled for staging)`)
    }
  }

  if (errors.length === 0 && ping && supabaseUrl) {
    try {
      const res = await fetch(`${supabaseUrl.origin}/auth/v1/health`, { signal: AbortSignal.timeout(8000) })
      if (!res.ok) {
        errors.push(`Staging Supabase auth health check failed with HTTP ${res.status}`)
      }
    } catch (err) {
      errors.push(`Staging Supabase unreachable: ${err instanceof Error ? err.message : String(err)}`)
    }
  }

  const summary = {
    ok: errors.length === 0,
    appEnv: appEnv || 'unset',
    supabaseHost: supabaseUrl ? supabaseUrl.hostname : null,
    appHost: appUrl ? appUrl.hostname : null,
    sandboxed: {
      email: (env.STAGING_ALLOW_REAL_EMAIL || '').toLowerCase() !== 'true',
      push: (env.STAGING_ALLOW_REAL_PUSH || '').toLowerCase() !== 'true',
      whatsapp:
        (env.STAGING_ALLOW_REAL_WHATSAPP || '').toLowerCase() !== 'true' &&
        (env.NEXT_PUBLIC_STAGING_ALLOW_REAL_WHATSAPP || '').toLowerCase() !== 'true',
      googleSync: (env.STAGING_ALLOW_GOOGLE_SYNC || '').toLowerCase() === 'true',
      ai: (env.STAGING_ALLOW_AI || '').toLowerCase() === 'true',
    },
    warnings,
    errors,
  }

  console.log(JSON.stringify(summary, null, 2))
  if (errors.length > 0) {
    process.exitCode = 1
  }
}

await main()
