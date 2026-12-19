import { createClient } from '@/lib/supabase/server'
import { getDashboardPathForRole, canRoleAccessPath } from '@/lib/role-permissions'
import { isStaging } from '@/lib/staging-guard'
import { NextResponse } from 'next/server'

function isProfileComplete(profile: any): boolean {
  if (!profile) return false

  // Non-students (e.g. admin/tutor pre-created in system) only require basic active profile
  if (profile.role && profile.role !== 'student') {
    return true
  }

  // Student accounts require all standard onboarding details
  return Boolean(
    profile.full_name &&
    profile.phone &&
    profile.father_name &&
    profile.father_phone &&
    profile.mother_name &&
    profile.mother_phone &&
    profile.address &&
    profile.date_of_birth
  )
}

export async function GET(request: Request) {
  const { searchParams, origin } = new URL(request.url)
  const code = searchParams.get('code')
  const next = searchParams.get('next')
  const source = searchParams.get('source')

  const baseUrl = request.headers.get('x-forwarded-host')
    ? `https://${request.headers.get('x-forwarded-host')}`
    : origin

  // If OAuth was initiated by the native Android APK, hand control back via custom deep link
  if (source === 'android' && code) {
    const scheme = isStaging() ? 'svrtuition-staging' : 'svrtuition'
    const appRedirectUrl = `${scheme}://auth/callback?code=${encodeURIComponent(code)}${next ? `&next=${encodeURIComponent(next)}` : ''}`
    return new Response(
      `<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <title>Returning to SVR Tuition...</title>
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 100vh; margin: 0; background: #f8fafc; color: #0f172a; text-align: center; padding: 24px; }
    .card { background: white; padding: 32px; border-radius: 20px; box-shadow: 0 10px 25px rgba(0,0,0,0.05); max-width: 360px; width: 100%; }
    .spinner { width: 40px; height: 40px; border: 3px solid #e2e8f0; border-top-color: #4f46e5; border-radius: 50%; animation: spin 1s linear infinite; margin: 0 auto 20px; }
    @keyframes spin { to { transform: rotate(360deg); } }
    h2 { margin: 0 0 8px; font-size: 18px; }
    p { margin: 0 0 20px; font-size: 14px; color: #64748b; }
    a { display: inline-block; background: #4f46e5; color: white; text-decoration: none; padding: 12px 24px; border-radius: 12px; font-size: 14px; font-weight: 600; }
  </style>
</head>
<body>
  <div class="card">
    <div class="spinner"></div>
    <h2>Authentication Successful</h2>
    <p>Returning you to the SVR Tuition app...</p>
    <a href="${appRedirectUrl}" id="launchBtn">Open SVR Tuition App</a>
  </div>
  <script>
    window.location.href = "${appRedirectUrl}";
    setTimeout(function() {
      window.location.replace("${appRedirectUrl}");
    }, 200);
  </script>
</body>
</html>`,
      {
        headers: { 'Content-Type': 'text/html; charset=utf-8' },
      }
    )
  }

  if (code) {
    const supabase = await createClient()

    if (!supabase) {
      return NextResponse.redirect(`${baseUrl}/login?error=configuration`)
    }

    const { error: exchangeError } = await supabase.auth.exchangeCodeForSession(code)

    if (!exchangeError) {
      const { data: { user } } = await supabase.auth.getUser()

      if (!user) {
        return NextResponse.redirect(`${baseUrl}/login?error=authentication_failed`)
      }

      // Check for existing profile in Supabase
      const { data: profile } = await supabase
        .from('profiles')
        .select('*')
        .eq('id', user.id)
        .maybeSingle()

      if (profile) {
        if (!profile.is_active) {
          await supabase.auth.signOut({ scope: 'local' })
          return NextResponse.redirect(`${baseUrl}/login?error=account_disabled`)
        }

        if (isProfileComplete(profile)) {
          // Existing user with complete profile -> open dashboard directly
          let targetPath = getDashboardPathForRole(profile.role)

          if (next && next.startsWith('/') && !next.startsWith('//') && !next.startsWith('/auth/')) {
            if (canRoleAccessPath(profile.role, next)) {
              targetPath = next
            }
          }

          return NextResponse.redirect(`${baseUrl}${targetPath}`)
        }
      }

      // New Google user OR incomplete profile -> redirect to complete details page
      return NextResponse.redirect(`${baseUrl}/auth/complete-profile`)
    }
  }

  // Return the user to login page with error
  return NextResponse.redirect(`${baseUrl}/login?error=authentication_failed`)
}

