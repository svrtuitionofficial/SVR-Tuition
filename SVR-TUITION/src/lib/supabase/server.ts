import { createServerClient } from '@supabase/ssr'
import { cookies, headers } from 'next/headers'

const AUTH_COOKIE_MAX_AGE = 60 * 60 * 24 * 180

type CookieStore = Awaited<ReturnType<typeof cookies>>

export async function createClient() {
  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
  const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY

  // Check if Supabase is configured
  if (!supabaseUrl || !supabaseAnonKey || !supabaseUrl.startsWith('http')) {
    return null
  }

  let authHeader: string | null = null
  try {
    const headerStore = await headers()
    authHeader = headerStore.get('authorization') ?? headerStore.get('Authorization')
  } catch {
    // headers() may throw if called outside request context
  }
  const bearerToken = authHeader?.replace(/^Bearer\s+/i, '').trim()

  const cookieStore = await cookies()

  const client = createServerClient(
    supabaseUrl,
    supabaseAnonKey,
    {
      global: {
        headers: authHeader ? { Authorization: authHeader } : undefined,
      },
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
          }
        },
      },
    }
  )

  // If a Bearer token was provided in Authorization header, ensure getUser & getSession resolve it
  if (bearerToken) {
    const originalGetUser = client.auth.getUser.bind(client.auth)
    client.auth.getUser = async (jwt?: string) => {
      return originalGetUser(jwt || bearerToken)
    }

    const originalGetSession = client.auth.getSession.bind(client.auth)
    client.auth.getSession = async () => {
      const { data, error } = await originalGetUser(bearerToken)
      if (error || !data?.user) {
        return originalGetSession()
      }
      return {
        data: {
          session: {
            access_token: bearerToken,
            token_type: 'bearer',
            expires_in: 3600,
            refresh_token: '',
            user: data.user,
          } as any,
        },
        error: null,
      }
    }
  }

  return client
}
