import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react'
import { useColorScheme } from 'react-native'
import { storage, KEYS } from '../lib/storage'
import { darkColors, lightColors, palette, type ThemeColors } from './colors'

export { palette }
export type { ThemeColors }

export const spacing = { xs: 4, sm: 8, md: 12, lg: 16, xl: 20, xxl: 24, xxxl: 32 } as const
export const radius = { sm: 8, md: 12, lg: 14, xl: 18, xxl: 22, full: 999 } as const
export const fontSize = { xs: 12, sm: 14, md: 16, lg: 18, xl: 20, xxl: 24, xxxl: 30, display: 36 } as const
export const TOUCH_TARGET = 48

export const shadow = {
  card: { shadowColor: '#0f172a', shadowOpacity: 0.06, shadowRadius: 12, shadowOffset: { width: 0, height: 4 }, elevation: 2 },
  raised: { shadowColor: '#0f172a', shadowOpacity: 0.12, shadowRadius: 20, shadowOffset: { width: 0, height: 8 }, elevation: 6 },
}

export type ThemePreference = 'light' | 'dark' | 'system'

type ThemeCtx = {
  colors: ThemeColors
  isDark: boolean
  preference: ThemePreference
  setPreference: (p: ThemePreference) => void
}

const Ctx = createContext<ThemeCtx>({ colors: lightColors, isDark: false, preference: 'system', setPreference: () => {} })

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const system = useColorScheme()
  const [preference, setPref] = useState<ThemePreference>('system')

  useEffect(() => {
    storage.getJSON<ThemePreference>(KEYS.theme, 'system').then(setPref)
  }, [])

  const setPreference = useCallback((p: ThemePreference) => {
    setPref(p)
    storage.setJSON(KEYS.theme, p)
  }, [])

  const isDark = preference === 'system' ? system === 'dark' : preference === 'dark'
  const value = useMemo(() => ({ colors: isDark ? darkColors : lightColors, isDark, preference, setPreference }), [isDark, preference, setPreference])
  return React.createElement(Ctx.Provider, { value }, children)
}

export const useTheme = () => useContext(Ctx)
