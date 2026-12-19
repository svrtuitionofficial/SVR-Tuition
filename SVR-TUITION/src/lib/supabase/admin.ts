import { createClient } from '@supabase/supabase-js'
import type { Database } from '@/types/database'
import { assertStagingServerConfig, shouldEnforceFailClosedConfig } from '@/lib/staging-guard'

export function createAdminClient() {
  if (shouldEnforceFailClosedConfig()) {
    const check = assertStagingServerConfig()
    if (!check.ok) {
      console.error('[staging-guard] Failing closed in createAdminClient:', check.errors.join('; '))
      return null
    }
  }

  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY

  if (!supabaseUrl || !serviceRoleKey) {
    return null
  }

  return createClient<Database>(supabaseUrl, serviceRoleKey, {
    auth: {
      autoRefreshToken: false,
      persistSession: false,
    },
  })
}
