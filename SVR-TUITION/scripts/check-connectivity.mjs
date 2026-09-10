import nextEnv from '@next/env'
import { createClient } from '@supabase/supabase-js'
import { google } from 'googleapis'

const { loadEnvConfig } = nextEnv
loadEnvConfig(process.cwd())

const timeoutMs = 10000
const DEFAULT_GOOGLE_SHEETS_SPREADSHEET_ID = '1nCW3lRIBF8XOEIdp-whjW-pnUS-zA5RuesLyGG5z5Ok'

function withTimeout(promise, ms, label) {
  return Promise.race([
    promise,
    new Promise((_, reject) =>
      setTimeout(() => reject(new Error(`${label} timed out after ${ms}ms`)), ms)
    ),
  ])
}

function parseSupabaseRef(url) {
  if (!url) return ''
  try {
    const hostname = new URL(url).hostname
    return hostname.split('.')[0] ?? ''
  } catch {
    return ''
  }
}

async function checkSupabase() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY

  const result = {
    configured: Boolean(url && anonKey && serviceRoleKey),
    reachable: false,
    serviceQueryOk: false,
    projectRef: parseSupabaseRef(url),
    message: '',
  }

  if (!url || !anonKey || !serviceRoleKey) {
    const missing = []
    if (!url) missing.push('NEXT_PUBLIC_SUPABASE_URL')
    if (!anonKey) missing.push('NEXT_PUBLIC_SUPABASE_ANON_KEY')
    if (!serviceRoleKey) missing.push('SUPABASE_SERVICE_ROLE_KEY')
    result.message = `Missing ${missing.join(', ')}`
    return result
  }

  try {
    const healthRes = await withTimeout(
      fetch(`${url}/auth/v1/health`),
      timeoutMs,
      'Supabase health check'
    )
    result.reachable = healthRes.ok
  } catch (error) {
    result.message = error instanceof Error ? error.message : String(error)
    return result
  }

  try {
    const supabase = createClient(url, serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    })
    const { error } = await withTimeout(
      supabase.from('profiles').select('id').limit(1),
      timeoutMs,
      'Supabase service query'
    )

    if (error) {
      result.message = error.message
      return result
    }

    result.serviceQueryOk = true
    result.message = 'Supabase connectivity OK'
    return result
  } catch (error) {
    result.message = error instanceof Error ? error.message : String(error)
    return result
  }
}

async function checkGoogleSheets() {
  const email = process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL
  const rawKey = process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY ?? ''
  const key = rawKey.replace(/\\n/g, '\n')
  const spreadsheetId = process.env.GOOGLE_SHEETS_SPREADSHEET_ID || DEFAULT_GOOGLE_SHEETS_SPREADSHEET_ID

  const result = {
    configured: Boolean(email && key && spreadsheetId),
    reachable: false,
    spreadsheetTitle: '',
    message: '',
  }

  if (!email || !key || !spreadsheetId) {
    const missing = []
    if (!email) missing.push('GOOGLE_SERVICE_ACCOUNT_EMAIL')
    if (!key) missing.push('GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY')
    if (!spreadsheetId) missing.push('GOOGLE_SHEETS_SPREADSHEET_ID')
    result.message = `Missing ${missing.join(', ')}`
    return result
  }

  try {
    const auth = new google.auth.JWT({
      email,
      key,
      scopes: ['https://www.googleapis.com/auth/spreadsheets'],
    })
    const sheets = google.sheets({ version: 'v4', auth })
    const res = await withTimeout(
      sheets.spreadsheets.get({
        spreadsheetId,
        includeGridData: false,
      }),
      timeoutMs,
      'Google Sheets metadata check'
    )

    result.reachable = true
    result.spreadsheetTitle = res.data.properties?.title ?? ''
    result.message = 'Google Sheets connectivity OK'
    return result
  } catch (error) {
    result.message = error instanceof Error ? error.message : String(error)
    return result
  }
}

async function main() {
  console.log('Checking integration connectivity...')

  const [supabase, googleSheets] = await Promise.all([
    checkSupabase(),
    checkGoogleSheets(),
  ])

  const summary = {
    supabase,
    googleSheets,
  }

  console.log(JSON.stringify(summary, null, 2))

  const ok = supabase.reachable && supabase.serviceQueryOk && googleSheets.reachable
  if (!ok) {
    process.exitCode = 1
  }
}

await main()