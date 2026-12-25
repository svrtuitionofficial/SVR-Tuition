import { type NextRequest, NextResponse } from 'next/server'
import { updateSession } from '@/lib/supabase/middleware'
import { checkApiRateLimit, getClientIdentifier, ratelimit, tooManyRequests } from '@/lib/rate-limit'
import { canRoleAccessPath, getDashboardPathForRole, mapLegacyParentPath } from '@/lib/role-permissions'
import { adminCanOpen, parseAdminSections, type AdminSection } from '@/lib/admin-scope'
import { assertStagingServerConfig, shouldEnforceFailClosedConfig } from '@/lib/staging-guard'

// Routes that need stricter rate limiting
const strictRateLimitRoutes = [
  '/login',
  '/signup',
  '/forgot-password',
  '/reset-password',
  '/auth',
]

function sanitizeRedirectPath(value: string | null): string | null {
  if (!value) {
    return null
  }

  const trimmed = value.trim()
  if (!trimmed.startsWith('/')) {
    return null
  }

  if (trimmed.startsWith('//') || trimmed.startsWith('/auth/')) {
    return null
  }

  return trimmed
}

function hasSupabaseAuthCookies(request: NextRequest): boolean {
  return request.cookies.getAll().some(({ name }) => {
    if (!name.startsWith('sb-')) {
      return false
    }

    return (
      name.includes('auth-token') ||
      name.includes('access-token') ||
      name.includes('refresh-token')
    )
  })
}

function matchesRoute(pathname: string, route: string): boolean {
  if (pathname === route) {
    return true
  }

  if (route !== '/' && pathname === `${route}/`) {
    return true
  }

  return false
}

type ErrorWithStatus = { status?: number; message?: string }

function isAuthFailure(error: unknown): boolean {
  if (!error || typeof error !== 'object') {
    return false
  }

  const { status, message } = error as ErrorWithStatus
  if (status === 401 || status === 403) {
    return true
  }

  if (typeof message === 'string' && /jwt|auth|token|expired|invalid/i.test(message)) {
    return true
  }

  return false
}

function buildUnavailableResponse(request: NextRequest, pathname: string) {
  if (pathname.startsWith('/api/')) {
    return NextResponse.json({ error: 'service_unavailable' }, { status: 503 })
  }

  const unavailableUrl = new URL('/unavailable', request.url)
  unavailableUrl.searchParams.set('next', pathname)
  return NextResponse.rewrite(unavailableUrl)
}

export async function proxy(request: NextRequest) {
  const { pathname } = request.nextUrl
  if (shouldEnforceFailClosedConfig()) {
    const stagingCheck = assertStagingServerConfig()
    if (!stagingCheck.ok) {
      if (pathname.startsWith('/api/')) {
        return NextResponse.json(
          { error: 'staging_misconfigured', details: stagingCheck.errors },
          { status: 503, headers: { 'Cache-Control': 'no-store' } }
        )
      }
      return new NextResponse(
        `Staging configuration error (fail-closed):\n${stagingCheck.errors.join('\n')}`,
        { status: 503, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } }
      )
    }
  }
  const publicRoutes = [
    '/',
    '/login',
    '/signup',
    '/forgot-password',
    '/reset-password',
    '/contact',
    '/privacy',
    '/terms',
    '/delete-account',
    '/auth/callback',
    '/auth/confirm',
    '/offline',
    '/api/auth/signup',
    '/api/cron/payment-reminders',
    '/api/admin/payments/reminders',
    '/api/metrics',
    // v4 public pages: admission enquiry form, toppers board, certificate verification.
    '/enquire',
    '/toppers',
    '/share-target',
  ]
  const isAuthFlowRoute = pathname.startsWith('/auth/')
  const isPublicRoute = publicRoutes.some(route => matchesRoute(pathname, route)) || isAuthFlowRoute || pathname.startsWith('/verify/')

  // Every /api/* request: per-IP ceiling + per-session limit by route class (crons exempt). Sign-in pages: per IP.
  if (pathname.startsWith('/api/')) {
    const limited = await checkApiRateLimit(request, pathname)
    if (limited) return limited
  } else if (strictRateLimitRoutes.some(r => pathname.startsWith(r))) {
    const result = await ratelimit.auth(getClientIdentifier(request))
    if (!result.success) return tooManyRequests(result)
  }

  // Avoid unnecessary session refresh for anonymous users on public routes.
  if (isPublicRoute && !isAuthFlowRoute && !hasSupabaseAuthCookies(request)) {
    return NextResponse.next()
  }

  // Native app requests authenticate with a Bearer token instead of cookies.
  // Route handlers verify the token themselves via createClient() in lib/supabase/server.
  if (pathname.startsWith('/api/') && /^Bearer\s+\S+/i.test(request.headers.get('authorization') ?? '')) {
    return NextResponse.next()
  }

  const { supabaseResponse, user, supabase, authError } = await updateSession(request)

  // If Supabase is not configured, allow access to public routes only
  if (!supabase) {
    if (isPublicRoute) {
      return supabaseResponse
    }
    // For protected routes without Supabase, redirect to home
    return NextResponse.redirect(new URL('/', request.url))
  }

  if (authError && !user) {
    if (isPublicRoute || pathname.startsWith('/api/')) {
      return supabaseResponse
    }

    if (hasSupabaseAuthCookies(request) && isAuthFailure(authError)) {
      const redirectUrl = new URL('/login', request.url)
      redirectUrl.searchParams.set('error', 'session_expired')
      redirectUrl.searchParams.set('redirect', pathname)
      return NextResponse.redirect(redirectUrl)
    }

    if (isAuthFailure(authError) || !hasSupabaseAuthCookies(request)) {
      const redirectUrl = new URL('/login', request.url)
      redirectUrl.searchParams.set('redirect', pathname)
      return NextResponse.redirect(redirectUrl)
    }

    return buildUnavailableResponse(request, pathname)
  }


  // Public routes - allow access
  if (isPublicRoute) {
    // If user is logged in and opens home/login/signup, redirect to dashboard
    if (user && (pathname === '/' || pathname === '/login' || pathname === '/signup')) {
      // Get user role and redirect accordingly
      const { data: profile, error: profileError } = await supabase
        .from('profiles')
        .select('role, is_active')
        .eq('id', user.id)
        .maybeSingle()

      if (!profileError && profile && profile.is_active) {
        const requestedRedirect = sanitizeRedirectPath(request.nextUrl.searchParams.get('redirect'))
        if (requestedRedirect && canRoleAccessPath(profile.role, requestedRedirect)) {
          return NextResponse.redirect(new URL(requestedRedirect, request.url))
        }

        const dashboardUrl = getDashboardPathForRole(profile.role)
        return NextResponse.redirect(new URL(dashboardUrl, request.url))
      }
    }
    return supabaseResponse
  }

  // Check if user is authenticated
  if (!user) {
    if (pathname.startsWith('/api/')) {
      return supabaseResponse
    }
    const redirectUrl = new URL('/login', request.url)
    redirectUrl.searchParams.set('redirect', pathname)
    return NextResponse.redirect(redirectUrl)
  }

  // Get user profile with role
  const { data: existingProfile, error: profileError } = await supabase
    .from('profiles')
    .select('role, is_active')
    .eq('id', user.id)
    .maybeSingle()

  let profile = existingProfile

  if (profileError) {
    // Avoid signing users out when profile lookup fails due to transient issues.
    if (isAuthFailure(profileError)) {
      return NextResponse.redirect(new URL('/login?error=profile_unavailable', request.url))
    }

    return buildUnavailableResponse(request, pathname)
  }

  if (!profile) {
    const fullName = (user.user_metadata?.full_name as string | undefined) || ''
    const { error: insertError } = await supabase
      .from('profiles')
      .upsert(
        {
          id: user.id,
          email: user.email ?? '',
          full_name: fullName,
          role: 'student',
          is_active: true,
        },
        { onConflict: 'id' }
      )

    if (insertError) {
      return NextResponse.redirect(new URL('/login?error=profile_unavailable', request.url))
    }

    const { data: createdProfile, error: createdError } = await supabase
      .from('profiles')
      .select('role, is_active')
      .eq('id', user.id)
      .maybeSingle()

    if (createdError || !createdProfile) {
      return NextResponse.redirect(new URL('/login?error=profile_unavailable', request.url))
    }

    profile = createdProfile
  }

  // Check if user account is active
  if (!profile || !profile.is_active) {
    // Sign out inactive users
    await supabase.auth.signOut()
    return NextResponse.redirect(new URL('/login?error=account_disabled', request.url))
  }

  // Student & parent share one unified account & portal: redirect legacy /parent/* links to /student/*.
  if (pathname === '/parent' || pathname.startsWith('/parent/')) {
    const mapped = mapLegacyParentPath(`${pathname}${request.nextUrl.search}`)
    if (mapped) {
      return NextResponse.redirect(new URL(mapped, request.url))
    }
  }

  // Check role-based access
  if (pathname.startsWith('/api/')) {
    return supabaseResponse
  }
  if (!canRoleAccessPath(profile.role, pathname)) {
    const redirectUrl = getDashboardPathForRole(profile.role)
    return NextResponse.redirect(new URL(redirectUrl, request.url))
  }
  if (profile.role === 'admin' && !adminCanOpen(new Set<AdminSection>(), pathname)) {
    const { data: scope, error } = await supabase.from('admin_scopes').select('sections').eq('admin_id', user.id).maybeSingle()
    if (error && !['42P01', 'PGRST205'].includes(error.code ?? '')) return buildUnavailableResponse(request, pathname)
    if (scope && !adminCanOpen(parseAdminSections(scope.sections) ?? new Set<AdminSection>(), pathname)) {
      return NextResponse.redirect(new URL('/admin', request.url))
    }
  }

  return supabaseResponse
}

export const config = {
  matcher: [
    /*
     * Match all request paths except for the ones starting with:
     * - _next/static (static files)
     * - _next/image (image optimization files)
     * - favicon.ico (favicon file)
     * - public folder
     */
    '/((?!_next/static|_next/image|_vercel/|favicon.ico|manifest.json|sw.js|robots.txt|sitemap.xml|.*\\.(?:svg|png|jpg|jpeg|gif|webp|ico|css|js|map|txt|xml|json|woff|woff2|ttf|eot)$).*)',
  ],
}
