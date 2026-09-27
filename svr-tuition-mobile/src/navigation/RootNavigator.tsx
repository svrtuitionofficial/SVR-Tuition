import React, { useCallback, useEffect, useMemo, useRef } from 'react'
import { AppState } from 'react-native'
import { DarkTheme, DefaultTheme, getStateFromPath, NavigationContainer, type LinkingOptions, type NavigationContainerRef } from '@react-navigation/native'
import { createNativeStackNavigator } from '@react-navigation/native-stack'
import * as Linking from 'expo-linking'
import * as Notifications from 'expo-notifications'
import { useAuth } from '../auth/AuthProvider'
import { useTheme } from '../theme'
import { supabase } from '../lib/supabase'
import { flushOfflineQueue } from '../lib/offline-queue'
import { storage, KEYS } from '../lib/storage'
import { hasPendingUpi } from '../lib/upi-payment'
import { registerBackgroundSync } from '../lib/background-sync'
import { useOtaUpdates } from '../lib/updates'
import { useToast } from '../components/ui/Toast'
import { ROLE_ROOT, roleTarget } from './roleNav'
import type { AuthStackParamList, RootStackParamList } from './types'
import { AdminNavigator, ParentNavigator, StudentNavigator, TutorNavigator } from './navigators'
import SplashScreen from '../screens/shared/SplashScreen'
import LandingScreen from '../screens/auth/LandingScreen'
import LoginScreen from '../screens/auth/LoginScreen'
import SignupScreen from '../screens/auth/SignupScreen'
import ForgotPasswordScreen from '../screens/auth/ForgotPasswordScreen'
import ResetPasswordScreen from '../screens/auth/ResetPasswordScreen'
import CompleteProfileScreen from '../screens/auth/CompleteProfileScreen'
import ContactScreen from '../screens/auth/ContactScreen'
import PrivacyScreen from '../screens/auth/PrivacyScreen'
import TermsScreen from '../screens/auth/TermsScreen'
import DeleteAccountScreen from '../screens/auth/DeleteAccountScreen'

const CACHE_MAX_AGE_MS = 14 * 24 * 60 * 60 * 1000

/** Channels Android left `closed`/`errored` while the socket was frozen in the background never rejoin on their own. */
function rejoinRealtime() {
  for (const ch of supabase.getChannels()) if (ch.state === 'closed' || ch.state === 'errored') ch.subscribe()
}

const Root = createNativeStackNavigator<RootStackParamList>()
const Auth = createNativeStackNavigator<AuthStackParamList>()

function AuthNavigator() {
  const { colors } = useTheme()
  return (
    <Auth.Navigator screenOptions={{ headerStyle: { backgroundColor: colors.card }, headerTintColor: colors.foreground, headerShadowVisible: false, headerBackButtonDisplayMode: 'minimal', contentStyle: { backgroundColor: colors.background } }}>
      <Auth.Screen name="Landing" component={LandingScreen} options={{ headerShown: false }} />
      <Auth.Screen name="Login" component={LoginScreen} options={{ title: 'Sign In' }} />
      <Auth.Screen name="Signup" component={SignupScreen} options={{ title: 'Create Account' }} />
      <Auth.Screen name="ForgotPassword" component={ForgotPasswordScreen} options={{ title: 'Forgot Password' }} />
      <Auth.Screen name="ResetPassword" component={ResetPasswordScreen} options={{ title: 'Reset Password' }} />
      <Auth.Screen name="Contact" component={ContactScreen} options={{ title: 'Contact' }} />
      <Auth.Screen name="Privacy" component={PrivacyScreen} options={{ title: 'Privacy Policy' }} />
      <Auth.Screen name="Terms" component={TermsScreen} options={{ title: 'Terms of Service' }} />
      <Auth.Screen name="DeleteAccount" component={DeleteAccountScreen} options={{ title: 'Delete Account' }} />
    </Auth.Navigator>
  )
}

const ROLE_PATH = /^\/(student|tutor|parent|admin)(?:[/?]|$)/

const prefix = Linking.createURL('/')
const linkingBase: LinkingOptions<RootStackParamList> = {
  prefixes: [prefix, 'svrtuition://', 'https://svr-tuition.vercel.app'],
  config: {
    screens: {
      Auth: {
        screens: {
          Login: 'login',
          Signup: 'signup',
          ForgotPassword: 'forgot-password',
          ResetPassword: 'reset-password',
          Contact: 'contact',
          Privacy: 'privacy',
          Terms: 'terms',
          DeleteAccount: 'delete-account',
        },
      },
    },
  },
}

/**
 * Auth gate (replaces proxy.ts middleware + role layouts):
 * initializing → Splash; no session → Auth; incomplete student profile → CompleteProfile; else role stack.
 */
export function RootNavigator() {
  const { initializing, session, profile, role, needsProfileCompletion, passwordRecovery, refreshProfile } = useAuth()
  const refreshProfileRef = useRef(refreshProfile)
  refreshProfileRef.current = refreshProfile
  const { colors, isDark } = useTheme()
  const navRef = useRef<NavigationContainerRef<RootStackParamList>>(null)
  const toast = useToast()

  // OTA: downloaded silently on foreground; one toast tells the user a restart applies it (or it applies on next launch).
  const ota = useOtaUpdates()
  useEffect(() => { if (ota.ready) toast.info('Update ready', 'Restart the app to get the latest improvements.') }, [ota.ready, toast])

  // Background queue flush only while signed in (unregistered in signOut).
  useEffect(() => { if (session) registerBackgroundSync() }, [session])

  const navTheme = useMemo(() => ({
    ...(isDark ? DarkTheme : DefaultTheme),
    colors: { ...(isDark ? DarkTheme : DefaultTheme).colors, primary: colors.primary, background: colors.background, card: colors.card, text: colors.foreground, border: colors.border, notification: colors.destructive },
  }), [isDark, colors])

  // Foreground: refresh session if close to expiry (AppShell keep-alive) + flush queued writes.
  useEffect(() => {
    const sub = AppState.addEventListener('change', async (state) => {
      if (state !== 'active') return
      try {
        const { data } = await supabase.auth.getSession()
        const exp = data.session?.expires_at ? data.session.expires_at * 1000 : 0
        if (exp && exp - Date.now() <= 5 * 60 * 1000) await supabase.auth.refreshSession()
      } catch {}
      // Pick up admin changes (deactivation, suspension, payment lock) made while the app was backgrounded.
      refreshProfileRef.current().catch(() => {})
      flushOfflineQueue().catch(() => {})
      rejoinRealtime()
    })
    flushOfflineQueue().catch(() => {})
    storage.pruneCache(KEYS.cachePrefix, CACHE_MAX_AGE_MS).catch(() => {})
    return () => sub.remove()
  }, [])

  // Role deep links (push taps + svrtuition:// URLs) wait here until a session with a role stack exists,
  // so a signed-out user lands on Login and continues to the target only after authenticating.
  const pendingPath = useRef<string | null>(null)
  const roleRef = useRef(role)
  roleRef.current = session && profile && !needsProfileCompletion && !passwordRecovery ? role : null
  const flushPending = useCallback(() => {
    const path = pendingPath.current
    const r = roleRef.current
    if (!path || !r || !navRef.current?.isReady()) return
    pendingPath.current = null
    const target = roleTarget(path, r)
    if (target) navRef.current.navigate(ROLE_ROOT[r] as any, { screen: target.screen, params: target.params } as any)
  }, [])
  const openWebPath = useCallback((path: string | undefined) => {
    if (!path) return
    pendingPath.current = path.startsWith('/') ? path : `/${path}`
    setTimeout(flushPending, 0)
  }, [flushPending])
  useEffect(() => { flushPending() }, [role, session, profile, needsProfileCompletion, passwordRecovery, flushPending])

  // Cold start after Android killed the app while a UPI app was in front: reopen Payments, where the
  // screen restores the same bill from the persisted pending-UPI record. Once per launch, students/parents only.
  const upiResumeChecked = useRef(false)
  const readyRole = roleRef.current
  useEffect(() => {
    if (upiResumeChecked.current || (readyRole !== 'student' && readyRole !== 'parent')) return
    upiResumeChecked.current = true
    hasPendingUpi().then((yes) => { if (yes) openWebPath(`/${readyRole}/payments`) }).catch(() => {})
  }, [readyRole, openWebPath])

  const linking = useMemo<LinkingOptions<RootStackParamList>>(() => ({
    ...linkingBase,
    getStateFromPath: (path, options) => {
      const p = path.startsWith('/') ? path : `/${path}`
      if (ROLE_PATH.test(p)) { openWebPath(p); return undefined }
      return getStateFromPath(path, options)
    },
  }), [openWebPath])

  // Push notification taps → navigate by the payload url (same deep links the web push used).
  const handledResponse = useRef<string | null>(null)
  useEffect(() => {
    const handle = (response: Notifications.NotificationResponse) => {
      const id = response.notification.request.identifier
      if (handledResponse.current === id) return
      handledResponse.current = id
      openWebPath((response.notification.request.content.data as any)?.url as string | undefined)
    }
    let sub: { remove: () => void } | undefined
    try {
      sub = Notifications.addNotificationResponseReceivedListener(handle)
      Notifications.getLastNotificationResponseAsync().then((r) => { if (r) handle(r) }).catch(() => {})
    } catch {}
    return () => sub?.remove()
  }, [openWebPath])

  // Password recovery link opened while app was already running → navigate immediately to ResetPassword
  useEffect(() => {
    if (session && passwordRecovery && navRef.current) {
      navRef.current.navigate('Auth' as any, { screen: 'ResetPassword' } as any)
    }
  }, [session, passwordRecovery])

  return (
    <NavigationContainer ref={navRef} theme={navTheme} linking={linking} onReady={flushPending}>
      <Root.Navigator screenOptions={{ headerShown: false, animation: 'fade' }}>
        {initializing ? (
          <Root.Screen name="Splash" component={SplashScreen} />
        ) : session && passwordRecovery ? (
          <Root.Screen name="Auth" component={AuthNavigator} initialParams={{ screen: 'ResetPassword' }} />
        ) : !session || !profile ? (
          <Root.Screen name="Auth" component={AuthNavigator} />
        ) : needsProfileCompletion ? (
          <Root.Screen name="CompleteProfile" component={CompleteProfileScreen} />
        ) : role === 'admin' ? (
          <Root.Screen name="Admin" component={AdminNavigator} />
        ) : role === 'tutor' ? (
          <Root.Screen name="Tutor" component={TutorNavigator} />
        ) : role === 'parent' ? (
          <Root.Screen name="Parent" component={ParentNavigator} />
        ) : (
          <Root.Screen name="Student" component={StudentNavigator} />
        )}
      </Root.Navigator>
    </NavigationContainer>
  )
}
