import { createServerClient } from '@supabase/ssr'
import { NextResponse, type NextRequest } from 'next/server'
import { assertStagingServerConfig, shouldEnforceFailClosedConfig } from '@/lib/staging-guard'

const AUTH_COOKIE_MAX_AGE = 60 * 60 * 24 * 180

export async function updateSession(request: NextRequest) {
  let supabaseResponse = NextResponse.next({
    request,
  })

  if (shouldEnforceFailClosedConfig()) {
    const check = assertStagingServerConfig()
    if (!check.ok) {
      return { supabaseResponse, user: null, supabase: null }
    }
  }

  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
  const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY

  // If Supabase is not configured, allow the request to proceed
  if (!supabaseUrl || !supabaseAnonKey || !supabaseUrl.startsWith('http')) {
    return { supabaseResponse, user: null, supabase: null }
  }

  const authHeader = request.headers.get('authorization')
  const bearerToken = authHeader?.replace(/^Bearer\s+/i, '').trim()

  const supabase = createServerClient(
    supabaseUrl,
    supabaseAnonKey,
    {
      global: {
        headers: authHeader ? { Authorization: authHeader } : undefined,
      },
      cookies: {
        getAll() {
          return request.cookies.getAll()
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(({ name, value }) => {
            request.cookies.set(name, value)
          })

          supabaseResponse = NextResponse.next({
            request,
          })

          cookiesToSet.forEach(({ name, value, options }) => {
            const persistentOptions = {
              ...options,
              maxAge: options?.maxAge ?? AUTH_COOKIE_MAX_AGE,
              path: options?.path ?? '/',
              sameSite: options?.sameSite ?? 'lax',
              secure: options?.secure ?? process.env.NODE_ENV === 'production',
            }

            supabaseResponse.cookies.set(name, value, persistentOptions)
          })
        },
      },
    }
  )

  // Validate user with bearer token or cookies
  const {
    data: { user },
    error: authError,
  } = bearerToken
    ? await supabase.auth.getUser(bearerToken)
    : await supabase.auth.getUser()

  return { supabaseResponse, user, supabase, authError }
}
