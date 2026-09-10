import 'react-native-url-polyfill/auto'
import AsyncStorage from '@react-native-async-storage/async-storage'
import { createClient } from '@supabase/supabase-js'
import { AppState } from 'react-native'
import type { Database } from '../types/database'
import { ENV } from './env'

// Same Supabase project as the web app. Cookie sessions become AsyncStorage sessions;
// PKCE so Google OAuth code can be exchanged natively after the deep link returns.
export const supabase = createClient<Database>(ENV.supabaseUrl || 'https://placeholder.supabase.co', ENV.supabaseAnonKey || 'placeholder', {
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
