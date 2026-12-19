import { createServerClient } from '@supabase/ssr'
import { createClient as createSupabaseClient } from '@supabase/supabase-js'
import { cookies, headers } from 'next/headers'
import { assertStagingServerConfig, shouldEnforceFailClosedConfig } from '@/lib/staging-guard'

const AUTH_COOKIE_MAX_AGE = 60 * 60 * 24 * 180

/**
 * Native clients (the Flutter / React Native apps) have no cookie jar. They send the Supabase
 * access token as `Authorization: Bearer <jwt>`. Build a request-scoped client
 * that authenticates every PostgREST call with that token and makes
 * `auth.getUser()` / `auth.getSession()` resolve the same user, so existing
 * route handlers work unchanged.
 *
 * A rejected token resolves to a null session: it must never fall back to whatever cookie session the
 * request happens to carry.
 */
function createBearerClient(supabaseUrl: string, supabaseAnonKey: string, token: string) {
  const client = createSupabaseClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  })

  const originalGetUser = client.auth.getUser.bind(client.auth)
  client.auth.getUser = ((jwt?: string) => originalGetUser(jwt ?? token)) as typeof client.auth.getUser

  client.auth.getSession = (async () => {
    const { data, error } = await originalGetUser(token)
    if (error || !data.user) {
      return { data: { session: null }, error }
    }
    const session = {
      access_token: token,
      refresh_token: '',
      token_type: 'bearer',
      expires_in: 0,
      user: data.user,
    }
    return { data: { session }, error: null }
  }) as typeof client.auth.getSession

  return client as unknown as CookieClient
}

type CookieStore = Awaited<ReturnType<typeof cookies>>
type CookieClient = ReturnType<typeof createCookieClient>

export async function createClient() {
  if (shouldEnforceFailClosedConfig()) {
    const check = assertStagingServerConfig()
    if (!check.ok) {
      console.error('[staging-guard] Failing closed in createClient:', check.errors.join('; '))
      return null
    }
  }

  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
  const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY

  // Check if Supabase is configured
  if (!supabaseUrl || !supabaseAnonKey || !supabaseUrl.startsWith('http')) {
    return null
  }

  try {
    const headerStore = await headers()
    const authorization = headerStore.get('authorization') ?? headerStore.get('Authorization')
    const bearer = authorization?.match(/^Bearer\s+(.+)$/i)?.[1]?.trim()
    if (bearer) {
      return createBearerClient(supabaseUrl, supabaseAnonKey, bearer)
    }
  } catch {
    // headers() is unavailable outside a request scope (e.g. unstable_cache); fall through to cookies.
  }

  const cookieStore = await cookies()

  return createCookieClient(supabaseUrl, supabaseAnonKey, cookieStore)
}

function createCookieClient(supabaseUrl: string, supabaseAnonKey: string, cookieStore: CookieStore) {
  return createServerClient(
    supabaseUrl,
    supabaseAnonKey,
    {
      cookies: {
        getAll() {
          return cookieStore.getAll()
        },
        setAll(cookiesToSet) {
          try {
            cookiesToSet.forEach(({ name, value, options }) => {
              const persistentOptions = {
                ...options,
                maxAge: options?.maxAge ?? AUTH_COOKIE_MAX_AGE,
                path: options?.path ?? '/',
                sameSite: options?.sameSite ?? 'lax',
                secure: options?.secure ?? process.env.NODE_ENV === 'production',
              }

              cookieStore.set(name, value, persistentOptions)
            })
          } catch {
            // The `setAll` method was called from a Server Component.
            // This can be ignored if you have middleware refreshing
            // user sessions.
          }
        },
      },
    }
  )
}
