import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react'
import type { Session } from '@supabase/supabase-js'
import * as WebBrowser from 'expo-web-browser'
import * as Linking from 'expo-linking'
import { supabase } from '../lib/supabase'
import { api, isNetworkError } from '../lib/api'
import { ENV } from '../lib/env'
import { storage, KEYS } from '../lib/storage'
import { clearMemoryCache } from '../hooks/useAsyncData'
import { setMonitoringUser } from '../lib/monitoring'
import { unregisterBackgroundSync } from '../lib/background-sync'
import { disablePushOnServer } from '../lib/push'
import type { Profile, UserRole } from '../types/database'
import { isProfileComplete, validateStudentDetails } from './roles'

WebBrowser.maybeCompleteAuthSession()

type Result = { error?: string; success?: string }

export type StudentDetails = { fullName: string; phone: string; fatherName: string; fatherPhone: string; motherName: string; motherPhone: string; address: string; dateOfBirth: string }

type AuthCtx = {
  /** null until the persisted session has been read from AsyncStorage */
  initializing: boolean
  session: Session | null
  profile: Profile | null
  role: UserRole | null
  /** Google user who still needs to fill student details (auth/complete-profile) */
  needsProfileCompletion: boolean
  /** Session came from a password-recovery link: show ResetPassword instead of the role stack. */
  passwordRecovery: boolean
  login: (email: string, password: string) => Promise<Result>
  signup: (details: StudentDetails & { email: string; password: string }) => Promise<Result>
  signInWithGoogle: () => Promise<Result>
  completeProfile: (details: StudentDetails) => Promise<Result>
  forgotPassword: (email: string) => Promise<Result>
  updatePassword: (password: string) => Promise<Result>
  signOut: () => Promise<void>
  refreshProfile: () => Promise<Profile | null>
  deleteAccount: () => Promise<Result>
}

const Ctx = createContext<AuthCtx | null>(null)

const NETWORK_MSG = 'Unable to connect to the server. Please check your internet connection and try again.'

async function fetchProfile(userId: string): Promise<Profile | null> {
  const { data, error } = await supabase.from('profiles').select('*').eq('id', userId).maybeSingle()
  if (error) throw error
  return (data as Profile | null) ?? null
}

// The same OAuth/recovery `code` can reach us twice (WebBrowser result + Linking 'url' event, or an
// App Link). The PKCE verifier is single-use, so a second exchange would fail — share one promise per code.
const exchanges = new Map<string, ReturnType<typeof supabase.auth.exchangeCodeForSession>>()
function exchangeCode(code: string) {
  let p = exchanges.get(code)
  if (!p) { p = supabase.auth.exchangeCodeForSession(code); exchanges.set(code, p) }
  return p
}

/** Mirrors the web login action + proxy.ts auto-profile creation. */
async function ensureProfile(session: Session): Promise<Profile | null> {
  let profile = await fetchProfile(session.user.id)
  if (!profile) {
    const fullName = (session.user.user_metadata?.full_name as string | undefined) || ''
    const { error } = await supabase.from('profiles').upsert(
      { id: session.user.id, email: session.user.email ?? '', full_name: fullName, role: 'student', is_active: true } as any,
      { onConflict: 'id' },
    )
    if (error) throw error
    profile = await fetchProfile(session.user.id)
  }
  return profile
}

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [initializing, setInitializing] = useState(true)
  const [session, setSession] = useState<Session | null>(null)
  const [profile, setProfile] = useState<Profile | null>(null)
  const [passwordRecovery, setPasswordRecovery] = useState(false)
  const profileLoadedFor = useRef<string | null>(null)

  const loadProfileFor = useCallback(async (s: Session | null) => {
    if (!s) { setProfile(null); profileLoadedFor.current = null; return null }
    const cacheKey = KEYS.cachePrefix + 'profile:' + s.user.id
    const cached = await storage.getJSON<Profile | null>(cacheKey, null)
    if (cached) {
      setProfile(cached)
      profileLoadedFor.current = s.user.id
    }
    try {
      const p = await ensureProfile(s)
      if (p && !p.is_active) {
        await storage.remove(cacheKey)
        await supabase.auth.signOut({ scope: 'local' })
        setProfile(null)
        return null
      }
      if (p) {
        await storage.setJSON(cacheKey, p)
      }
      setProfile(p)
      profileLoadedFor.current = s.user.id
      return p
    } catch {
      // Keep any previously loaded or cached profile when network is unavailable (offline cold start)
      return cached || profile
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  useEffect(() => {
    let active = true
    supabase.auth.getSession().then(async ({ data }) => {
      if (!active) return
      setSession(data.session)
      await loadProfileFor(data.session)
      if (active) setInitializing(false)
    }).catch(() => active && setInitializing(false))

    const { data: sub } = supabase.auth.onAuthStateChange(async (event, s) => {
      setSession(s)
      // PKCE recovery exchange emits PASSWORD_RECOVERY instead of SIGNED_IN.
      if (event === 'PASSWORD_RECOVERY') setPasswordRecovery(true)
      else if (event === 'SIGNED_IN' || event === 'SIGNED_OUT') setPasswordRecovery(false)
      if (event === 'SIGNED_OUT') { setProfile(null); profileLoadedFor.current = null; return }
      if (s && profileLoadedFor.current !== s.user.id) await loadProfileFor(s)
    })
    return () => { active = false; sub.subscription.unsubscribe() }
  }, [loadProfileFor])

  // Deep link: svrtuition://auth/callback?code=... (from web /auth/callback?source=android) or the
  // verified App Link https://svr-tuition.vercel.app/auth/callback?code=... (Google sign-in, password recovery).
  // Note: expo-linking parses `svrtuition://auth/callback` as hostname "auth" + path "callback", so match on the raw URL.
  useEffect(() => {
    const handle = async (url: string | null) => {
      if (!url || !url.includes('auth/callback')) return
      const code = Linking.parse(url).queryParams?.code
      if (typeof code === 'string') await exchangeCode(code).catch(() => {})
    }
    Linking.getInitialURL().then(handle)
    const sub = Linking.addEventListener('url', (e) => handle(e.url))
    return () => sub.remove()
  }, [])

  const login = useCallback<AuthCtx['login']>(async (emailRaw, password) => {
    const email = emailRaw.trim().toLowerCase()
    if (!email || !password) return { error: 'Email and password are required.' }
    let res
    try {
      res = await supabase.auth.signInWithPassword({ email, password })
    } catch {
      return { error: NETWORK_MSG }
    }
    if (res.error) {
      if (res.error.message.toLowerCase().includes('invalid login credentials')) return { error: 'Invalid email or password.' }
      if (isNetworkError(res.error)) return { error: NETWORK_MSG }
      return { error: res.error.message }
    }
    if (!res.data.session) return { error: 'Unable to load your account after sign in. Please try again.' }
    try {
      const p = await ensureProfile(res.data.session)
      if (p && !p.is_active) {
        await supabase.auth.signOut({ scope: 'local' })
        return { error: 'Your account is disabled. Please contact support.' }
      }
      setProfile(p)
      profileLoadedFor.current = res.data.session.user.id
    } catch {
      return { error: 'Unable to load your profile. Please try again.' }
    }
    return {}
  }, [])

  const signup = useCallback<AuthCtx['signup']>(async (d) => {
    const email = d.email.trim().toLowerCase()
    if (!email || !d.password) return { error: 'All fields are required.' }
    const invalid = validateStudentDetails(d)
    if (invalid) return { error: invalid }
    if (d.password.length < 6) return { error: 'Password must be at least 6 characters.' }
    try {
      // Reuses the web signup action (admin client creates user with email_confirm) via /api/auth/signup.
      const r = await api<{ error?: string; success?: string }>('/api/auth/signup', {
        body: { email, password: d.password, fullName: d.fullName, phone: d.phone, fatherName: d.fatherName, fatherPhone: d.fatherPhone, motherName: d.motherName, motherPhone: d.motherPhone, address: d.address, dateOfBirth: d.dateOfBirth },
      })
      if (r.error) return { error: r.error }
      return { success: r.success ?? 'Welcome to SVR Tuition! Your account has been created. Please sign in to continue.' }
    } catch (e: any) {
      if (isNetworkError(e)) return { error: NETWORK_MSG }
      return { error: e?.message || 'Unable to create account right now. Please try again.' }
    }
  }, [])

  const signInWithGoogle = useCallback<AuthCtx['signInWithGoogle']>(async () => {
    try {
      // Web callback route hands control back through svrtuition://auth/callback?code=...
      const callbackUrl = `${ENV.apiUrl}/auth/callback?source=android`
      const { data, error } = await supabase.auth.signInWithOAuth({
        provider: 'google',
        options: { redirectTo: callbackUrl, skipBrowserRedirect: true, queryParams: { access_type: 'offline', prompt: 'select_account' } },
      })
      if (error || !data.url) return { error: error?.message || 'Failed to initialize Google Sign-In' }
      const result = await WebBrowser.openAuthSessionAsync(data.url, 'svrtuition://auth/callback')
      if (result.type !== 'success') return result.type === 'cancel' || result.type === 'dismiss' ? {} : { error: 'Google sign-in was not completed.' }
      const code = Linking.parse(result.url).queryParams?.code
      if (typeof code !== 'string') return { error: 'Google sign-in did not return a valid code.' }
      const ex = await exchangeCode(code)
      if (ex.error) return { error: ex.error.message }
      if (ex.data.session) {
        const p = await ensureProfile(ex.data.session)
        if (p && !p.is_active) {
          await supabase.auth.signOut({ scope: 'local' })
          return { error: 'Your account is disabled. Please contact support.' }
        }
        setProfile(p)
        profileLoadedFor.current = ex.data.session.user.id
      }
      return {}
    } catch (e: any) {
      return { error: e?.message || 'Failed to initialize Google Sign-In' }
    }
  }, [])

  const completeProfile = useCallback<AuthCtx['completeProfile']>(async (d) => {
    const invalid = validateStudentDetails(d)
    if (invalid) return { error: invalid }
    const { data: { user } } = await supabase.auth.getUser()
    if (!user) return { error: 'Session expired. Please sign in with Google again.' }
    const role = profile?.role || 'student'
    const { error } = await supabase.from('profiles').upsert({
      id: user.id, email: user.email || '', full_name: d.fullName, phone: d.phone, father_name: d.fatherName, father_phone: d.fatherPhone,
      mother_name: d.motherName, mother_phone: d.motherPhone, address: d.address, date_of_birth: d.dateOfBirth, role, is_active: true,
    } as any, { onConflict: 'id' })
    if (error) return { error: 'Failed to update profile details. Please try again.' }
    const p = await fetchProfile(user.id).catch(() => null)
    if (p) setProfile(p)
    return {}
  }, [profile?.role])

  const forgotPassword = useCallback<AuthCtx['forgotPassword']>(async (emailRaw) => {
    const email = emailRaw.trim().toLowerCase()
    if (!email) return { error: 'Email is required.' }
    // This client uses PKCE, so the verifier lives on this device: the web /reset-password page could never
    // exchange the code. Route through the web callback's android hand-off (→ svrtuition://auth/callback?code=)
    // and let the PASSWORD_RECOVERY auth event open the ResetPassword screen.
    const { error } = await supabase.auth.resetPasswordForEmail(email, { redirectTo: `${ENV.apiUrl}/auth/callback?source=android&next=/reset-password` })
    if (error) return { error: isNetworkError(error) ? NETWORK_MSG : error.message }
    return { success: 'If an account exists for this email, a password reset link has been sent.' }
  }, [])

  const updatePassword = useCallback<AuthCtx['updatePassword']>(async (password) => {
    if (password.length < 6) return { error: 'Password must be at least 6 characters.' }
    const { error } = await supabase.auth.updateUser({ password })
    if (error) return { error: error.message }
    setPasswordRecovery(false)
    return { success: 'Password updated successfully.' }
  }, [])

  const signOut = useCallback(async () => {
    try {
      await disablePushOnServer()
    } catch {}
    // Whole read cache, not just the profile: a shared phone must not show the next user this account's data.
    await storage.removeByPrefix(KEYS.cachePrefix)
    // Drafts and device records keyed outside the cache prefix would otherwise surface for the next account.
    for (const prefix of ['svr-quiz-attempt:', 'svr-quiz-builder-draft', 'absent-alerts:', 'svr:parent:', 'svr:pending-upi', 'user_gender_']) await storage.removeByPrefix(prefix)
    clearMemoryCache()
    await storage.remove(KEYS.offlineQueue)
    await unregisterBackgroundSync()
    await supabase.auth.signOut({ scope: 'local' }).catch(() => {})
    setMonitoringUser(null)
    setProfile(null)
    setSession(null)
    setPasswordRecovery(false)
    profileLoadedFor.current = null
  }, [session])

  const refreshProfile = useCallback(async () => {
    if (!session) return null
    const p = await fetchProfile(session.user.id).catch(() => null)
    if (p && !p.is_active) {
      // Deactivated by an admin mid-session: drop the session like a fresh login would.
      await signOut()
      return null
    }
    if (p) {
      setProfile(p)
      await storage.setJSON(KEYS.cachePrefix + 'profile:' + session.user.id, p)
    }
    return p
  }, [session, signOut])

  const deleteAccount = useCallback<AuthCtx['deleteAccount']>(async () => {
    try {
      const r = await api<{ success?: boolean; message?: string; error?: string }>('/api/account/delete', { body: { email: session?.user.email, userId: session?.user.id, reason: 'user_requested' } })
      if (r.error) return { error: r.error }
      await signOut()
      return { success: r.message || 'Your account and personal records have been permanently deleted.' }
    } catch (e: any) {
      return { error: isNetworkError(e) ? NETWORK_MSG : e?.message || 'Failed to delete account.' }
    }
  }, [session, signOut])

  // Crash reports carry id + role only (no name/email); cleared on sign-out.
  useEffect(() => {
    if (session && profile) setMonitoringUser({ id: session.user.id, role: String(profile.role ?? 'unknown') })
  }, [session, profile])

  const value = useMemo<AuthCtx>(() => ({
    initializing, session, profile,
    role: (profile?.role as UserRole | undefined) ?? null,
    needsProfileCompletion: Boolean(session && profile && !isProfileComplete(profile)),
    passwordRecovery,
    login, signup, signInWithGoogle, completeProfile, forgotPassword, updatePassword, signOut, refreshProfile, deleteAccount,
  }), [initializing, session, profile, passwordRecovery, login, signup, signInWithGoogle, completeProfile, forgotPassword, updatePassword, signOut, refreshProfile, deleteAccount])

  return <Ctx.Provider value={value}>{children}</Ctx.Provider>
}

export function useAuth(): AuthCtx {
  const ctx = useContext(Ctx)
  if (!ctx) throw new Error('useAuth must be used within AuthProvider')
  return ctx
}
