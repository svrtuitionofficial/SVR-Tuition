import { createBrowserClient } from '@supabase/ssr'
import { requireValidStagingClientConfig } from '@/lib/staging-guard'

let client: ReturnType<typeof createBrowserClient> | null = null

export function createClient() {
  requireValidStagingClientConfig()

  if (client) return client
  
  client = createBrowserClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true,
      },
    }
  )
  
  return client
}
