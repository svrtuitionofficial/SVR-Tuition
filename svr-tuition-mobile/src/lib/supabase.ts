import 'react-native-url-polyfill/auto'
import AsyncStorage from '@react-native-async-storage/async-storage'
import { createClient } from '@supabase/supabase-js'
import { AppState } from 'react-native'
import type { Database } from '../types/database'
import { ENV } from './env'

// Same Supabase project as the web app. Cookie sessions become AsyncStorage sessions;
// PKCE so Google OAuth code can be exchanged natively after the deep link returns.
/**
 * Every Supabase query goes through fetch with no deadline: on a stalled 2G link a dashboard would spin forever.
 * 30 s cap for data/auth calls; storage object uploads/downloads are exempt (a 5 MB proof on 2G legitimately takes longer).
 */
const REQUEST_TIMEOUT_MS = 30000
const fetchWithTimeout: typeof fetch = (input, init) => {
  const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url
  if (url.includes('/storage/v1/object')) return fetch(input, init)
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(new Error('Request timed out')), REQUEST_TIMEOUT_MS)
  const upstream = init?.signal
  if (upstream) {
    if (upstream.aborted) controller.abort(upstream.reason)
    else upstream.addEventListener('abort', () => controller.abort(upstream.reason), { once: true })
  }
  return fetch(input, { ...init, signal: controller.signal }).finally(() => clearTimeout(timer))
}

export const supabase = createClient<Database>(ENV.supabaseUrl || 'https://placeholder.supabase.co', ENV.supabaseAnonKey || 'placeholder', {
  global: { fetch: fetchWithTimeout },
  auth: {
    storage: AsyncStorage,
    autoRefreshToken: true,
    persistSession: true,
    detectSessionInUrl: false,
    flowType: 'pkce',
  },
})

// Keep token refresh alive only while app is foregrounded (Supabase RN guidance).
AppState.addEventListener('change', (state) => {
  if (state === 'active') supabase.auth.startAutoRefresh()
  else supabase.auth.stopAutoRefresh()
})

export async function getAccessToken(): Promise<string | null> {
  const { data } = await supabase.auth.getSession()
  return data.session?.access_token ?? null
}
