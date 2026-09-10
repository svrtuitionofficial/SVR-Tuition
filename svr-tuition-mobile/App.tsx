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

// Inactive tab/stack screens stop re-rendering until they regain focus (react-native-screens freeze).
enableFreeze(true)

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

export default function App() {
  return (
    <GestureHandlerRootView style={{ flex: 1 }}>
      <SafeAreaProvider>
        <ThemeProvider>
          <ToastProvider>
            <ErrorBoundary>
              <AuthProvider>
                <Shell />
              </AuthProvider>
            </ErrorBoundary>
          </ToastProvider>
        </ThemeProvider>
      </SafeAreaProvider>
    </GestureHandlerRootView>
  )
}
