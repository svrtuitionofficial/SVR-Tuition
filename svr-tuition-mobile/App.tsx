import 'react-native-gesture-handler'
import React from 'react'
import { StatusBar } from 'expo-status-bar'
import { GestureHandlerRootView } from 'react-native-gesture-handler'
import { enableFreeze } from 'react-native-screens'
import { SafeAreaProvider } from 'react-native-safe-area-context'
import { ThemeProvider, useTheme } from './src/theme'
import { ToastProvider } from './src/components/ui/Toast'
import { AuthProvider, useAuth } from './src/auth/AuthProvider'
import { RootNavigator } from './src/navigation/RootNavigator'
import { OfflineBanner } from './src/components/shell/OfflineBanner'
import { PushPrompt } from './src/components/shell/PushPrompt'
import { ErrorBoundary } from './src/components/shell/ErrorBoundary'
import { BiometricGate } from './src/components/shell/BiometricGate'
import { UploadProgressBanner } from './src/components/shell/UploadProgressBanner'
import { initMonitoring, wrapRoot } from './src/lib/monitoring'

import { View } from 'react-native'
import { isSupabaseConfigured } from './src/lib/env'
import { ErrorState } from './src/components/ui'

// Inactive tab/stack screens stop re-rendering until they regain focus (react-native-screens freeze).
enableFreeze(true)
// Crash reporting first, so even provider-mount errors are captured. No-op without EXPO_PUBLIC_SENTRY_DSN.
initMonitoring()

function Shell() {
  const { isDark } = useTheme()
  const { session } = useAuth()
  return (
    <>
      <StatusBar style={isDark ? 'light' : 'dark'} />
      <BiometricGate>
        {session ? <OfflineBanner /> : null}
        <RootNavigator />
        {session ? <PushPrompt /> : null}
        <UploadProgressBanner />
      </BiometricGate>
    </>
  )
}

function App() {
  const configured = isSupabaseConfigured()

  return (
    <GestureHandlerRootView style={{ flex: 1 }}>
      <SafeAreaProvider>
        <ThemeProvider>
          <ToastProvider>
            <ErrorBoundary>
              {!configured ? (
                <View style={{ flex: 1, justifyContent: 'center', padding: 24 }}>
                  <ErrorState
                    title="Configuration Required"
                    error="Supabase project credentials are not configured. Please supply EXPO_PUBLIC_SUPABASE_URL and EXPO_PUBLIC_SUPABASE_ANON_KEY in your environment or eas.json."
                  />
                </View>
              ) : (
                <AuthProvider>
                  <Shell />
                </AuthProvider>
              )}
            </ErrorBoundary>
          </ToastProvider>
        </ThemeProvider>
      </SafeAreaProvider>
    </GestureHandlerRootView>
  )
}

export default wrapRoot(App)
