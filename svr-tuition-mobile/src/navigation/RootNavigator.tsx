import React, { useEffect, useMemo, useRef } from 'react'
import { AppState } from 'react-native'
import { DarkTheme, DefaultTheme, NavigationContainer, type LinkingOptions, type NavigationContainerRef } from '@react-navigation/native'
import { createNativeStackNavigator } from '@react-navigation/native-stack'
import * as Linking from 'expo-linking'
import * as Notifications from 'expo-notifications'
import { useAuth } from '../auth/AuthProvider'
import { useTheme } from '../theme'
import { supabase } from '../lib/supabase'
import { flushOfflineQueue } from '../lib/offline-queue'
import { ROLE_ROOT, screenForWebPath } from './roleNav'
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

const prefix = Linking.createURL('/')
const linking: LinkingOptions<RootStackParamList> = {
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
  const { initializing, session, profile, role, needsProfileCompletion, passwordRecovery } = useAuth()
  const { colors, isDark } = useTheme()
  const navRef = useRef<NavigationContainerRef<RootStackParamList>>(null)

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
      flushOfflineQueue().catch(() => {})
    })
    flushOfflineQueue().catch(() => {})
    return () => sub.remove()
  }, [])

  // Push notification taps → navigate by the payload url (same deep links the web push used).
  useEffect(() => {
    const handle = (response: Notifications.NotificationResponse) => {
      const url = (response.notification.request.content.data as any)?.url as string | undefined
      const target = screenForWebPath(url)
      if (target && role && navRef.current) {
        navRef.current.navigate(ROLE_ROOT[role] as any, { screen: target.screen, params: target.params } as any)
      }
    }
    let sub: { remove: () => void } | undefined
    try {
      sub = Notifications.addNotificationResponseReceivedListener(handle)
      Notifications.getLastNotificationResponseAsync().then((r) => { if (r) handle(r) }).catch(() => {})
    } catch {}
    return () => sub?.remove()
  }, [role])

  // Password recovery link opened while app was already running → navigate immediately to ResetPassword
  useEffect(() => {
    if (session && passwordRecovery && navRef.current) {
      navRef.current.navigate('Auth' as any, { screen: 'ResetPassword' } as any)
    }
  }, [session, passwordRecovery])

  return (
    <NavigationContainer ref={navRef} theme={navTheme} linking={linking}>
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
