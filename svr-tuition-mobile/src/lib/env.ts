export const ENV = {
  supabaseUrl: process.env.EXPO_PUBLIC_SUPABASE_URL ?? '',
  supabaseAnonKey: process.env.EXPO_PUBLIC_SUPABASE_ANON_KEY ?? '',
  apiUrl: (process.env.EXPO_PUBLIC_API_URL ?? 'https://svr-tuition.vercel.app').replace(/\/$/, ''),
}

export const isSupabaseConfigured = () =>
  ENV.supabaseUrl.startsWith('http') && ENV.supabaseAnonKey.length > 20 && ENV.supabaseAnonKey !== 'your_anon_key_here'
